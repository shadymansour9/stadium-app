// Open games on the server, against the Firestore emulator: opening and
// the public card, asking (the message, the phone, the limits, overlaps,
// bans, four at once), the organizer's yes and no, taking a player out,
// "didn't come" and the ban, reports and the owner's suspension, and the
// 15-minute job (closing two hours before, the day-before nudge). Run from
// the project root:
//   firebase emulators:exec --only firestore --project demo-stadium "node functions/open_games.test.js"
const assert = require("assert");
const admin = require("firebase-admin");
const og = require("./open_games");
const joins = require("./joins");
const {israelTime} = require("./notify");

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error("run inside firebase emulators:exec");
admin.initializeApp({projectId: "demo-stadium"});
const db = admin.firestore();
const {FieldValue} = admin.firestore;

const NOW = israelTime(2026, 12, 24, 12, 0);
const DAY = 864e5;
const TOKEN = "Abcdefghijklmnopqrstuv";
const OWNER = "mansourshady69@gmail.com";
const auth = (uid, {provider = "password", email = `${uid}@test.com`} = {}) =>
  ({uid, token: {firebase: {sign_in_provider: provider}, email, email_verified: true}});

let pushes = [];
const push = async (uids, msg) => {
  pushes.push({uids: [...uids], msg});
};
const deps = {push, FieldValue, photoOf: async (uid) => `https://photos.example/${uid}.jpg`};
const pushedTo = (uid) => pushes.filter((p) => p.uids.includes(uid)).map((p) => p.msg.title);

/** dana's game on 26/12 at 18:00 in fives (14 at most): dana, avi, moshe. */
const game = (more = {}) => ({
  userId: "dana", userName: "Dana Levi", stadiumId: "s1", stadiumName: "Court 1", date: "26/12", time: "18:00 - 20:00",
  maxPlayers: 14, bookingCode: "4821", joinToken: TOKEN, phone: "0501234567",
  playerIds: ["dana", "avi", "moshe"], players: ["Dana", "Avi", "Moshe"], roster: {dana: "Dana", avi: "Avi", moshe: "Moshe"},
  attending: {avi: "yes", moshe: "yes"}, ...more,
});
const MSG = "שוער, משחק כל שבוע";

async function clear() {
  pushes = [];
  for (const c of ["bookings", "open_games", "users", "reports", "stadiums", "venues", "notifications", "rate_limits"]) {
    const docs = await db.collection(c).listDocuments();
    await Promise.all(docs.map((d) => db.recursiveDelete(d)));
  }
  await db.doc("stadiums/s1").set({name: "Court 1", venueId: "v1", type: "football"});
  await db.doc("venues/v1").set({name: "Sport Center", region: "חיפה", regionEn: "Haifa"});
}

async function reason(p) {
  try {
    await p;
    return "ok";
  } catch (e) {
    if (e instanceof joins.Refused) return e.reason;
    throw e;
  }
}

/** A booking write and what the trigger (onBookingWrittenOpen) does after it. */
async function write(id, update, now = NOW) {
  const ref = db.doc(`bookings/${id}`);
  const before = (await ref.get()).data() || null;
  if (update === null) await ref.delete();
  else if (before) await ref.update(update);
  else await ref.set(update);
  await settle(id, before, now);
}
async function settle(id, before, now = NOW) {
  // As the trigger would: each write it makes comes back once more.
  for (let i = 0; i < 4; i++) {
    const after = (await db.doc(`bookings/${id}`).get()).data() || null;
    await og.onBookingOpen(db, id, before, after, now, push);
    const again = (await db.doc(`bookings/${id}`).get()).data() || null;
    if (JSON.stringify(again && again.openGame) === JSON.stringify(after && after.openGame)) return;
    before = after;
  }
}
const booking = async (id = "g1") => (await db.doc(`bookings/${id}`).get()).data();
const card = async (id = "g1") => (await db.doc(`open_games/${id}`).get()).data();
const req = async (uid, id = "g1") => (await db.doc(`open_games/${id}/requests/${uid}`).get()).data();
const mine = async (uid, id = "g1") => (await db.doc(`users/${uid}/join_requests/${id}`).get()).data();

