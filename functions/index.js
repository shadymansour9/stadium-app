// Scheduled emails (Israel time):
//   07:00       dailyCourtReport  - each court admin gets yesterday + today
//                                   (bookings and weekly fixed slots), with Excel.
//   20:00       gameReminders     - tomorrow's games: one push each (coming: time,
//                                   court, team; maybe / no answer: please answer;
//                                   not coming: nothing; the organizer: a summary)
//                                   and an email to all but "not coming"; owners of
//                                   tomorrow's fixed slots get a reminder too.
//   on cancel   onBookingCancelled / onFixedDateFreed - players and the court admin hear about it.
//   every 15 min sameDayReminders - two hours before a game, a push to everyone
//                                   coming, and a quarter of an hour after its
//                                   end, a push to vote for the MVP (the only
//                                   ones that also go at night).
//   on a draw   onBookingUpdated  - the organizer drew the teams: everyone coming
//                                   hears their team (notify.js). Drawn 23:00-08:00:
//   08:00       nightLineups        sent at 08:00 instead. With friend picks the
//               onBookingTeams      draw itself runs on the server (teams.js).
//   Sun 08:00   schoolWeeklyReport - the week at each venue's kids school, to its admins
//               (the 07:00 report also has a school section).
//   kids school onSchoolRegistrationCreated / Updated - the parent hears about each
//               step of a sign-up; the venue admins and the coach get pushes.
//   on booking  onBookingCreated / onBookingUpdated - the booker gets an email and a
//               push that it is set, the court admin a push; the booker hears when
//               someone joins; no-show counting.
//   on booking  onBookingWaitlist - a full game's waiting list: when a spot frees up
//               the first in line moves up and hears it (waitlist.js); at night
//               the push waits for openGamesTick (unless the game is within 3 hours).
// Reminders, cancellations, freed times and the waitlist also go out as push
// notifications (push.js) to devices that turned them on.
// A booking that got the evening reminder is marked reminderSentFor: "<d/M>",
// so nobody gets it twice; the two-hours-before runs each cover their own
// quarter hour. Game pushes carry the game's link: a tap opens its match room.
//
// Mail goes out through Gmail. Setup (once):
//   functions/.env.stadium-d5b5f   MAIL_FROM=<the app's gmail address>
//   firebase functions:secrets:set GMAIL_APP_PASSWORD   (paste the app password)
// Optional MAIL_TEST_TO=<address> sends every email there instead (for testing).
//
// SMS can be added later next to sendMail() once there is an SMS provider.
const {onSchedule} = require("firebase-functions/v2/scheduler");
const {onDocumentCreated, onDocumentDeleted, onDocumentUpdated, onDocumentWritten} = require("firebase-functions/v2/firestore");
const {setGlobalOptions} = require("firebase-functions/v2");
const {defineSecret, defineString} = require("firebase-functions/params");
const logger = require("firebase-functions/logger");
const admin = require("firebase-admin");
const nodemailer = require("nodemailer");
const {
  israelDay, dayOfKey, isUpcoming, reportWorkbook, reportEmail, reminderEmail, cancelEmail,
  waitlistEmail, noShowEmail, confirmEmail, timesOverlap, fixedOn, fixedTime, APP_URL,
} = require("./mail");

const NO_SHOW_LIMIT = 3; // same as kNoShowLimit in the app and the rules
const {sendPush, uidsByEmails} = require("./push");
const school = require("./school");
const {bookingSlot} = require("./slots");
const crm = require("./crm");
const store = require("./store");
const games = require("./games");
const booking = require("./booking");
const notify = require("./notify");
const {placeIdOf, notWithCourt, courtsById: courtsByIdIn, NOT_BOOKED} = require("./place");
const teams = require("./teams");
const joins = require("./joins");
const openGames = require("./open_games");
const waitlist = require("./waitlist");
const openLogic = require("./open_logic");
const {onCall, HttpsError} = require("firebase-functions/v2/https");

admin.initializeApp();
setGlobalOptions({region: "europe-west1", maxInstances: 1});

const GMAIL_APP_PASSWORD = defineSecret("GMAIL_APP_PASSWORD");
const MAIL_FROM = defineString("MAIL_FROM");
const MAIL_TEST_TO = defineString("MAIL_TEST_TO", {default: ""});
// While testing (MAIL_TEST_TO set), pushes only go to these accounts (comma
// separated emails); empty = no pushes at all while testing.
const PUSH_TEST_TO = defineString("PUSH_TEST_TO", {default: ""});

/** Push to [uids]; in test mode only to the PUSH_TEST_TO accounts. */
async function push(uids, msg) {
  let list = [...new Set(uids)].filter((u) => typeof u === "string" && u && u !== "manual");
  if (!list.length) return 0;
  if (MAIL_TEST_TO.value()) {
    const allowed = new Set(PUSH_TEST_TO.value().split(",").map((e) => e.trim().toLowerCase()).filter(Boolean));
    const users = await usersByUid(list);
    list = list.filter((u) => users[u] && allowed.has(String(users[u].email || "").toLowerCase()));
  }
  return sendPush(list, msg);
}

/** Push to a court's admins (by their court_admins emails). */
async function pushCourtAdmins(stadiumId, msg) {
  const emails = await courtAdminEmails(stadiumId);
  if (!emails.length) return 0;
  return push(await uidsByEmails(emails), msg);
}

function mailer() {
  return nodemailer.createTransport({
    service: "gmail",
    auth: {user: MAIL_FROM.value(), pass: GMAIL_APP_PASSWORD.value()},
  });
}

/** Plain-text copy of an email (spam filters dislike HTML-only mail). */
function htmlToText(html) {
  return String(html)
    .replace(/<style[\s\S]*?<\/style>/gi, "")
    .replace(/<a [^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/gi, "$2 ($1)")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/(p|h[1-6]|tr|div|table)>/gi, "\n")
    .replace(/<\/td>/gi, " ")
    .replace(/<[^>]+>/g, "")
    .replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, "\"")
    .replace(/[ \t]+/g, " ")
    .replace(/\n\s*\n+/g, "\n\n")
    .trim();
}

