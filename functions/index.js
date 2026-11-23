// Scheduled emails (Israel time):
//   07:00       dailyCourtReport  - each court admin gets yesterday + today
//                                   (bookings and weekly fixed slots), with Excel.
//   20:00       gameReminders     - everyone in tomorrow's games, and owners of
//                                   tomorrow's fixed slots, get a reminder.
//   every hour  sameDayReminders  - games booked after last evening's reminders
//                                   get one 45 minutes to 3 hours before they start.
// A booking that got a reminder is marked reminderSentFor: "<d/M>", so nobody
// gets the same reminder twice.
//
// Mail goes out through Gmail. Setup (once):
//   functions/.env.stadium-d5b5f   MAIL_FROM=<the app's gmail address>
//   firebase functions:secrets:set GMAIL_APP_PASSWORD   (paste the app password)
// Optional MAIL_TEST_TO=<address> sends every email there instead (for testing).
//
// SMS can be added later next to sendMail() once there is an SMS provider.
const {onSchedule} = require("firebase-functions/v2/scheduler");
const {setGlobalOptions} = require("firebase-functions/v2");
const {defineSecret, defineString} = require("firebase-functions/params");
const logger = require("firebase-functions/logger");
const admin = require("firebase-admin");
const nodemailer = require("nodemailer");
const {
  israelDay, reportWorkbook, reportEmail, reminderEmail, fixedOn, fixedTime, minutesUntil,
} = require("./mail");

admin.initializeApp();
setGlobalOptions({region: "europe-west1", maxInstances: 1});

const GMAIL_APP_PASSWORD = defineSecret("GMAIL_APP_PASSWORD");
const MAIL_FROM = defineString("MAIL_FROM");
const MAIL_TEST_TO = defineString("MAIL_TEST_TO", {default: ""});

function mailer() {
  return nodemailer.createTransport({
    service: "gmail",
    auth: {user: MAIL_FROM.value(), pass: GMAIL_APP_PASSWORD.value()},
  });
}

async function sendMail(transport, {to, subject, html, attachments}) {
  const testTo = MAIL_TEST_TO.value();
  await transport.sendMail({
    from: `"Stadium IL" <${MAIL_FROM.value()}>`,
    to: testTo || to,
    subject: testTo ? `[בדיקה → ${to}] ${subject}` : subject,
    html,
    attachments,
  });
}

/** Bookings on the given "d/M" dates. Cancelled bookings are deleted, so all count. */
async function bookingsOn(keys) {
  const snap = await admin.firestore().collection("bookings").where("date", "in", keys).get();
  return snap.docs.map((d) => ({id: d.id, ...d.data()})).filter((b) => b.isDemo !== true);
}

async function fixedBlocks() {
  const snap = await admin.firestore().collection("recurring_blocks").get();
  return snap.docs.map((d) => ({id: d.id, ...d.data()}));
}

/** Auth users by uid (email + name), 100 per request. */
async function usersByUid(uids) {
  const users = {};
  const list = [...new Set(uids)].filter((u) => typeof u === "string" && u && u !== "manual");
  for (let i = 0; i < list.length; i += 100) {
    const res = await admin.auth().getUsers(list.slice(i, i + 100).map((uid) => ({uid})));
    res.users.forEach((u) => (users[u.uid] = u));
  }
  return users;
}

async function courtsById(ids) {
  const courts = {};
  for (const id of new Set(ids.filter(Boolean))) {
    const c = await admin.firestore().collection("stadiums").doc(id).get();
    if (c.exists) courts[id] = c.data();
  }
  return courts;
}

/** Everyone with an account in a game: the booker and players who joined. */
const uidsOf = (b) => [...new Set([b.userId, ...(b.playerIds || [])])]
  .filter((u) => typeof u === "string" && u && u !== "manual");

const firstName = (u) => (u.displayName || "").trim().split(/\s+/)[0];

/**
 * Emails a reminder for each booking to its players and marks the booking.
 * Returns how many emails went out.
 */
async function remindBookings(transport, bookings, day, when) {
  if (!bookings.length) return 0;
  const users = await usersByUid(bookings.flatMap(uidsOf));
  const courts = await courtsById(bookings.map((b) => b.stadiumId));
  let sent = 0;
  for (const b of bookings) {
    for (const uid of uidsOf(b)) {
      const u = users[uid];
      if (!u || !u.email) continue; // guests and unknown accounts
      const {subject, html} = reminderEmail({name: firstName(u), booking: b, day, court: courts[b.stadiumId], when});
      try {
        await sendMail(transport, {to: u.email, subject, html});
        sent++;
      } catch (e) {
        logger.error("reminder mail failed", {booking: b.id, uid, error: String(e)});
      }
    }
    await admin.firestore().collection("bookings").doc(b.id)
      .set({reminderSentFor: day.key}, {merge: true}).catch(() => {});
  }
  return sent;
}