async function openGame(more = {}, missing = 3) {
  await write("g1", game(more));
  await og.setOpenGame(db, auth("dana"), {bookingId: "g1", on: true, missing, note: "  שוער  "}, NOW);
  await settle("g1", {...game(more)});
}
const ask = (uid, more = {}) => og.requestToJoin(db, auth(uid), {bookingId: "g1", message: MSG, ...more}, more.now || NOW, deps);

const tests = [];
const test = (name, fn) => tests.push([name, fn]);

// ---------- opening ----------

test("a game at the public court: its city is every city, as the app reads it", async () => {
  await db.doc("venues/public").set({name: "מגרש ציבורי", region: "כל הערים", regionEn: "All cities"});
  await db.doc("stadiums/public_1").set({name: "מגרש ציבורי", venueId: "public", type: "Football"});
  await db.doc("bookings/g1").set(game({stadiumId: "", placeId: "public_1", ownGame: true, stadiumName: "מגרש ציבורי", openGame: {on: true, missing: 2, note: ""}}));
  await og.onBookingOpen(db, "g1", null, (await db.doc("bookings/g1").get()).data(), NOW, push);
  const c = (await db.doc("open_games/g1").get()).data();
  assert.deepStrictEqual([c.status, c.stadiumName, c.city, c.ownGame, c.placeId], ["open", "מגרש ציבורי", "All cities", true, "public_1"]);
});

test("the organizer opens: the public card, no phones, the city of the court", async () => {
  await openGame();
  const b = await booking();
  assert.deepStrictEqual({on: b.openGame.on, missing: b.openGame.missing, note: b.openGame.note}, {on: true, missing: 3, note: "שוער"});
  const c = await card();
  assert.strictEqual(c.status, "open");
  assert.strictEqual(c.city, "Haifa");
  assert.strictEqual(c.venueName, "Sport Center");
  assert.strictEqual(c.organizerName, "Dana");
  assert.strictEqual(c.sport, "football");
  assert.strictEqual(c.players, 3);
  assert.strictEqual(c.startAt.toMillis(), israelTime(2026, 12, 26, 18, 0).getTime());
  assert.ok(!JSON.stringify(c).includes("0501234567") && !("joinToken" in c) && !("bookingCode" in c));
});

test("only the organizer, more than two hours before, 1 to 10 and the room left", async () => {
  await write("g1", game());
  const open = (uid, more = {}, now = NOW) => reason(og.setOpenGame(db, auth(uid), {bookingId: "g1", on: true, missing: 3, ...more}, now));
  assert.strictEqual(await open("avi"), "not_organizer");
  assert.strictEqual(await open("dana", {}, israelTime(2026, 12, 26, 16, 0)), "too_late");
  assert.strictEqual(await open("dana", {missing: 0}), "settings");
  assert.strictEqual(await open("dana", {missing: 12}), "settings");
  assert.strictEqual(await open("dana", {note: "x".repeat(81)}), "settings");
  await write("g2", game({maxPlayers: 3}));
  assert.strictEqual(await reason(og.setOpenGame(db, auth("dana"), {bookingId: "g2", on: true, missing: 1}, NOW)), "full");
  assert.strictEqual(await reason(og.setOpenGame(db, auth("dana"), {bookingId: "nope", on: true, missing: 1}, NOW)), "gone");
});

test("the organizer closes it: the card closes, requests still waiting expire with a push", async () => {
  await openGame();
  await ask("rami");
  const before = await booking();
  await og.setOpenGame(db, auth("dana"), {bookingId: "g1", on: false}, NOW);
  await settle("g1", before);
  assert.strictEqual((await card()).status, "closed");
  assert.strictEqual((await booking()).openGame.closedBy, "organizer");
  assert.strictEqual((await req("rami")).status, "expired");
  assert.strictEqual((await mine("rami")).status, "expired");
  assert.deepStrictEqual(pushedTo("rami"), ["המשחק נסגר לבקשות"]);
});

// ---------- asking ----------