async function sendMail(transport, {to, subject, html, attachments}) {
  const testTo = MAIL_TEST_TO.value();
  const from = MAIL_FROM.value();
  await transport.sendMail({
    from: `"Stadium IL" <${from}>`,
    replyTo: from,
    to: testTo || to,
    subject: testTo ? `[בדיקה → ${to}] ${subject}` : subject,
    html,
    text: htmlToText(html),
    attachments,
    // Mail clients show an "unsubscribe" link; a reply asks us to stop.
    list: {unsubscribe: {url: `mailto:${from}?subject=unsubscribe`, comment: "Unsubscribe"}},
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

/** Courts by id, each with `connected` (place.js). */
const courtsById = (ids) => courtsByIdIn(admin.firestore(), ids);

/** Everyone with an account in a game: the booker and players who joined. */
const uidsOf = (b) => [...new Set([b.userId, ...(b.playerIds || [])])]
  .filter((u) => typeof u === "string" && u && u !== "manual");

const firstName = (u) => (u.displayName || "").trim().split(/\s+/)[0];

/**
 * The evening before: emails everyone in each game but those who said "not
 * coming", one push each (notify.eveningPushes), and marks the booking.
 * Returns how many emails went out.
 */
async function remindBookings(transport, bookings, day) {
  if (!bookings.length) return 0;
  const users = await usersByUid(bookings.flatMap(uidsOf));
  const courts = await courtsById(bookings.map(placeIdOf));
  let sent = 0;
  for (const b of bookings) {
    for (const uid of notify.eveningEmailUids(b)) {
      const u = users[uid];
      if (!u || !u.email) continue; // guests and unknown accounts
      const {subject, html} = reminderEmail({name: firstName(u), booking: b, day, court: courts[placeIdOf(b)], when: "tomorrow"});
      try {
        await sendMail(transport, {to: u.email, subject, html});
        sent++;
      } catch (e) {
        logger.error("reminder mail failed", {booking: b.id, uid, error: String(e)});
      }
    }
    for (const {uid, msg} of notify.eveningPushes(b, b.id, day, (courts[placeIdOf(b)] || {}).maxPlayers, notWithCourt(b, courts[placeIdOf(b)]))) {
      await push([uid], msg);
    }
    await admin.firestore().collection("bookings").doc(b.id)
      .set({reminderSentFor: day.key}, {merge: true}).catch(() => {});
  }
  return sent;
}

/** The lineup push for a draw (notify.lineupPushes). */
async function pushLineup(b, bookingId) {
  let players = 0;
  for (const {uid, msg} of notify.lineupPushes(b, bookingId, dayOfKey(b.date))) {
    await push([uid], msg);
    players++;
  }
  logger.info("lineup pushed", {booking: bookingId, players});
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
    // Kids school: a section per venue the admin runs (school on).
    const schoolCache = {};
    const schoolSection = async (venueId) => {
      if (!(venueId in schoolCache)) {
        const data = await loadSchool(venueId);
        const s = data && school.schoolStats({...data, day: today.date, sinceMs: Date.now() - 24 * 3600e3});
        schoolCache[venueId] = s && school.schoolHasNews(s) ? school.schoolDailyHtml(data.venueName, s) : "";
      }
      return schoolCache[venueId];
    };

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
      let extraHtml = "";
      for (const v of data.venueIds || []) {
        extraHtml += await schoolSection(v).catch((e) => {
          logger.error("school report section failed", {venue: v, error: String(e)});
          return "";
        });
      }
      if (!yList.length && !tList.length && !fixedToday.length && !extraHtml) continue; // nothing to tell

      const courtNames = [...ids].map((id) => courtName[id] || id);
      const {subject, html} = reportEmail({courtNames, yesterday, today, yList, tList, fixedToday, extraHtml});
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

    // Waitlist entries for days that are over can go.
    const old = await db.collection("waitlist").where("date", "==", yesterday.key).get();
    await Promise.all(old.docs.map((d) => d.ref.delete()));
  });

exports.gameReminders = onSchedule(
  {schedule: "0 20 * * *", timeZone: "Asia/Jerusalem", secrets: [GMAIL_APP_PASSWORD]},
  async () => {
    const day = israelDay(1);
    const transport = mailer();
    const bookings = (await bookingsOn([day.key])).filter((b) => b.reminderSentFor !== day.key);
    let sent = await remindBookings(transport, bookings, day);

    // Weekly fixed slots that belong to a player (approved requests).
    const fixed = (await fixedBlocks()).filter((f) => f.userId && fixedOn(f, day));
    if (fixed.length) {
      const users = await usersByUid(fixed.map((f) => f.userId));
      const courts = await courtsById(fixed.map((f) => f.stadiumId));
      for (const f of fixed) {
        const u = users[f.userId];
        if (!u || !u.email) continue;
        const slot = {fixed: true, time: fixedTime(f), stadiumName: f.stadiumName || "", sport: (courts[f.stadiumId] || {}).type};
        await push([f.userId], {
          title: `⏰ מחר ${slot.time} · ${slot.stadiumName}`,
          body: notWithCourt(f, courts[f.stadiumId]) ? `השעה הקבועה שלך · ${NOT_BOOKED}`
            : "השעה הקבועה שלך. לא מגיעים? פנו את התאריך ב\"המשחקים שלי\".",
          tag: `fixed-${f.id}-${day.key}`,
        });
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

// Two hours before a game, to everyone who said "coming". Runs every 15
// minutes; each run takes the games starting 1:45-2:00 after its scheduled
// time, so each game is in exactly one run. The same runs take the games that
// ended 15-30 minutes before, for the MVP vote. Both go out at night too.
exports.sameDayReminders = onSchedule(
  {schedule: "*/15 * * * *", timeZone: "Asia/Jerusalem"},
  async (event) => {
    const at = new Date(event.scheduleTime || Date.now());
    // Yesterday's too: a game that ended after midnight.
    const near = await bookingsOn([israelDay(-1, at).key, israelDay(0, at).key, israelDay(1, at).key]);
    const due = near.filter((b) => notify.dueSoon(b, at));
    const over = near.filter((b) => notify.dueMvp(b, at));
    let pushes = 0;
    for (const b of due) {
      for (const {uid, msg} of notify.soonPushes(b, b.id)) {
        await push([uid], msg);
        pushes++;
      }
    }
    if (due.length) logger.info("two-hours-before reminders", {games: due.length, pushes});
    let votes = 0;
    for (const b of over) {
      for (const {uid, msg} of notify.mvpPushes(b, b.id)) {
        await push([uid], msg);
        votes++;
      }
    }
    if (over.length) logger.info("mvp pushes", {games: over.length, pushes: votes});
  });

// Lineups drawn between 23:00 and 08:00 wait for this run.
exports.nightLineups = onSchedule(
  {schedule: "0 8 * * *", timeZone: "Asia/Jerusalem"},
  async (event) => {
    const at = new Date(event.scheduleTime || Date.now());
    const keys = Array.from({length: 15}, (_, i) => israelDay(i, at).key);
    const drawn = (await bookingsOn(keys)).filter((b) => notify.drawnLastNight(b, at) && isUpcoming(b.date, b.time, at));
    for (const b of drawn) await pushLineup(b, b.id);
    logger.info("night lineups", {games: drawn.length});
  });

/**
 * A time at a court freed up: email everyone waiting for an overlapping time
 * on that date (except [skipUids]), then clear their waitlist entries.
 */
async function notifyWaitlist(transport, {stadiumId, dateKey, time, skipUids = []}) {
  if (!stadiumId || !dateKey) return 0;
  // A venue that isn't connected can't be booked: nobody is told "book now".
  const court = (await courtsById([stadiumId]))[stadiumId];
  const bookable = !court || court.connected;
  const snap = await admin.firestore().collection("waitlist")
    .where("stadiumId", "==", stadiumId).where("date", "==", dateKey).get();
  const entries = snap.docs.filter((d) => timesOverlap(d.data().time, time));
  if (!entries.length) return 0;
  const users = await usersByUid(entries.map((d) => d.data().userId));
  const day = dayOfKey(dateKey);
  let sent = 0;
  for (const d of entries) {
    const e = d.data();
    const u = users[e.userId];
    if (!bookable) {
      await d.ref.delete().catch(() => {});
      continue;
    }
    if (!skipUids.includes(e.userId)) {
      await push([e.userId], {
        title: `🔔 התפנה! ${day.key} ${e.time}`,
        body: `${e.stadiumName} · מי שמזמין ראשון תופס`,
        tag: `waitlist-${d.id}`,
        link: `${APP_URL}/?court=${encodeURIComponent(e.stadiumId || "")}`,
      });
    }
    if (u && u.email && !skipUids.includes(e.userId)) {
      const {subject, html} = waitlistEmail({name: firstName(u), entry: e, day});
      await sendMail(transport, {to: u.email, subject, html})
        .then(() => sent++)
        .catch((err) => logger.error("waitlist mail failed", {entry: d.id, error: String(err)}));
    }
    await d.ref.delete().catch(() => {});
  }
  return sent;
}

/** Emails of the admins of a court (court_admins doc ids). */
async function courtAdminEmails(stadiumId) {
  if (!stadiumId) return [];
  const snap = await admin.firestore().collection("court_admins")
    .where("stadiumIds", "array-contains", stadiumId).get();
  return snap.docs.map((d) => d.id);
}

// A booking was cancelled (bookings are deleted on cancel). For a game that
// hasn't started yet: tell its players, and tell the court's admin the time
// is free again.
exports.onBookingCancelled = onDocumentDeleted(
  {document: "bookings/{bookingId}", secrets: [GMAIL_APP_PASSWORD]},
  async (event) => {
    // Its friend picks go with it.
    await teams.cleanPicks(admin.firestore(), event.params.bookingId)
      .catch((e) => logger.error("cancel: picks not deleted", {booking: event.params.bookingId, error: String(e)}));
    const b = event.data && event.data.data();
    if (!b || b.isDemo === true || !isUpcoming(b.date, b.time)) {
      logger.info("cancel: nothing to send", {date: b && b.date, time: b && b.time, demo: b && b.isDemo});
      return;
    }
    const day = dayOfKey(b.date);
    const transport = mailer();
    const users = await usersByUid(uidsOf(b));
    const court = (await courtsById([placeIdOf(b)]))[placeIdOf(b)];
    let sent = 0;
    for (const uid of uidsOf(b)) {
      const u = users[uid];
      if (!u || !u.email) continue;
      const {subject, html} = cancelEmail({to: "player", name: firstName(u), booking: b, day, court});
      await sendMail(transport, {to: u.email, subject, html})
        .then(() => sent++)
        .catch((e) => logger.error("cancel mail failed", {uid, error: String(e)}));
    }
    const adminEmails = await courtAdminEmails(b.stadiumId);
    for (const email of adminEmails) {
      const {subject, html} = cancelEmail({to: "admin", booking: b, day});
      await sendMail(transport, {to: email, subject, html})
        .then(() => sent++)
        .catch((e) => logger.error("cancel admin mail failed", {email, error: String(e)}));
    }
    logger.info("cancel mails", {booking: event.params.bookingId, players: uidsOf(b).length, admins: adminEmails.length, sent});
    await push(uidsOf(b), {
      title: `❌ המשחק בוטל · ${day.key} ${b.time}`,
      body: notWithCourt(b, court) ? `${b.stadiumName}` : `${b.stadiumName}. רוצים לשחק? אפשר להזמין שעה אחרת.`,
      tag: `cancel-${event.params.bookingId}`,
      link: notify.linkOf(event.params.bookingId),
    });
    await pushCourtAdmins(b.stadiumId, {
      title: `הזמנה בוטלה · ${day.key} ${b.time}`,
      body: `${b.userName || ""} · ${b.stadiumName}. השעה פנויה שוב.`,
      tag: `cancel-${event.params.bookingId}`,
    });
    await notifyWaitlist(transport, {stadiumId: b.stadiumId, dateKey: b.date, time: b.time, skipUids: uidsOf(b)});
  });

// A weekly fixed slot was freed for a date ("not coming"): tell the court's admin.
exports.onFixedDateFreed = onDocumentUpdated(
  {document: "recurring_blocks/{blockId}", secrets: [GMAIL_APP_PASSWORD]},
  async (event) => {
    const before = event.data.before.data() || {};
    const after = event.data.after.data() || {};
    const was = new Set(before.skipDates || []);
    const freed = (after.skipDates || []).filter((k) => !was.has(k));
    if (!freed.length) return;
    // Not connected: nobody can book the time, so there's no news for the court.
    const court = (await courtsById([after.stadiumId]))[after.stadiumId];
    if (court && !court.connected) return;
    const emails = await courtAdminEmails(after.stadiumId);
    const transport = mailer();
    const slot = {fixed: true, time: fixedTime(after), stadiumName: after.stadiumName || "", reason: after.reason || ""};
    for (const key of freed) {
      if (!isUpcoming(key, slot.time)) continue;
      const {subject, html} = cancelEmail({to: "admin", booking: slot, day: dayOfKey(key)});
      for (const email of emails) {
        await sendMail(transport, {to: email, subject, html})
          .catch((e) => logger.error("freed mail failed", {email, error: String(e)}));
      }
      await pushCourtAdmins(after.stadiumId, {
        title: `שעה קבועה התפנתה · ${key} ${slot.time}`,
        body: `${slot.reason || "הקבוצה"} לא מגיעים. השעה פתוחה להזמנה הפעם.`,
        tag: `freed-${event.params.blockId}-${key}`,
      });
      await notifyWaitlist(transport, {stadiumId: after.stadiumId, dateKey: key, time: slot.time, skipUids: [after.userId]});
    }
  });

// A booking changed:
//  - the organizer drew the teams (drawnAt): everyone coming hears their team,
//    unless it's 23:00-08:00 (then nightLineups sends it at 08:00);
//  - someone joined the game: push to the booker;
//  - the court admin marked "didn't show up" (or undid it): count it on the
//    booker's profile and tell them. At NO_SHOW_LIMIT the rules stop them
//    booking in the app.
exports.onBookingUpdated = onDocumentUpdated(
  {document: "bookings/{bookingId}", secrets: [GMAIL_APP_PASSWORD]},
  async (event) => {
    const before = event.data.before.data() || {};
    const after = event.data.after.data() || {};

    const at = new Date(event.time || Date.now());
    if (notify.lineupNow(before, after, at) && isUpcoming(after.date, after.time, at)) {
      await pushLineup(after, event.params.bookingId);
    }

    const was = new Set(before.playerIds || []);
    // Players the organizer just approved (open games) aren't news to them,
    // nor those who moved up from the waiting list (waitlist.js tells them).
    const approved = (u) => (after.openJoined || {})[u] === true && (before.openJoined || {})[u] !== true;
    const movedUp = (u) => (before.waitIds || []).includes(u);
    const joinedIds = (after.playerIds || []).filter((u) => !was.has(u) && u !== after.userId && !approved(u) && !movedUp(u));
    if (joinedIds.length && after.userId && after.userId !== "manual" && isUpcoming(after.date, after.time)) {
      const oldNames = new Set(before.players || []);
      const names = (after.players || []).filter((n) => !oldNames.has(n));
      // Who holds a spot: "not coming" doesn't.
      const count = openLogic.onList(after).length;
      await push([after.userId], {
        title: `⚽ ${names.join(", ") || "שחקן"} הצטרף למשחק שלך`,
        body: `${after.stadiumName} · ${after.date} ${after.time} · ${count}${after.maxPlayers ? "/" + after.maxPlayers : ""} שחקנים`,
        tag: `join-${event.params.bookingId}`,
        link: notify.linkOf(event.params.bookingId),
      });
    }

    if ((before.noShow === true) === (after.noShow === true)) return;
    const uid = after.userId;
    if (!uid || uid === "manual") return;
    const ref = admin.firestore().collection("users").doc(uid);
    const count = await admin.firestore().runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      const now = (snap.exists && Number(snap.data().noShows)) || 0;
      const next = Math.max(0, now + (after.noShow === true ? 1 : -1));
      tx.set(ref, {noShows: next}, {merge: true});
      return next;
    });
    if (after.noShow !== true) return;
    await push([uid], {
      title: "סומן שלא הגעת להזמנה",
      body: `${after.stadiumName} · ${after.date} ${after.time}. זו הפעם ה-${count} מתוך ${NO_SHOW_LIMIT}.`,
      link: notify.linkOf(event.params.bookingId),
    });
    const users = await usersByUid([uid]);
    const u = users[uid];
    if (!u || !u.email) return;
    const {subject, html} = noShowEmail({
      name: firstName(u), booking: after, day: dayOfKey(after.date), count, limit: NO_SHOW_LIMIT,
    });
    await sendMail(mailer(), {to: u.email, subject, html})
      .catch((e) => logger.error("no-show mail failed", {uid, error: String(e)}));
  });

// Play with a friend (teams.js): the organizer asked for a draw (drawRequest)
// and the picks of players who left or stopped coming. The draw saves
// drawnAt, so onBookingUpdated sends the lineup once, for the write that has
// the teams; that write comes back here without a request and does nothing.
exports.onBookingTeams = onDocumentUpdated("bookings/{bookingId}", async (event) => {
  const before = event.data.before.data() || {};
  const after = event.data.after.data() || {};
  const drew = await teams.onBookingChange(admin.firestore(), event.params.bookingId, before, after, admin.firestore.FieldValue);
  if (drew) logger.info("teams drawn with picks", {booking: event.params.bookingId});
});

// A friend pick was saved, changed or cleared: one that doesn't make sense
// is deleted, and the booking's pairCount follows.
exports.onPickWritten = onDocumentWritten("bookings/{bookingId}/picks/{uid}", async (event) => {
  await teams.onPickChange(admin.firestore(), event.params.bookingId);
});

// Moves court photos that are still base64 in Firestore (from before Storage)
// into Storage, and lists them as URLs: court_photos/{id} {urls, thumbUrls},
// stadiums/{id}.thumbUrl. Runs nightly (nothing to do once all are moved);
// "Force run" in Cloud Scheduler moves them right away.
const PHOTO_BUCKET = "stadium-d5b5f.firebasestorage.app";

async function uploadPhoto(courtId, b64, name) {
  const token = require("crypto").randomUUID();
  const path = `courts/${courtId}/${name}.jpg`;
  await admin.storage().bucket(PHOTO_BUCKET).file(path).save(Buffer.from(b64, "base64"), {
    resumable: false,
    metadata: {
      contentType: "image/jpeg",
      cacheControl: "public, max-age=31536000",
      metadata: {firebaseStorageDownloadTokens: token},
    },
  });
  return `https://firebasestorage.googleapis.com/v0/b/${PHOTO_BUCKET}/o/${encodeURIComponent(path)}?alt=media&token=${token}`;
}

exports.migrateCourtPhotos = onSchedule(
  {schedule: "0 3 * * *", timeZone: "Asia/Jerusalem", timeoutSeconds: 540, memory: "512MiB"},
  async () => {
    const db = admin.firestore();
    const isUrl = (s) => typeof s === "string" && s.startsWith("http");
    let moved = 0;
    await admin.storage().bucket(PHOTO_BUCKET).setCorsConfiguration([{
      origin: ["*"], method: ["GET", "HEAD"], responseHeader: ["Content-Type", "Cache-Control"], maxAgeSeconds: 3600,
    }]);
    const snap = await db.collection("court_photos").get();
    for (const d of snap.docs) {
      const data = d.data();
      const photos = data.urls || data.photos || [];
      const thumbs = data.thumbUrls || data.thumbs || [];
      if (photos.every(isUrl) && thumbs.every(isUrl) && data.urls) continue;
      const stamp = Date.now();
      const urls = [];
      const thumbUrls = [];
      for (let i = 0; i < photos.length; i++) {
        urls.push(isUrl(photos[i]) ? photos[i] : await uploadPhoto(d.id, photos[i], `${stamp}-${i}`));
        if (thumbs[i]) {
          thumbUrls.push(isUrl(thumbs[i]) ? thumbs[i] : await uploadPhoto(d.id, thumbs[i], `${stamp}-${i}_t`));
        } else {
          thumbUrls.push(urls[i]);
        }
        moved++;
      }
      await d.ref.set({urls, thumbUrls, updatedAt: new Date().toISOString()});
      await db.collection("stadiums").doc(d.id).set({
        thumbUrl: thumbUrls[0] || admin.firestore.FieldValue.delete(),
        thumb: admin.firestore.FieldValue.delete(),
      }, {merge: true});
    }
    // A court with only an old base64 thumbnail and no photo list.
    const courts = await db.collection("stadiums").get();
    for (const c of courts.docs) {
      const t = c.data().thumb;
      if (typeof t !== "string" || !t || isUrl(t) || c.data().thumbUrl) continue;
      const url = await uploadPhoto(c.id, t, `${Date.now()}_t`);
      await c.ref.set({thumbUrl: url, thumb: admin.firestore.FieldValue.delete()}, {merge: true});
      moved++;
    }
    logger.info("court photos moved to Storage", {moved});
  });

// A player booked: "your booking is set" by email and push to them, a push to
// the court's admins (see booking.js; bookings the court adds by hand and demo
// bookings are skipped).
exports.onBookingCreated = onDocumentCreated(
  {document: "bookings/{bookingId}", secrets: [GMAIL_APP_PASSWORD]}, async (event) => {
  const id = event.params.bookingId;
  await booking.bookingCreated(event.data && event.data.data(), id, {
    async email(b, day) {
      const u = (await usersByUid([b.userId]))[b.userId];
      if (!u || !u.email || !day) return;
      const court = (await courtsById([placeIdOf(b)]))[placeIdOf(b)];
      const {subject, html} = confirmEmail({name: firstName(u), booking: b, day, court});
      await sendMail(mailer(), {to: u.email, subject, html});
      logger.info("booking confirmation sent", {booking: id});
    },
    push,
    pushCourtAdmins,
    failed: (step, e) => logger.error(`booking ${step} failed`, {booking: id, error: String(e)}),
  });
});

// ==================== KIDS SCHOOL ====================
// A sign-up is created: the parent gets "received" (or "on the waitlist"),
// the venue admins and the group's coach get a push.
// A sign-up changes: the parent hears about approve / reject / promote /
// move / take-out; staff hear about a parent's cancel and a freed seat with
// children waiting.

/** Venue admins' and the group's coach's uids. */
async function schoolStaffUids(venueId, group) {
  const db = admin.firestore();
  const emails = [];
  if (venueId) {
    const admins = await db.collection("court_admins").where("venueIds", "array-contains", venueId).get();
    admins.docs.forEach((d) => emails.push(d.id));
  }
  if (group && group.coachId) {
    const c = await db.collection("school_coaches").doc(group.coachId).get();
    if (c.exists && c.data().active !== false && c.data().email) emails.push(c.data().email);
  }
  if (!emails.length) return [];
  try {
    return await uidsByEmails(emails);
  } catch (e) {
    logger.error("school staff lookup failed", {error: String(e)});
    return [];
  }
}

/** Group, coach name, venue name and court name for a registration's emails. */
async function schoolContext(reg, groupId = reg.groupId) {
  const db = admin.firestore();
  const [g, v] = await Promise.all([
    db.collection("school_groups").doc(groupId || "_").get(),
    db.collection("venues").doc(reg.venueId || "_").get(),
  ]);
  const group = g.exists ? g.data() : null;
  let coachName = "", courtName = "";
  if (group && group.coachId) {
    const c = await db.collection("school_coaches").doc(group.coachId).get();
    if (c.exists && c.data().active !== false) coachName = c.data().name || "";
  }
  if (group && group.stadiumId) courtName = ((await courtsById([group.stadiumId]))[group.stadiumId] || {}).name || "";
  return {group, coachName, courtName, venueName: v.exists ? (v.data().name || "") : ""};
}

async function tellParent(kind, reg, ctx) {
  const msg = school.parentMessage(kind, {...ctx, reg, name: ""});
  if (!msg) return;
  const users = await usersByUid([reg.parentUserId]);
  const u = users[reg.parentUserId];
  const to = (u && u.email) || reg.parentEmail;
  if (to) {
    const named = school.parentMessage(kind, {...ctx, reg, name: u ? firstName(u) : ""});
    await sendMail(mailer(), {to, subject: named.subject, html: named.html})
      .then(() => logger.info("school mail sent", {kind}))
      .catch((e) => logger.error("school mail failed", {kind, error: String(e)}));
  }
  await push([reg.parentUserId], {...msg.push, tag: `school-${kind}`});
}

async function waitingCount(groupId) {
  const snap = await admin.firestore().collection("school_registrations")
    .where("groupId", "==", groupId).where("status", "==", "waitlisted").get();
  return snap.size;
}

exports.onSchoolRegistrationCreated = onDocumentCreated(
  {document: "school_registrations/{regId}", secrets: [GMAIL_APP_PASSWORD]}, async (event) => {
  const reg = event.data && event.data.data();
  if (!reg || !reg.parentUserId) return;
  const kind = reg.status === "waitlisted" ? "created-waitlisted" : reg.status === "pending" ? "created-pending" : null;
  if (!kind) return;
  const ctx = await schoolContext(reg);
  await tellParent(kind, reg, ctx);
  const staff = await schoolStaffUids(reg.venueId, ctx.group);
  const p = school.staffPush(kind, {reg, group: ctx.group});
  if (p) await push(staff, {...p, tag: `school-new-${event.params.regId}`});
});

exports.onSchoolRegistrationUpdated = onDocumentUpdated(
  {document: "school_registrations/{regId}", secrets: [GMAIL_APP_PASSWORD]}, async (event) => {
  const before = event.data.before.data();
  const after = event.data.after.data();
  if (!before || !after) return;
  const {kind, seatFreed} = school.regChange(before, after);
  if (!kind && !seatFreed) return;
  const ctx = await schoolContext(after);
  if (kind && kind !== "cancelled") await tellParent(kind, after, ctx);
  if (kind === "cancelled") {
    const staff = await schoolStaffUids(after.venueId, ctx.group);
    await push(staff, {...school.staffPush("cancelled", {reg: after, group: ctx.group}), tag: `school-cancel-${event.params.regId}`});
  }
  if (seatFreed) {
    // The seat opened in the group the child left (the old one when moved).
    const oldCtx = before.groupId === after.groupId ? ctx : await schoolContext(before, before.groupId);
    const waiting = await waitingCount(before.groupId);
    if (waiting > 0) {
      const staff = await schoolStaffUids(before.venueId, oldCtx.group);
      await push(staff, {...school.staffPush("seat-freed", {reg: before, group: oldCtx.group, waiting}), tag: `school-free-${before.groupId}`});
    }
  }
});

// The school recorded a payment: a push to the parent.
exports.onSchoolPaymentCreated = onDocumentCreated(
  {document: "school_registrations/{regId}/payments/{payId}"}, async (event) => {
  const p = event.data && event.data.data();
  if (!p) return;
  const reg = (await admin.firestore().collection("school_registrations").doc(event.params.regId).get()).data();
  if (!reg || !reg.parentUserId) return;
  await push([reg.parentUserId], {
    title: `💳 התקבל תשלום ₪${Math.round(p.amount || 0)}`,
    body: `${reg.childName || ""} · ${reg.planName || ""}`.trim(),
    tag: `school-pay-${event.params.payId}`,
  });
});

// An update from the venue admin or a coach to a group's parents: email,
// push and an in-app notification to each parent of a child signed up to the
// group (approved or holding a place). The message doc gets sentTo.
exports.onSchoolMessageCreated = onDocumentCreated(
  {document: "school_messages/{msgId}", secrets: [GMAIL_APP_PASSWORD]}, async (event) => {
  const m = event.data && event.data.data();
  if (!m || !m.groupId || !m.text) return;
  const db = admin.firestore();
  const regs = await db.collection("school_registrations")
    .where("groupId", "==", m.groupId).where("status", "in", ["approved", "pending"]).get();
  const parents = [...new Set(regs.docs.map((d) => d.data().parentUserId).filter(Boolean))];
  const ctx = await schoolContext({venueId: m.venueId}, m.groupId);
  const title = school.groupTitle(ctx.group);
  const users = await usersByUid(parents);
  const transport = mailer();
  let mailed = 0;
  for (const uid of parents) {
    const u = users[uid];
    if (!u || !u.email) continue;
    const {subject, html} = school.messageEmail({name: firstName(u), msg: m, groupTitle: title, venueName: ctx.venueName});
    await sendMail(transport, {to: u.email, subject, html})
      .then(() => mailed++)
      .catch((e) => logger.error("school message mail failed", {error: String(e)}));
  }
  await push(parents, {title: `📣 ${title}`, body: String(m.text).slice(0, 180), tag: `school-msg-${event.params.msgId}`});
  const now = new Date().toISOString();
  const batch = db.batch();
  for (const uid of parents) {
    batch.set(db.collection("notifications").doc(), {
      userId: uid, title: `📣 ${title}${ctx.venueName ? " · " + ctx.venueName : ""}`, body: String(m.text),
      read: false, createdAt: now, type: "school_message",
    });
  }
  batch.update(event.data.ref, {sentTo: parents.length, sentAt: admin.firestore.FieldValue.serverTimestamp()});
  await batch.commit();
  logger.info("school message sent", {group: m.groupId, parents: parents.length, mailed});
});

/** A venue's school data, or null when its school is off. */
async function loadSchool(venueId) {
  const db = admin.firestore();
  const v = await db.collection("venues").doc(venueId).get();
  if (!v.exists || v.data().hasTraining !== true) return null;
  const [regs, groups, coaches] = await Promise.all([
    db.collection("school_registrations").where("venueId", "==", venueId).get(),
    db.collection("school_groups").where("venueId", "==", venueId).get(),
    db.collection("school_coaches").where("venueId", "==", venueId).get(),
  ]);
  const list = (snap) => snap.docs.map((d) => ({id: d.id, ...d.data()}));
  return {venueName: v.data().name || "", regs: list(regs), groups: list(groups), coaches: list(coaches)};
}

// Sunday 08:00: the week at each venue's school, to its admins.
exports.schoolWeeklyReport = onSchedule(
  {schedule: "0 8 * * 0", timeZone: "Asia/Jerusalem", secrets: [GMAIL_APP_PASSWORD]},
  async () => {
    const db = admin.firestore();
    const today = israelDay(0);
    const weekAgoMs = Date.now() - 7 * 24 * 3600e3;
    const fromYmd = school.ymd(israelDay(-7).date);
    const toYmd = school.ymd(today.date);
    const admins = await db.collection("court_admins").get();
    const byVenue = {};
    for (const a of admins.docs) {
      if (a.data().dailyReport === false) continue;
      for (const v of a.data().venueIds || []) (byVenue[v] = byVenue[v] || []).push(a.id);
    }
    const transport = mailer();
    let sent = 0;
    for (const [venueId, emails] of Object.entries(byVenue)) {
      const data = await loadSchool(venueId);
      if (!data || !data.groups.length) continue;
      const s = school.schoolStats({...data, day: today.date, sinceMs: weekAgoMs});
      // Money recorded this week (only sign-ups paid lately are read).
      let collected = 0;
      for (const r of data.regs.filter((x) => x.lastPaymentAt && x.lastPaymentAt.toMillis() >= weekAgoMs)) {
        const pays = await db.collection("school_registrations").doc(r.id).collection("payments")
          .where("at", ">=", new Date(weekAgoMs)).get();
        pays.forEach((p) => (collected += Number(p.data().amount || 0)));
      }
      const sessions = (await db.collection("school_sessions").where("venueId", "==", venueId).get()).docs
        .map((d) => d.data()).filter((d) => d.date >= fromYmd && d.date <= toYmd);
      const present = sessions.map((d) => Object.values(d.attendance || {}).filter((x) => x === true).length);
      const week = {
        collected,
        sessions: sessions.length,
        avgPresent: present.length ? Math.round(present.reduce((a, b) => a + b, 0) / present.length) : 0,
      };
      const {subject, html} = school.schoolWeeklyEmail({venueName: data.venueName, s, week});
      for (const to of emails) {
        await sendMail(transport, {to, subject, html})
          .then(() => sent++)
          .catch((e) => logger.error("school weekly mail failed", {to, error: String(e)}));
      }
    }
    logger.info("school weekly reports sent", {sent});
  });

// ==================== COURT ADMINS -> VENUES ====================
// A court admin runs the kids school of the venues their courts belong to:
// court_admins/{email}.venueIds, kept in step with stadiumIds and each
// court's venueId (firestore.rules read venueIds). Runs on every change of an
// admin or of a court's venue, and nightly for everyone.

async function syncAdminVenues(ref, data) {
  const ids = (data && data.stadiumIds) || [];
  const courts = await courtsById(ids);
  const want = [...new Set(ids.map((id) => (courts[id] || {}).venueId).filter(Boolean))].sort();
  const have = [...((data && data.venueIds) || [])].sort();
  if (want.join(",") === have.join(",")) return false;
  await ref.set({venueIds: want}, {merge: true});
  return true;
}

exports.onCourtAdminWritten = onDocumentWritten("court_admins/{email}", async (event) => {
  const after = event.data && event.data.after;
  if (!after || !after.exists) return;
  if (await syncAdminVenues(after.ref, after.data())) logger.info("admin venues synced", {admin: event.params.email});
});

exports.onCourtVenueChanged = onDocumentWritten("stadiums/{courtId}", async (event) => {
  const before = event.data.before.exists ? event.data.before.data() : {};
  const after = event.data.after.exists ? event.data.after.data() : {};
  if (before.venueId === after.venueId) return;
  const admins = await admin.firestore().collection("court_admins")
    .where("stadiumIds", "array-contains", event.params.courtId).get();
  for (const a of admins.docs) await syncAdminVenues(a.ref, a.data());
});

exports.syncAllAdminVenues = onSchedule({schedule: "30 3 * * *", timeZone: "Asia/Jerusalem"}, async () => {
  const admins = await admin.firestore().collection("court_admins").get();
  let changed = 0;
  for (const a of admins.docs) if (await syncAdminVenues(a.ref, a.data())) changed++;
  logger.info("admin venues nightly sync", {changed});
});

// ==================== PUBLIC BOOKING SLOTS ====================
// Bookings are private (booker, players, the court's admin, the owner); the
// app shows taken times and joins by code from booking_slots, kept here in
// step with every booking write, and checked again every night.
exports.onBookingWrittenSlot = onDocumentWritten("bookings/{bookingId}", async (event) => {
  const ref = admin.firestore().collection("booking_slots").doc(event.params.bookingId);
  const after = event.data && event.data.after;
  if (!after || !after.exists) {
    await ref.delete().catch(() => {});
    return;
  }
  await ref.set(bookingSlot(after.data()));
});

exports.syncBookingSlots = onSchedule({schedule: "0 4 * * *", timeZone: "Asia/Jerusalem"}, async () => {
  const db = admin.firestore();
  const [bookings, slots] = await Promise.all([db.collection("bookings").get(), db.collection("booking_slots").get()]);
  const ids = new Set(bookings.docs.map((d) => d.id));
  let writes = 0;
  let batch = db.batch();
  const flush = async () => {
    if (writes % 400 === 0 && writes > 0) {
      await batch.commit();
      batch = db.batch();
    }
  };
  for (const d of bookings.docs) {
    batch.set(db.collection("booking_slots").doc(d.id), bookingSlot(d.data()));
    writes++;
    await flush();
  }
  for (const d of slots.docs) {
    if (!ids.has(d.id)) {
      batch.delete(d.ref);
      writes++;
      await flush();
    }
  }
  await batch.commit();
  logger.info("booking slots synced", {bookings: ids.size});
});

// ==================== CRM: customers per venue ====================
// venue_customers is rebuilt from bookings (functions/crm.js) for every venue
// (the CRM is free): on every booking change for the customers involved, the
// first time a venue is touched after this went live, and every night (debts
// move as days pass).
// Notes and tags (the venue admin's) are never touched here.

const crmOn = (venue) => !!venue;
const israelYmd = () => school.ymd(israelDay(0).date);

async function venueOfCourt(courtId) {
  if (!courtId) return null;
  const c = await admin.firestore().collection("stadiums").doc(courtId).get();
  const venueId = c.exists ? c.data().venueId : null;
  if (!venueId) return null;
  const v = await admin.firestore().collection("venues").doc(venueId).get();
  return v.exists ? {id: venueId, ...v.data()} : null;
}

async function courtsOfVenue(venueId) {
  const snap = await admin.firestore().collection("stadiums").where("venueId", "==", venueId).get();
  return snap.docs.map((d) => d.id);
}

async function bookingsAt(courtIds) {
  const db = admin.firestore();
  const out = [];
  for (let i = 0; i < courtIds.length; i += 30) {
    const snap = await db.collection("bookings").where("stadiumId", "in", courtIds.slice(i, i + 30)).get();
    snap.docs.forEach((d) => out.push(d.data()));
  }
  return out;
}

/** Writes cards (server fields only; notes, tags and cancellations stay). */
async function saveCards(venueId, cards) {
  const db = admin.firestore();
  const list = Object.values(cards);
  for (let i = 0; i < list.length; i += 400) {
    const batch = db.batch();
    for (const card of list.slice(i, i + 400)) {
      batch.set(db.collection("venue_customers").doc(`${venueId}__${card.key}`),
        {...card, updatedAt: admin.firestore.FieldValue.serverTimestamp()}, {merge: true});
    }
    await batch.commit();
  }
  return list.length;
}

async function rebuildVenueCustomers(venueId) {
  const courtIds = await courtsOfVenue(venueId);
  if (!courtIds.length) return 0;
  const cards = crm.buildCustomers({venueId, courtIds, bookings: await bookingsAt(courtIds), today: israelYmd()});
  return saveCards(venueId, cards);
}

/** Recomputes the cards of the customers in one booking (before and after). */
async function refreshCustomers(venue, keys) {
  const db = admin.firestore();
  const courtIds = await courtsOfVenue(venue.id);
  // By id: one booking can come back from several queries.
  const byId = new Map();
  const add = (snap) => snap.docs.forEach((d) => byId.set(d.id, d.data()));
  let manualRead = false;
  for (const key of keys) {
    if (key.startsWith("tel_")) {
      // Hand-entered bookings (userId "manual"): read once, the phone is matched in buildCustomers.
      if (!manualRead) add(await db.collection("bookings").where("userId", "==", "manual").get());
      manualRead = true;
    } else {
      add(await db.collection("bookings").where("userId", "==", key).get());
      add(await db.collection("bookings").where("playerIds", "array-contains", key).get());
    }
  }
  const all = crm.buildCustomers({venueId: venue.id, courtIds, bookings: [...byId.values()], today: israelYmd()});
  const wanted = {};
  for (const key of keys) if (all[key]) wanted[key] = all[key];
  return saveCards(venue.id, wanted);
}

exports.onBookingWrittenCrm = onDocumentWritten("bookings/{bookingId}", async (event) => {
  const before = event.data.before.exists ? event.data.before.data() : null;
  const after = event.data.after.exists ? event.data.after.data() : null;
  const b = after || before;
  const venue = await venueOfCourt(b && b.stadiumId);
  if (!crmOn(venue)) return;
  const keys = new Set();
  for (const x of [before, after]) if (x) crm.customersOf(x).forEach((c) => keys.add(c.key));
  if (!keys.size) return;
  // A cancelled booking is deleted: count it for the booker if it was still ahead.
  if (before && !after && crm.bookingYmd(before) >= israelYmd()) {
    const booker = crm.customersOf(before).find((c) => c.role === "booker");
    if (booker) {
      await admin.firestore().collection("venue_customers").doc(`${venue.id}__${booker.key}`)
        .set({venueId: venue.id, key: booker.key, cancellations: admin.firestore.FieldValue.increment(1)}, {merge: true});
    }
  }
  await refreshCustomers(venue, [...keys]);
});

// A venue's customer cards are built in full the first time its doc changes
// (crmBuiltAt marks it), so existing customers appear without waiting a night.
exports.onVenueCrmTurnedOn = onDocumentUpdated("venues/{venueId}", async (event) => {
  if (event.data.after.data().crmBuiltAt) return;
  const n = await rebuildVenueCustomers(event.params.venueId);
  await event.data.after.ref.set({crmBuiltAt: admin.firestore.FieldValue.serverTimestamp()}, {merge: true});
  logger.info("crm built", {venue: event.params.venueId, customers: n});
});

exports.rebuildCustomersNightly = onSchedule({schedule: "30 4 * * *", timeZone: "Asia/Jerusalem"}, async () => {
  const venues = await admin.firestore().collection("venues").get();
  for (const v of venues.docs) {
    await rebuildVenueCustomers(v.id).catch((e) => logger.error("crm rebuild failed", {venue: v.id, error: String(e)}));
  }
});

// ==================== STORE ====================
// Orders are placed here (prices and stock from the products, in one
// transaction); a cancelled order gives its stock back; the venue's admins
// hear about new orders and the customer hears when it's ready. Store
// purchases show on the customer's CRM card.

const storeFs = () => ({FieldValue: admin.firestore.FieldValue, FieldPath: admin.firestore.FieldPath});

async function venueAdminUids(venueId) {
  const snap = await admin.firestore().collection("court_admins").where("venueIds", "array-contains", venueId).get();
  if (snap.empty) return [];
  try {
    return await uidsByEmails(snap.docs.map((d) => d.id));
  } catch (e) {
    return [];
  }
}

/** The customer's store total on their CRM card at the venue (CRM on). */
async function syncStoreOnCard(order) {
  if (!order || !order.userId || !order.venueId) return;
  const v = await admin.firestore().collection("venues").doc(order.venueId).get();
  if (!v.exists || !crmOn(v.data())) return;
  const db = admin.firestore();
  const orders = await db.collection("store_orders").where("userId", "==", order.userId).where("venueId", "==", order.venueId).get();
  const live = orders.docs.map((d) => d.data()).filter((o) => ["new", "ready", "picked_up"].includes(o.status));
  const ref = db.collection("venue_customers").doc(`${order.venueId}__${order.userId}`);
  const card = await ref.get();
  await ref.set({
    venueId: order.venueId, key: order.userId, userId: order.userId,
    ...(card.exists ? {} : {name: order.userName || "", phone: crm.normPhone(order.phone)}),
    storeSpent: live.reduce((s, o) => s + Number(o.total || 0), 0),
    storeOrders: live.length,
  }, {merge: true});
}

exports.onStoreOrderCreated = onDocumentCreated("store_orders/{orderId}", async (event) => {
  const result = await store.placeOrder(admin.firestore(), event.params.orderId, storeFs());
  if (result !== "new") return;
  const order = (await admin.firestore().collection("store_orders").doc(event.params.orderId).get()).data();
  const items = (order.items || []).map((i) => `${i.qty}× ${i.name}${i.size ? " " + i.size : ""}`).join(", ");
  await push(await venueAdminUids(order.venueId), {
    title: `🛍️ הזמנה חדשה מהחנות · ₪${Math.round(order.total || 0)}`,
    body: `${order.userName || ""}${order.phone ? " · " + order.phone : ""} · ${items}`,
    tag: `store-${event.params.orderId}`,
  });
  await syncStoreOnCard(order);
});

exports.onStoreOrderUpdated = onDocumentUpdated("store_orders/{orderId}", async (event) => {
  const before = event.data.before.data();
  const after = event.data.after.data();
  if (!before || !after || before.status === after.status) return;
  if (after.status === "cancelled" && ["new", "ready"].includes(before.status)) {
    await store.restock(admin.firestore(), event.params.orderId, storeFs());
  }
  if (after.status === "ready" && after.userId) {
    await push([after.userId], {
      title: "🛍️ ההזמנה שלך מוכנה לאיסוף",
      body: (after.items || []).map((i) => `${i.qty}× ${i.name}${i.size ? " " + i.size : ""}`).join(", "),
      tag: `store-ready-${event.params.orderId}`,
    });
  }
  await syncStoreOnCard(after);
});

// ==================== PLAYER GAMES ====================
// A seat opens (a player cancels, or the organizer takes them out): the first
// on the waitlist gets it (functions/games.js) and hears about it; a guest
// has no app, so the organizer is told to message them. The organizer hears
// about cancellations. A cancelled game: every player with an account hears.

async function gameCodeOf(gameId) {
  const m = await admin.firestore().collection("games").doc(gameId).collection("private").doc("meta").get();
  return m.exists ? m.data().code || "" : "";
}
const gameLinkOf = (code) => code ? `${APP_URL}/?game=${code}` : APP_URL;

async function tellPlayer(gameId, game, uid, kind) {
  const db = admin.firestore();
  const [player, contact] = await Promise.all([
    db.collection("games").doc(gameId).collection("players").doc(uid).get(),
    db.collection("games").doc(gameId).collection("contacts").doc(uid).get(),
  ]);
  const p = player.exists ? player.data() : {};
  const c = contact.exists ? contact.data() : {};
  const when = game.startAt ? games.gameWhen(game.startAt.toDate()) : "";
  if (p.guest === true) {
    // No app: the organizer messages them.
    if (kind === "promoted") {
      await push([game.organizerId], {
        title: `🔔 ${p.name || "אורח"} עלה מרשימת ההמתנה`,
        body: `${game.venueName || ""} · ${when}. אין לו אפליקציה: שלח לו הודעה${c.phone ? " · " + c.phone : ""}`,
        tag: `game-promoted-${gameId}-${uid}`,
      });
    }
  } else {
    await push([uid], kind === "promoted"
      ? {title: "🎉 נכנסת למשחק!", body: `${game.venueName || ""} · ${when}`, tag: `game-in-${gameId}`}
      : {title: "המשחק בוטל", body: `${game.venueName || ""} · ${when}`, tag: `game-cancel-${gameId}`});
  }
  const email = c.email || "";
  if (email) {
    const {subject, html} = games.gameEmail(kind, {name: (p.name || ""), game, link: gameLinkOf(await gameCodeOf(gameId))});
    await sendMail(mailer(), {to: email, subject, html})
      .catch((e) => logger.error("game mail failed", {kind, error: String(e)}));
  }
}

/** users/{uid}/my_games/{gameId}: the player's own list of games. */
async function syncMyGame(gameId, uid, player) {
  const db = admin.firestore();
  const ref = db.collection("users").doc(uid).collection("my_games").doc(gameId);
  if (!player) return ref.delete().catch(() => {});
  const game = (await db.collection("games").doc(gameId).get()).data();
  if (!game) return;
  await ref.set({
    gameId, code: await gameCodeOf(gameId), venueName: game.venueName || "", venueCity: game.venueCity || "",
    startAt: game.startAt || null, organizerId: game.organizerId || "", myStatus: player.status || "",
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
}

exports.onGamePlayerWritten = onDocumentWritten(
  {document: "games/{gameId}/players/{uid}", secrets: [GMAIL_APP_PASSWORD]}, async (event) => {
  const before = event.data.before.exists ? event.data.before.data() : null;
  const after = event.data.after.exists ? event.data.after.data() : null;
  await syncMyGame(event.params.gameId, event.params.uid, after).catch((e) => logger.error("my_games sync failed", {error: String(e)}));
  if (!before || !after || before.status === after.status) return;
  if (after.status !== "cancelled") return;
  const {gameId, uid} = event.params;
  const db = admin.firestore();
  const game = (await db.collection("games").doc(gameId).get()).data();
  if (!game || game.status !== "open") return;
  if (uid !== game.organizerId) {
    await push([game.organizerId], {
      title: `↩️ ${after.name || ""} ביטל`,
      body: `${game.venueName || ""} · ${game.confirmedCount || 0}/${game.maxPlayers || 0} בפנים`,
      tag: `game-left-${gameId}`,
    });
  }
  if (before.status !== "confirmed") return;
  const promoted = await games.promoteFromWaitlist(db, gameId, admin.firestore.FieldValue);
  for (const p of promoted) await tellPlayer(gameId, game, p, "promoted");
  logger.info("game waitlist", {gameId, promoted});
});

exports.onGameUpdated = onDocumentUpdated(
  {document: "games/{gameId}", secrets: [GMAIL_APP_PASSWORD]}, async (event) => {
  const before = event.data.before.data();
  const after = event.data.after.data();
  if (!before || !after) return;
  const {gameId} = event.params;
  // Cancelled by the organizer: everyone in it hears.
  if (before.status !== "cancelled" && after.status === "cancelled") {
    const players = await admin.firestore().collection("games").doc(gameId).collection("players")
      .where("status", "in", ["confirmed", "waitlisted"]).get();
    for (const p of players.docs) if (p.id !== after.organizerId) await tellPlayer(gameId, after, p.id, "cancelled");
    return;
  }
  // The organizer added seats: waiting players move up.
  if (after.status === "open" && Number(after.maxPlayers) > Number(before.maxPlayers)) {
    const promoted = await games.promoteFromWaitlist(admin.firestore(), gameId, admin.firestore.FieldValue);
    for (const p of promoted) await tellPlayer(gameId, after, p, "promoted");
  }
});

// Every hour: a weekly game that ended makes next week's game (new link; the
// organizer is in and is told to send it), and players get a reminder
// (email + push) between a day and two hours before a game.
exports.gamesHourly = onSchedule(
  {schedule: "5 * * * *", timeZone: "Asia/Jerusalem", secrets: [GMAIL_APP_PASSWORD]}, async () => {
  const db = admin.firestore();
  const fs = {FieldValue: admin.firestore.FieldValue, Timestamp: admin.firestore.Timestamp};
  const now = new Date();
  const transport = mailer();

  const weekly = await db.collection("games").where("weeklyPending", "==", true).get();
  for (const d of weekly.docs) {
    const made = await games.createNextWeekly(db, d.id, fs).catch((e) => {
      logger.error("next weekly failed", {game: d.id, error: String(e)});
      return null;
    });
    if (!made) continue;
    const link = gameLinkOf(made.code);
    const opensAt = made.game.opensAt.toDate();
    await push([made.game.organizerId], {
      title: "⚽ המשחק של השבוע הבא מוכן",
      body: `${made.game.venueName || ""} · ${games.gameWhen(made.game.startAt.toDate())}. שלח את הקישור החדש לקבוצה`,
      tag: `game-next-${made.gameId}`,
    });
    const contact = (await db.collection("games").doc(made.gameId).collection("contacts").doc(made.game.organizerId).get()).data()
      || (await db.collection("games").doc(d.id).collection("contacts").doc(made.game.organizerId).get()).data() || {};
    if (contact.email) {
      const {subject, html} = games.nextWeekEmail({name: made.game.organizerName || "", game: made.game, link, opensAt});
      await sendMail(transport, {to: contact.email, subject, html}).catch((e) => logger.error("next week mail failed", {error: String(e)}));
    }
    logger.info("weekly game made", {from: d.id, next: made.gameId});
  }

  // Finished games count for their court (games played, unique players).
  const ended = await db.collection("games").where("counted", "==", false)
    .where("startAt", "<=", admin.firestore.Timestamp.fromDate(now)).get();
  for (const d of ended.docs) {
    await games.countFinishedGame(db, d.id, admin.firestore.FieldValue, now)
      .catch((e) => logger.error("game count failed", {game: d.id, error: String(e)}));
  }

  const soon = await db.collection("games").where("status", "==", "open")
    .where("startAt", ">", admin.firestore.Timestamp.fromDate(new Date(now.getTime() + 2 * 3600e3)))
    .where("startAt", "<=", admin.firestore.Timestamp.fromDate(new Date(now.getTime() + 24 * 3600e3))).get();
  for (const d of soon.docs) {
    const game = d.data();
    if (game.reminderSent === true) continue;
    await d.ref.update({reminderSent: true});
    const players = await d.ref.collection("players").where("status", "==", "confirmed").get();
    const link = gameLinkOf(await gameCodeOf(d.id));
    const members = players.docs.filter((p) => p.data().guest !== true).map((p) => p.id);
    await push(members, {title: "⚽ תזכורת: יש לך משחק", body: `${game.venueName || ""} · ${games.gameWhen(game.startAt.toDate())}`, tag: `game-remind-${d.id}`});
    for (const p of players.docs) {
      const c = (await d.ref.collection("contacts").doc(p.id).get()).data() || {};
      if (!c.email) continue;
      const {subject, html} = games.reminderEmail({name: p.data().name || "", game, link});
      await sendMail(transport, {to: c.email, subject, html}).catch((e) => logger.error("game reminder failed", {error: String(e)}));
    }
    logger.info("game reminders", {game: d.id, players: players.size});
  }
});

// The owner merged a duplicate court into another: games, counts and
// players move over (functions/games.js).
exports.onCommunityVenueMerged = onDocumentUpdated("community_venues/{venueId}", async (event) => {
  const before = event.data.before.data();
  const after = event.data.after.data();
  if (!after || !after.mergedInto || (before && before.mergedInto === after.mergedInto)) return;
  const r = await games.mergeCommunityVenues(admin.firestore(), event.params.venueId, after.mergedInto, admin.firestore.FieldValue);
  logger.info("courts merged", {from: event.params.venueId, to: after.mergedInto, ...r});
});

// ==================== COURT REQUESTS ====================
// A player asks to add a court: the owner gets a push. The owner approves
// (the court is added) or declines: the player gets a push.
const OWNER_EMAIL = "mansourshady69@gmail.com"; // same as kOwnerEmail in the app and isOwner() in the rules

exports.onCourtRequestCreated = onDocumentCreated("court_requests/{reqId}", async (event) => {
  const r = event.data && event.data.data();
  if (!r) return;
  const owner = await uidsByEmails([OWNER_EMAIL]).catch(() => []);
  await push(owner, {
    title: `📍 בקשה להוסיף מגרש: ${r.name || ""}`,
    body: `${r.city || ""}${r.requestedByName ? " · מ" + r.requestedByName : ""}`,
    tag: `court-request-${event.params.reqId}`,
  });
});

exports.onCourtRequestUpdated = onDocumentUpdated("court_requests/{reqId}", async (event) => {
  const before = event.data.before.data();
  const after = event.data.after.data();
  if (!before || !after || before.status === after.status || !after.requestedBy) return;
  if (after.status === "approved") {
    await push([after.requestedBy], {title: "✅ המגרש נוסף", body: `${after.name || ""}: אפשר לארגן בו משחק`, tag: `court-request-${event.params.reqId}`});
  } else if (after.status === "declined") {
    await push([after.requestedBy], {title: "הבקשה להוסיף מגרש לא אושרה", body: after.name || "", tag: `court-request-${event.params.reqId}`});
  }
});

// ==================== JOINS AND OPEN GAMES ====================
// Only the server puts a player in a game (the rules let no app do it):
// a link with the game's secret, the 4-digit code (wrong tries limited),
// or the organizer's yes to a request (open_games.js). The app calls these.

/** Where a call comes from, for the limit on wrong codes per network. */
const ipOf = (req) => String((req.rawRequest && req.rawRequest.headers && req.rawRequest.headers["x-forwarded-for"]) || "")
  .split(",")[0].trim() || (req.rawRequest && req.rawRequest.ip) || "";

const openDeps = {
  push,
  FieldValue: admin.firestore.FieldValue,
  photoOf: async (uid) => (await admin.auth().getUser(uid)).photoURL || "",
};

/** A callable: a refusal reaches the app as failed-precondition with {reason, ...}. */
const callable = (fn) => onCall({cors: true}, async (req) => {
  try {
    return await fn(admin.firestore(), req.auth, req.data || {}, new Date(), {...openDeps, ip: ipOf(req)});
  } catch (e) {
    if (e instanceof joins.Refused) throw new HttpsError("failed-precondition", e.reason, {reason: e.reason, ...e.extra});
    logger.error("call failed", {error: String(e), stack: e && e.stack});
    throw new HttpsError("internal", "error");
  }
});

exports.joinGame = callable(joins.joinGame);
exports.previewByCode = callable(joins.previewByCode);
exports.newJoinLink = callable(joins.newJoinLink);
exports.joinWaitlist = callable(waitlist.joinWaitlist);
exports.leaveWaitlist = callable(waitlist.leaveWaitlist);
exports.setOpenGame = callable(openGames.setOpenGame);
exports.requestToJoin = callable(openGames.requestToJoin);
exports.cancelRequest = callable(openGames.cancelRequest);
exports.answerRequest = callable(openGames.answerRequest);
exports.removePlayer = callable(openGames.removePlayer);
exports.markNoShow = callable(openGames.markNoShow);
exports.handleReport = callable(openGames.handleReport);
exports.forgetOpenGames = callable(openGames.forgetOpenGames);

// Every booking write: a token and a code of its own, and the open game's
// public card (closing it when full; requests still waiting expire).
exports.onBookingWrittenOpen = onDocumentWritten("bookings/{bookingId}", async (event) => {
  const before = event.data.before.exists ? event.data.before.data() : null;
  const after = event.data.after.exists ? event.data.after.data() : null;
  const db = admin.firestore();
  const now = new Date(event.time || Date.now());
  if (await joins.keepJoinSecrets(db, event.params.bookingId, before, after, now)) return; // comes back with them
  await openGames.onBookingOpen(db, event.params.bookingId, before, after, now, push);
});

// Every booking write: a spot that freed up (someone left, was taken out or
// said "not coming", from any version of the app) goes to the first on the
// waiting list, in a transaction, never past the limit (waitlist.js).
exports.onBookingWaitlist = onDocumentWritten("bookings/{bookingId}", async (event) => {
  const before = event.data.before.exists ? event.data.before.data() : null;
  const after = event.data.after.exists ? event.data.after.data() : null;
  const now = new Date(event.time || Date.now());
  const moved = await waitlist.onBookingWaitlist(admin.firestore(), event.params.bookingId, before, after, now,
    {push, FieldValue: admin.firestore.FieldValue});
  if (moved.length) logger.info("moved up from the waiting list", {booking: event.params.bookingId, players: moved.length});
});

exports.onReportCreated = onDocumentCreated("reports/{reportId}", async (event) => {
  const r = event.data && event.data.data();
  if (r) await openGames.onReport(r, push, (email) => uidsByEmails([email]));
});

// Open games close two hours before; organizers missing players tomorrow
// hear it once, from noon (never at night). Moves up from a waiting list
// held back by the night are pushed in the morning.
exports.openGamesTick = onSchedule({schedule: "*/15 * * * *", timeZone: "Asia/Jerusalem"}, async (event) => {
  const now = new Date(event.scheduleTime || Date.now());
  const done = await openGames.openGamesTick(admin.firestore(), now, {push, bookingsOn, tomorrow: israelDay(1, now).key});
  if (done.closed || done.nudged || done.dropped) logger.info("open games", done);
  const moved = await waitlist.tick(admin.firestore(), now, {push});
  if (moved) logger.info("waiting list pushes from the night", {players: moved});
});