exports.dailyCourtReport = onSchedule(
  {schedule: "0 7 * * *", timeZone: "Asia/Jerusalem", secrets: [GMAIL_APP_PASSWORD]},
  async () => {
    const db = admin.firestore();
    const yesterday = israelDay(-1);
    const today = israelDay(0);
    const [bookings, blocks, adminsSnap, courtsSnap] = await Promise.all([
      bookingsOn([yesterday.key, today.key]),
      fixedBlocks(),
      db.collection("court_admins").get(),
      db.collection("stadiums").get(),
    ]);
    const courtName = {};
    courtsSnap.docs.forEach((d) => (courtName[d.id] = d.data().name || d.id));
    const fixedTodayAll = blocks.filter((f) => fixedOn(f, today));

    const transport = mailer();
    let sent = 0;
    for (const a of adminsSnap.docs) {
      const data = a.data();
      if (data.dailyReport === false) continue;
      const ids = new Set(data.stadiumIds || []);
      if (!ids.size) continue;
      const mine = bookings.filter((b) => ids.has(b.stadiumId));
      const yList = mine.filter((b) => b.date === yesterday.key);
      const tList = mine.filter((b) => b.date === today.key);
      const fixedToday = fixedTodayAll.filter((f) => ids.has(f.stadiumId));
      if (!yList.length && !tList.length && !fixedToday.length) continue; // nothing to tell

      const courtNames = [...ids].map((id) => courtName[id] || id);
      const {subject, html} = reportEmail({courtNames, yesterday, today, yList, tList, fixedToday});
      const xlsx = await reportWorkbook([
        {title: `אתמול ${yesterday.key}`, list: yList},
        {title: `היום ${today.key}`, list: tList},
      ]);
      try {
        await sendMail(transport, {
          to: a.id, subject, html,
          attachments: [{
            filename: `stadium-report-${yesterday.key.replace("/", "-")}.xlsx`,
            content: xlsx,
            contentType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
          }],
        });
        sent++;
      } catch (e) {
        logger.error("report mail failed", {admin: a.id, error: String(e)});
      }
    }
    logger.info("daily reports sent", {sent, bookings: bookings.length, fixed: fixedTodayAll.length});
  });

exports.gameReminders = onSchedule(
  {schedule: "0 20 * * *", timeZone: "Asia/Jerusalem", secrets: [GMAIL_APP_PASSWORD]},
  async () => {
    const day = israelDay(1);
    const transport = mailer();
    const bookings = (await bookingsOn([day.key])).filter((b) => b.reminderSentFor !== day.key);
    let sent = await remindBookings(transport, bookings, day, "tomorrow");

    // Weekly fixed slots that belong to a player (approved requests).
    const fixed = (await fixedBlocks()).filter((f) => f.userId && fixedOn(f, day));
    if (fixed.length) {
      const users = await usersByUid(fixed.map((f) => f.userId));
      const courts = await courtsById(fixed.map((f) => f.stadiumId));
      for (const f of fixed) {
        const u = users[f.userId];
        if (!u || !u.email) continue;
        const slot = {fixed: true, time: fixedTime(f), stadiumName: f.stadiumName || "", sport: (courts[f.stadiumId] || {}).type};
        const {subject, html} = reminderEmail({name: firstName(u), booking: slot, day, court: courts[f.stadiumId]});
        try {
          await sendMail(transport, {to: u.email, subject, html});
          sent++;
        } catch (e) {
          logger.error("fixed reminder mail failed", {block: f.id, error: String(e)});
        }
      }
    }
    logger.info("reminders sent", {sent, games: bookings.length, fixed: fixed.length});
  });

exports.sameDayReminders = onSchedule(
  {schedule: "0 8-22 * * *", timeZone: "Asia/Jerusalem", secrets: [GMAIL_APP_PASSWORD]},
  async () => {
    const day = israelDay(0);
    // Booked today (after last evening's reminders), starting in 1-3 hours.
    const due = (await bookingsOn([day.key])).filter((b) => {
      if (b.reminderSentFor === day.key) return false;
      const m = minutesUntil(b.time);
      return m !== null && m >= 45 && m <= 180;
    });
    if (!due.length) return;
    const sent = await remindBookings(mailer(), due, day, "today");
    logger.info("same-day reminders sent", {sent, games: due.length});
  });