test("a request: the message, the numbers, the photo and city, the organizer's push", async () => {
  await openGame();
  await db.doc("users/rami").set({name: "Rami Cohen", city: "Acre", phone: "0521111111"});
  // A finished game rami played with avi (on this list) and someone else.
  await db.doc("bookings/old1").set({userId: "avi", date: "1/12", time: "20:00 - 21:30", playerIds: ["avi", "rami", "tal"],
    attending: {rami: "yes", avi: "yes"}});
  await ask("rami", {message: "  שוער,   משחק כל שבוע "});
  const r = await req("rami");
  assert.strictEqual(r.status, "pending");
  assert.strictEqual(r.message, "שוער, משחק כל שבוע");
  assert.strictEqual(r.name, "Rami Cohen");
  assert.strictEqual(r.city, "Acre");
  assert.strictEqual(r.photoUrl, "https://photos.example/rami.jpg");
  assert.strictEqual(r.sharePhone, false);
  assert.ok(!("phone" in r));
  assert.deepStrictEqual(r.stats, {games: 1, promised: 1, came: 1, noShows: 0, playedWith: 1, playedWithNames: ["Avi"]});
  assert.strictEqual((await mine("rami")).status, "pending");
  assert.deepStrictEqual(pushedTo("dana"), ["Rami רוצה להצטרף"]);
});

test("the phone only when the player shares it", async () => {
  await openGame();
  await db.doc("users/noa").set({name: "Noa", phone: "0529999999"});
  await ask("noa", {sharePhone: true});
  assert.strictEqual((await req("noa")).phone, "0529999999");
});

test("refused: guests, your own game, a game that isn't open, no message, the second time", async () => {
  await write("g1", game());
  assert.strictEqual(await reason(ask("rami")), "closed");
  await openGame();
  assert.strictEqual(await reason(og.requestToJoin(db, auth("g1", {provider: "anonymous"}), {bookingId: "g1", message: MSG}, NOW, deps)), "guest");
  assert.strictEqual(await reason(ask("dana")), "in");
  assert.strictEqual(await reason(ask("avi")), "in");
  assert.strictEqual(await reason(ask("rami", {message: "hey"})), "message");
  assert.strictEqual(await reason(ask("rami")), "ok");
  assert.strictEqual(await reason(ask("rami")), "pending");
  assert.strictEqual(await reason(ask("rami", {now: israelTime(2026, 12, 26, 16, 0)})), "closed");
});

test("blocked by the organizer: refused, and it reads like any refusal", async () => {
  await openGame();
  await db.doc("users/dana/blocks/rami").set({name: "Rami", at: NOW});
  assert.strictEqual(await reason(ask("rami")), "refused");
  assert.strictEqual(await req("rami"), undefined);
  assert.deepStrictEqual(pushes, []);
});

test("at most 3 open requests, and four sent at once: 3 pass", async () => {
  for (const id of ["a", "b", "c", "d"]) {
    await write(id, game({date: "26/12", time: `${{a: "08", b: "10", c: "12", d: "14"}[id]}:00 - ${{a: "09", b: "11", c: "13", d: "15"}[id]}:30`}));
    await og.setOpenGame(db, auth("dana"), {bookingId: id, on: true, missing: 2}, NOW);
  }
  const results = await Promise.all(["a", "b", "c", "d"].map((id) =>
    reason(og.requestToJoin(db, auth("rami"), {bookingId: id, message: MSG}, NOW, deps))));
  assert.strictEqual(results.filter((r) => r === "ok").length, 3);
  assert.deepStrictEqual(results.filter((r) => r !== "ok"), ["too_many"]);
  // Taking one back frees a place.
  const asked = (await db.collection("users/rami/join_requests").where("status", "==", "pending").get()).docs.map((d) => d.id);
  const left = ["a", "b", "c", "d"].find((id) => !asked.includes(id));
  await og.cancelRequest(db, auth("rami"), {bookingId: asked[0]}, NOW);
  assert.strictEqual(await reason(og.requestToJoin(db, auth("rami"), {bookingId: left, message: MSG}, NOW, deps)), "ok");
  assert.strictEqual(await reason(og.cancelRequest(db, auth("rami"), {bookingId: asked[0]}, NOW)), "answered");
});

test("no request for a game at the same time as another of yours, or of another request", async () => {
  await openGame();
  await db.doc("bookings/mine").set(game({userId: "tal", playerIds: ["tal"], time: "19:00 - 20:30", date: "26/12"}));
  assert.strictEqual(await reason(ask("tal")), "overlap");
  // Another open game at the same hour that rami already asked for.
  await write("g2", game({stadiumName: "Court 2", time: "17:00 - 19:00"}));
  await og.setOpenGame(db, auth("dana"), {bookingId: "g2", on: true, missing: 2}, NOW);
  await og.requestToJoin(db, auth("rami"), {bookingId: "g2", message: MSG}, NOW, deps);
  assert.strictEqual(await reason(ask("rami")), "overlap");
  // A game of yours that's over doesn't count.
  await db.doc("bookings/past").set(game({userId: "noa", playerIds: ["noa"], date: "20/12"}));
  assert.strictEqual(await reason(ask("noa")), "ok");
});

