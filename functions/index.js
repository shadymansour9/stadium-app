// Scheduled emails (Israel time):
//   07:00  dailyCourtReport - each court admin gets yesterday + today, with Excel.
//   20:00  gameReminders    - everyone in tomorrow's games gets a reminder.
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
const {israelDay, reportWorkbook, reportEmail, reminderEmail} = require("./mail");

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

exports.dailyCourtReport = onSchedule(
  {schedule: "0 7 * * *", timeZone: "Asia/Jerusalem", secrets: [GMAIL_APP_PASSWORD]},
  async () => {
    const db = admin.firestore();
    const yesterday = israelDay(-1);
    const today = israelDay(0);
    const bookings = await bookingsOn([yesterday.key, today.key]);
    const [adminsSnap, courtsSnap] = await Promise.all([
      db.collection("court_admins").get(),
      db.collection("stadiums").get(),
    ]);
    const courtName = {};
    courtsSnap.docs.forEach((d) => (courtName[d.id] = d.data().name || d.id));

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
      if (!yList.length && !tList.length) continue; // nothing to tell

      const courtNames = [...ids].map((id) => courtName[id] || id);
      const {subject, html} = reportEmail({courtNames, yesterday, today, yList, tList});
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
    logger.info("daily reports sent", {sent, bookings: bookings.length});
  });

exports.gameReminders = onSchedule(
  {schedule: "0 20 * * *", timeZone: "Asia/Jerusalem", secrets: [GMAIL_APP_PASSWORD]},
  async () => {
    const db = admin.firestore();
    const day = israelDay(1);
    const bookings = await bookingsOn([day.key]);
    if (!bookings.length) return;

    // Everyone with an account in each game: the booker and players who joined.
    const uidsOf = (b) => [...new Set([b.userId, ...(b.playerIds || [])])]
      .filter((u) => typeof u === "string" && u && u !== "manual");
    const allUids = [...new Set(bookings.flatMap(uidsOf))];
    const users = {};
    for (let i = 0; i < allUids.length; i += 100) {
      const res = await admin.auth().getUsers(allUids.slice(i, i + 100).map((uid) => ({uid})));
      res.users.forEach((u) => (users[u.uid] = u));
    }
    const courts = {};
    for (const id of new Set(bookings.map((b) => b.stadiumId).filter(Boolean))) {
      const c = await db.collection("stadiums").doc(id).get();
      if (c.exists) courts[id] = c.data();
    }

    const transport = mailer();
    let sent = 0;
    for (const b of bookings) {
      for (const uid of uidsOf(b)) {
        const u = users[uid];
        if (!u || !u.email) continue; // guests and unknown accounts
        const name = (u.displayName || "").trim().split(/\s+/)[0];
        const {subject, html} = reminderEmail({name, booking: b, day, court: courts[b.stadiumId]});
        try {
          await sendMail(transport, {to: u.email, subject, html});
          sent++;
        } catch (e) {
          logger.error("reminder mail failed", {booking: b.id, uid, error: String(e)});
        }
      }
    }
    logger.info("reminders sent", {sent, games: bookings.length});
  });