test("a player who is banned can't ask until it ends", async () => {
  await openGame();
  await db.doc("users/rami").set({name: "Rami", openBanUntil: new Date(NOW.getTime() + 3 * DAY)});
  let refused;
  try {
    await ask("rami");
  } catch (e) {
    refused = e;
  }
  assert.strictEqual(refused.reason, "banned");
  assert.strictEqual(refused.extra.until, NOW.getTime() + 3 * DAY);
});

// ---------- answers ----------

test("yes: on the list without an answer, one fewer missing, the player told", async () => {
  await openGame();
  await db.doc("users/rami").set({name: "Rami Cohen"});
  await ask("rami");
  const before = await booking();
  assert.strictEqual((await og.answerRequest(db, auth("dana"), {bookingId: "g1", uid: "rami", approve: true}, NOW, deps)).status, "approved");
  await settle("g1", before);
  const b = await booking();
  assert.ok(b.playerIds.includes("rami"));
  assert.strictEqual(b.roster.rami, "Rami Cohen");
  assert.strictEqual(b.attending.rami, undefined); // they answer "coming" themselves
  assert.strictEqual(b.openJoined.rami, true);
  assert.strictEqual(b.openGame.missing, 2);
  assert.strictEqual(b.openGame.on, true);
  assert.strictEqual((await req("rami")).status, "approved");
  assert.strictEqual((await mine("rami")).status, "approved");
  assert.deepStrictEqual(pushedTo("rami"), ["אושרת למשחק"]);
  assert.strictEqual((await card()).players, 4);
  assert.strictEqual((await card()).missing, 2);
});

test("the last one missing: the game closes, the others still waiting expire", async () => {
  await openGame({}, 1);
  await ask("rami");
  await ask("noa");
  const before = await booking();
  await og.answerRequest(db, auth("dana"), {bookingId: "g1", uid: "rami", approve: true}, NOW, deps);
  await settle("g1", before);
  const b = await booking();
  assert.deepStrictEqual({on: b.openGame.on, closedBy: b.openGame.closedBy, missing: b.openGame.missing}, {on: false, closedBy: "full", missing: 0});
  assert.strictEqual((await card()).status, "closed");
  assert.strictEqual((await req("noa")).status, "expired");
  assert.strictEqual(await reason(og.answerRequest(db, auth("dana"), {bookingId: "g1", uid: "noa", approve: true}, NOW, deps)), "answered");
});

test("no: told politely, can't ask again, and a link doesn't get them in either", async () => {
  await openGame();
  await ask("rami");
  await og.answerRequest(db, auth("dana"), {bookingId: "g1", uid: "rami", approve: false}, NOW, deps);
  assert.strictEqual((await req("rami")).status, "declined");
  assert.deepStrictEqual(pushedTo("rami"), ["הפעם זה לא הסתדר"]);
  assert.strictEqual(await reason(ask("rami")), "declined");
  assert.strictEqual(await reason(joins.joinGame(db, auth("rami"), {bookingId: "g1", token: TOKEN}, NOW, {FieldValue})), "refused");
});

test("only the organizer answers, once; not when the list is full", async () => {
  await openGame();
  await ask("rami");
  assert.strictEqual(await reason(og.answerRequest(db, auth("avi"), {bookingId: "g1", uid: "rami", approve: true}, NOW, deps)), "not_organizer");
  assert.strictEqual(await reason(og.answerRequest(db, auth("dana"), {bookingId: "g1", uid: "nobody", approve: true}, NOW, deps)), "answered");
  // Filled up by friends' links meanwhile: "full" (the app then offers the waiting list).
  await db.doc("bookings/g1").update({maxPlayers: 3});
  assert.strictEqual(await reason(og.answerRequest(db, auth("dana"), {bookingId: "g1", uid: "rami", approve: true}, NOW, deps)), "full");
});

// ---------- taking out, didn't come ----------

test("the organizer takes a player out: off the list, told, no way back", async () => {
  await openGame();
  await db.doc("bookings/g1").update({teams: {avi: "A", moshe: "B"}});
  assert.strictEqual(await reason(og.removePlayer(db, auth("avi"), {bookingId: "g1", uid: "moshe"}, NOW, deps)), "not_organizer");
  assert.strictEqual(await reason(og.removePlayer(db, auth("dana"), {bookingId: "g1", uid: "dana"}, NOW, deps)), "not_organizer");
  await og.removePlayer(db, auth("dana"), {bookingId: "g1", uid: "moshe"}, NOW, deps);
  const b = await booking();
  assert.deepStrictEqual(b.playerIds, ["dana", "avi"]);
  assert.deepStrictEqual(b.players, ["Dana", "Avi"]);
  assert.strictEqual(b.roster.moshe, undefined);
  assert.strictEqual(b.attending.moshe, undefined);
  assert.deepStrictEqual(b.teams, {avi: "A"});
  assert.deepStrictEqual(b.removedIds, ["moshe"]);
  assert.deepStrictEqual(pushedTo("moshe"), ["עודכנה רשימת המשחק"]);
  assert.strictEqual(await reason(joins.joinGame(db, auth("moshe"), {bookingId: "g1", token: TOKEN}, NOW, {FieldValue})), "refused");
  assert.strictEqual(await reason(og.requestToJoin(db, auth("moshe"), {bookingId: "g1", message: MSG}, NOW, deps)), "refused");
  assert.strictEqual(await reason(og.removePlayer(db, auth("dana"), {bookingId: "g1", uid: "moshe"}, NOW, deps)), "not_in");
});

test("two players with the same name: taking one out leaves the other's name", async () => {
  await write("g1", game({playerIds: ["dana", "a1", "a2"], players: ["Dana", "Avi", "Avi"], roster: {dana: "Dana", a1: "Avi", a2: "Avi"}}));
  await og.removePlayer(db, auth("dana"), {bookingId: "g1", uid: "a1"}, NOW, deps);
  assert.deepStrictEqual((await booking()).players, ["Dana", "Avi"]);
});

test("didn't come: after the game only, lowers attendance; from open games, two in 30 days ban for 14", async () => {
  const after = israelTime(2026, 12, 26, 21, 0);
  await write("g1", game({openJoined: {rami: true}, playerIds: ["dana", "avi", "rami"]}));
  const mark = (uid, missed = true, now = after, id = "g1") => og.markNoShow(db, auth("dana"), {bookingId: id, uid, missed}, now, deps);
  assert.strictEqual(await reason(mark("rami", true, NOW)), "not_started");
  assert.strictEqual(await reason(og.markNoShow(db, auth("avi"), {bookingId: "g1", uid: "rami", missed: true}, after, deps)), "not_organizer");
  assert.strictEqual(await reason(mark("noa")), "not_in");
  await mark("avi"); // came through a friend: attendance only
  await mark("rami");
  const b = await booking();
  assert.deepStrictEqual(b.missed, {avi: true, rami: true});
  assert.strictEqual(((await db.doc("users/avi").get()).data() || {}).openNoShows, undefined);
  let rami = (await db.doc("users/rami").get()).data();
  assert.strictEqual(rami.openNoShows.length, 1);
  assert.strictEqual(rami.openBanUntil, null);
  assert.ok(!("noShows" in rami), "never the court's no-show count");
  assert.deepStrictEqual(pushedTo("rami"), ["המארגן סימן שלא הגעת למשחק"]);
  // A second open game 10 days later: banned for 14 days from that mark.
  await db.doc("bookings/g2").set(game({date: "5/1", openJoined: {rami: true}, playerIds: ["dana", "rami"]}));
  const later = israelTime(2027, 1, 5, 21, 0);
  await mark("rami", true, later, "g2");
  rami = (await db.doc("users/rami").get()).data();
  assert.strictEqual(rami.openBanUntil.toMillis(), later.getTime() + 14 * DAY);
  assert.strictEqual(rami.openBanReason, "no_shows");
  // Taken back (a mistake): the ban goes too.
  await mark("rami", false, later, "g2");
  rami = (await db.doc("users/rami").get()).data();
  assert.strictEqual(rami.openNoShows.length, 1);
  assert.strictEqual(rami.openBanUntil, null);
  assert.strictEqual((await db.doc("bookings/g2").get()).data().missed.rami, undefined);
  // A week after the game is the last chance.
  assert.strictEqual(await reason(mark("avi", false, israelTime(2027, 1, 3, 19, 0))), "mark_late");
});

// ---------- reports ----------

test("a report reaches the owner", async () => {
  await og.onReport({targetName: "Rami Cohen", targetUid: "rami", reason: "abuse", text: "Rude"}, push, async (email) => (email === OWNER ? ["owner"] : []));
  assert.deepStrictEqual(pushedTo("owner"), ["דיווח חדש על Rami"]);
});

test("the owner handles a report; a suspension: 30 days without requests, waiting ones cancelled", async () => {
  await openGame();
  await ask("rami");
  await db.doc("reports/r1").set({reporterId: "dana", targetUid: "rami", reason: "abuse", text: "x", status: "open", where: "request"});
  await db.doc("reports/r2").set({reporterId: "dana", targetUid: "tal", reason: "spam", text: "", status: "open", where: "player"});
  const owner = auth("owner", {email: OWNER});
  assert.strictEqual(await reason(og.handleReport(db, auth("dana"), {reportId: "r1", suspend: true}, NOW, deps)), "not_owner");
  assert.strictEqual(await reason(og.handleReport(db, auth("x", {email: "mansourshady69@gmail.co"}), {reportId: "r1"}, NOW, deps)), "not_owner");
  await og.handleReport(db, owner, {reportId: "r2"}, NOW, deps);
  assert.strictEqual((await db.doc("reports/r2").get()).data().status, "handled");
  assert.strictEqual(((await db.doc("users/tal").get()).data() || {}).openSuspendedUntil, undefined);
  await og.handleReport(db, owner, {reportId: "r1", suspend: true}, NOW, deps);
  const rami = (await db.doc("users/rami").get()).data();
  assert.strictEqual(rami.openSuspendedUntil.toMillis(), NOW.getTime() + 30 * DAY);
  assert.strictEqual(rami.openBanUntil.toMillis(), NOW.getTime() + 30 * DAY);
  assert.strictEqual(rami.openBanReason, "report");
  assert.strictEqual((await req("rami")).status, "cancelled");
  assert.strictEqual((await db.doc("reports/r1").get()).data().action, "suspend");
  assert.ok(pushedTo("rami").includes("בקשות למשחקים פתוחים מושהות"));
  await write("g2", game({time: "21:00 - 22:00"}));
  await og.setOpenGame(db, auth("dana"), {bookingId: "g2", on: true, missing: 2}, NOW);
  assert.strictEqual(await reason(og.requestToJoin(db, auth("rami"), {bookingId: "g2", message: MSG}, NOW, deps)), "banned");
});

// ---------- every 15 minutes ----------

test("two hours before: the game closes, waiting requests expire", async () => {
  await openGame();
  await ask("rami");
  const at = israelTime(2026, 12, 26, 16, 0);
  const before = await booking();
  const r = await og.openGamesTick(db, at, {push, bookingsOn: async () => [], tomorrow: "27/12"});
  assert.strictEqual(r.closed, 1);
  await settle("g1", before, at);
  assert.strictEqual((await booking()).openGame.closedBy, "time");
  assert.strictEqual((await card()).status, "closed");
  assert.strictEqual((await req("rami")).status, "expired");
  // Next run: nothing more.
  assert.strictEqual((await og.openGamesTick(db, at, {push, bookingsOn: async () => [], tomorrow: "27/12"})).closed, 0);
});

test("the day-before nudge: once, from noon, not when open", async () => {
  await db.doc("bookings/t1").set(game({date: "25/12"}));
  await db.doc("bookings/t2").set(game({date: "25/12", openGame: {on: true, missing: 2}}));
  const all = async () => (await db.collection("bookings").where("date", "==", "25/12").get()).docs.map((d) => ({id: d.id, ...d.data()}));
  const run = (now) => og.openGamesTick(db, now, {push, bookingsOn: all, tomorrow: "25/12"});
  assert.strictEqual((await run(israelTime(2026, 12, 24, 11, 45))).nudged, 0);
  assert.strictEqual((await run(NOW)).nudged, 1);
  // Fives by default (14 at most): 10 for two teams, 3 on the list.
  assert.deepStrictEqual(pushedTo("dana"), ["חסרים 7 שחקנים למחר · לפתוח את המשחק לשחקנים נוספים?"]);
  assert.strictEqual(pushes[0].msg.link, "https://stadium-d5b5f.web.app/?join=t1&focus=open");
  assert.strictEqual((await run(israelTime(2026, 12, 24, 12, 15))).nudged, 0);
  assert.strictEqual((await booking("t1")).openNudgeSent, true);
});

test("a cancelled booking: the card and the requests go; the player's list says it closed", async () => {
  await openGame();
  await ask("rami", {sharePhone: true});
  await db.doc("users/rami").set({name: "Rami", phone: "0529999999"}, {merge: true});
  await write("g1", null);
  assert.strictEqual(await card(), undefined);
  assert.strictEqual(await req("rami"), undefined, "the message and the phone go with the game");
  assert.strictEqual((await mine("rami")).status, "expired");
  assert.deepStrictEqual(pushedTo("rami").length > 0, true);
});

test("two weeks after the game: the card, its requests and the players' copies go", async () => {
  await openGame();
  await ask("rami");
  await ask("avi2");
  const after = israelTime(2026, 12, 26, 16, 0);
  const before = await booking();
  await og.openGamesTick(db, after, {push, bookingsOn: async () => [], tomorrow: "27/12"});
  await settle("g1", before, after);
  // Thirteen days after: still there.
  const tick = (now) => og.openGamesTick(db, now, {push, bookingsOn: async () => [], tomorrow: "x"});
  assert.strictEqual((await tick(israelTime(2027, 1, 8, 12, 0))).dropped, 0);
  assert.strictEqual((await card()).status, "closed");
  assert.strictEqual((await tick(israelTime(2027, 1, 9, 19, 0))).dropped, 1);
  assert.strictEqual(await card(), undefined);
  assert.strictEqual(await req("rami"), undefined);
  assert.strictEqual(await mine("rami"), undefined);
  assert.strictEqual(await mine("avi2"), undefined);
  assert.ok(await booking(), "the booking itself stays");
});

test("an account being deleted: its requests, list, blocks and tries go; its name comes off reports", async () => {
  await openGame();
  await ask("rami", {sharePhone: true});
  await db.doc("users/rami").set({name: "Rami"}, {merge: true});
  await db.doc("users/rami/blocks/dana").set({name: "Dana", at: new Date()});
  await db.doc("rate_limits/rami").set({tries: 2});
  const at = new Date();
  await db.collection("reports").add({reporterId: "rami", reporterName: "Rami", targetUid: "avi", targetName: "Avi",
    reason: "abuse", text: "", where: "player", status: "open", createdAt: at});
  await db.collection("reports").add({reporterId: "avi", reporterName: "Avi", targetUid: "rami", targetName: "Rami",
    reason: "spam", text: "", where: "request", status: "open", createdAt: at});
  await db.doc("users/avi/blocks/rami").set({name: "Rami", at});
  assert.strictEqual(await reason(og.forgetOpenGames(db, null)), "guest");
  const r = await og.forgetOpenGames(db, auth("rami"));
  assert.strictEqual(r.requests, 1);
  assert.strictEqual(await req("rami"), undefined);
  assert.strictEqual(await mine("rami"), undefined);
  assert.strictEqual((await db.collection("users/rami/blocks").get()).size, 0);
  assert.strictEqual((await db.doc("rate_limits/rami").get()).exists, false);
  const reports = (await db.collection("reports").get()).docs.map((d) => d.data());
  assert.deepStrictEqual(reports.map((x) => x.reporterId === "rami" ? x.reporterName : x.targetName), ["", ""]);
  assert.strictEqual(reports.length, 2, "the reports stay with the owner");
  assert.ok((await db.doc("users/avi/blocks/rami").get()).exists, "other people's lists are theirs");
  assert.strictEqual((await card()).status, "open", "the organizer's game is untouched");
});

(async () => {
  let failed = 0;
  for (const [name, fn] of tests) {
    await clear();
    try {
      await fn();
      console.log("  ✔", name);
    } catch (e) {
      failed++;
      console.log("  ✘", name, "\n", e);
    }
  }
  console.log(failed ? `${failed} failed` : `${tests.length} passed`);
  process.exit(failed ? 1 : 0);
})();
