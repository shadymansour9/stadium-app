// The waiting list of a full game on the server, against the Firestore
// emulator: getting on it (a link, a code, "not coming" and back, the
// organizer's yes to a request), moving up when a spot frees up (leaving
// from an older app, "not coming", taken out; two at once never past the
// limit; into the team with the gap), the pushes (now, or in the morning
// unless the game is within three hours), leaving it, and an open game that
// filled up keeping its requests. Run from the project root:
//   firebase emulators:exec --only firestore --project demo-stadium "node functions/waitlist.test.js"
const assert = require("assert");
const admin = require("firebase-admin");
const w = require("./waitlist");
const joins = require("./joins");
const og = require("./open_games");
const notify = require("./notify");
const {israelTime} = notify;

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error("run inside firebase emulators:exec");
admin.initializeApp({projectId: "demo-stadium"});
const db = admin.firestore();
const {FieldValue} = admin.firestore;

/** Noon on Thursday 24/12/2026; the game is on Saturday 26/12 at 18:00. */
const NOW = israelTime(2026, 12, 24, 12, 0);
const NIGHT = israelTime(2026, 12, 24, 23, 30);
const TOKEN = "Abcdefghijklmnopqrstuv";
const auth = (uid, provider = "password") => ({uid, token: {firebase: {sign_in_provider: provider}, email: `${uid}@test.com`, email_verified: true}});

let pushes = [];
const push = async (uids, msg) => {
  pushes.push({uids: [...uids], msg});
};
const deps = {push, FieldValue, ip: "", photoOf: async () => ""};
const pushedTo = (uid) => pushes.filter((p) => p.uids.includes(uid)).map((p) => p.msg);

const SIX = ["dana", "avi", "moshe", "rami", "tal", "ziv"];
/** dana's full game: six of six, all coming. */
const game = (more = {}) => ({
  userId: "dana", userName: "Dana Levi", stadiumId: "s1", stadiumName: "Court 1", day: "שבת", date: "26/12", time: "18:00 - 20:00",
  maxPlayers: 6, bookingCode: "4821", joinToken: TOKEN, createdAt: "2026-12-20T10:00:00.000Z",
  playerIds: [...SIX], players: ["Dana", "Avi", "Moshe", "Rami", "Tal", "Ziv"],
  roster: {dana: "Dana", avi: "Avi", moshe: "Moshe", rami: "Rami", tal: "Tal", ziv: "Ziv"},
  attending: Object.fromEntries(SIX.map((u) => [u, "yes"])), ...more,
});

async function clear() {
  pushes = [];
  for (const c of ["bookings", "rate_limits", "users", "open_games", "notifications", "stadiums", "venues"]) {
    const docs = await db.collection(c).listDocuments();
    await Promise.all(docs.map((d) => db.recursiveDelete(d)));
  }
  await db.doc("stadiums/s1").set({name: "Court 1", venueId: "v1", type: "football"});
  await db.doc("venues/v1").set({name: "Sport Center", region: "חיפה"});
  for (const u of ["noa", "lea", "gal", "omer", "yael", "shai", "kim"]) await db.doc(`users/${u}`).set({name: u[0].toUpperCase() + u.slice(1)});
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

const data = async (id = "g1") => (await db.doc(`bookings/${id}`).get()).data();
const onList = (b) => b.playerIds.filter((u) => (b.attending || {})[u] !== "no");

/** A booking write and what the waiting-list trigger does after it (its own writes come back once more). */
async function write(update, now = NOW, id = "g1") {
  const ref = db.doc(`bookings/${id}`);
  const before = (await ref.get()).data() || null;
  await ref.update(update);
  await settle(before, now, id);
}
async function settle(before, now = NOW, id = "g1") {
  for (let i = 0; i < 4; i++) {
    const after = (await db.doc(`bookings/${id}`).get()).data() || null;
    const moved = await w.onBookingWaitlist(db, id, before, after, now, {push, FieldValue});
    const again = (await db.doc(`bookings/${id}`).get()).data() || null;
    if (!moved.length && JSON.stringify(again) === JSON.stringify(after)) return;
    before = after;
  }
}
/** An older app's "leave": the four fields it writes. */
const leave = (uid, name) => ({players: FieldValue.arrayRemove(name), playerIds: FieldValue.arrayRemove(uid),
  [`roster.${uid}`]: FieldValue.delete(), [`attending.${uid}`]: FieldValue.delete()});
const link = (more = {}) => ({bookingId: "g1", token: TOKEN, ...more});

const tests = [];
const test = (name, fn) => tests.push([name, fn]);

// ---------- getting on it ----------

test("a full game: an older app hears \"full\"; the new one asks and goes on the waiting list, at most 5", async () => {
  await db.doc("bookings/g1").set(game());
  assert.strictEqual(await reason(joins.joinGame(db, auth("noa"), link({answer: "yes"}), NOW, deps)), "full");
  const r = await joins.joinGame(db, auth("noa"), link({waitlist: true, answer: "yes"}), NOW, deps);
  assert.deepStrictEqual(r, {status: "waiting", bookingId: "g1", place: 1});
  let b = await data();
  assert.deepStrictEqual(b.waitIds, ["noa"]);
  assert.strictEqual(b.waitNames.noa, "Noa");
  assert.strictEqual(b.full, true);
  assert.deepStrictEqual(b.playerIds, SIX, "not in the game: the draw and older apps don't see them");
  assert.strictEqual((b.attending || {}).noa, undefined);
  // Again: the same place.
  assert.deepStrictEqual(await joins.joinGame(db, auth("noa"), link({waitlist: true}), NOW, deps), {status: "waiting", bookingId: "g1", place: 1});
  // By code too, in sign-up order.
  assert.strictEqual((await joins.joinGame(db, auth("lea"), {code: "4821", waitlist: true}, NOW, deps)).place, 2);
  for (const u of ["gal", "omer", "yael"]) await joins.joinGame(db, auth(u), link({waitlist: true}), NOW, deps);
  assert.strictEqual(await reason(joins.joinGame(db, auth("shai"), link({waitlist: true}), NOW, deps)), "wait_full");
  b = await data();
  assert.deepStrictEqual(b.waitIds, ["noa", "lea", "gal", "omer", "yael"]);
  // Taken out by the organizer: not on the waiting list either.
  await db.doc("bookings/g1").update({removedIds: ["kim"]});
  assert.strictEqual(await reason(joins.joinGame(db, auth("kim"), link({waitlist: true}), NOW, deps)), "refused");
  // The code preview says where you stand; the public copy counts who holds a spot and who waits.
  const preview = await joins.previewByCode(db, auth("lea"), {code: "4821"}, NOW, deps);
  assert.strictEqual(preview.waitPlace, 2);
  assert.strictEqual(preview.inGame, false);
  assert.strictEqual(preview.listed, 6);
  assert.deepStrictEqual(preview.waitIds, ["noa", "lea", "gal", "omer", "yael"]);
});

test("with room the flag just joins; a spot held for whoever waits isn't free", async () => {
  await db.doc("bookings/g1").set(game({maxPlayers: 8}));
  assert.deepStrictEqual(await joins.joinGame(db, auth("noa"), link({waitlist: true, answer: "yes"}), NOW, deps),
    {status: "joined", bookingId: "g1"});
  let b = await data();
  assert.ok(b.playerIds.includes("noa"));
  assert.strictEqual(b.full, false);
  // One spot left, and someone waits for it: a new player waits too.
  await db.doc("bookings/g1").update({waitIds: ["lea"], waitNames: {lea: "Lea"}});
  assert.strictEqual(await reason(joins.joinGame(db, auth("gal"), link({answer: "yes"}), NOW, deps)), "full");
  assert.strictEqual((await joins.joinGame(db, auth("gal"), link({waitlist: true}), NOW, deps)).place, 2);
  b = await data();
  assert.strictEqual(b.full, true);
});

test("\"not coming\" in a full game: back only through the waiting list", async () => {
  await db.doc("bookings/g1").set(game({attending: {...game().attending, ziv: "no"}, waitIds: ["noa"], waitNames: {noa: "Noa"}}));
  // Not in the game: refused.
  assert.strictEqual(await reason(w.joinWaitlist(db, auth("kim"), {bookingId: "g1"}, NOW, deps)), "not_in");
  assert.strictEqual(await reason(w.joinWaitlist(db, auth("ziv", "anonymous"), {bookingId: "g1"}, NOW, deps)), "guest");
  assert.deepStrictEqual(await w.joinWaitlist(db, auth("ziv"), {bookingId: "g1"}, NOW, deps), {status: "waiting", place: 2});
  const b = await data();
  assert.deepStrictEqual(b.waitIds, ["noa", "ziv"]);
  assert.strictEqual(b.waitNames.ziv, "Ziv");
  assert.deepStrictEqual(await w.joinWaitlist(db, auth("ziv"), {bookingId: "g1"}, NOW, deps), {status: "waiting", place: 2});
  // Someone coming: they're in.
  assert.deepStrictEqual(await w.joinWaitlist(db, auth("avi"), {bookingId: "g1"}, NOW, deps), {status: "in"});
  // A spot free and nobody waits: answer instead.
  await db.doc("bookings/g2").set(game({maxPlayers: 7, attending: {...game().attending, ziv: "no"}}));
  assert.deepStrictEqual(await w.joinWaitlist(db, auth("ziv"), {bookingId: "g2"}, NOW, deps), {status: "room"});
});

// ---------- moving up ----------

test("someone leaves (an older app): the first in line moves up, no answer yet, and hears it; the organizer once", async () => {
  await db.doc("bookings/g1").set(game({waitIds: ["noa", "lea"], waitNames: {noa: "Noa Cohen", lea: "Lea"}, full: true}));
  await write(leave("ziv", "Ziv"));
  const b = await data();
  assert.deepStrictEqual(b.playerIds, ["dana", "avi", "moshe", "rami", "tal", "noa"]);
  assert.ok(b.players.includes("Noa Cohen"));
  assert.strictEqual(b.roster.noa, "Noa Cohen");
  assert.strictEqual(b.attending.noa, undefined, "they have to say coming");
  assert.deepStrictEqual(b.waitIds, ["lea"]);
  assert.strictEqual(b.waitNames.noa, undefined);
  assert.strictEqual(b.movedUp.noa.pushed, true);
  assert.strictEqual(b.movedUp.noa.team, null);
  assert.strictEqual(b.full, true);
  assert.deepStrictEqual(pushedTo("noa").map((m) => m.title), ["🎉 התפנה מקום! נכנסת למשחק"]);
  assert.ok(pushedTo("noa")[0].body.includes('ענה "מגיע"'));
  assert.strictEqual(pushedTo("noa")[0].link, notify.linkOf("g1"));
  assert.deepStrictEqual(pushedTo("dana").map((m) => m.title), ["Noa עלה מרשימת ההמתנה"]);
  assert.deepStrictEqual(pushedTo("lea"), []);
  const notes = (await db.collection("notifications").where("userId", "==", "noa").get()).docs.map((d) => d.data().title);
  assert.deepStrictEqual(notes, ["התפנה מקום! נכנסת למשחק"]);
  // They get the usual evening reminder to answer.
  const evening = notify.eveningPushes(b, "g1", {dayName: "שבת", key: "26/12"});
  assert.deepStrictEqual(evening.filter((p) => p.uid === "noa").map((p) => p.msg.title), ["⏰ מחר 18:00 · עוד לא אישרת הגעה"]);
});

test("\"not coming\" frees the spot: the next moves up; changing back is the waiting list", async () => {
  await db.doc("bookings/g1").set(game({waitIds: ["noa"], waitNames: {noa: "Noa"}, full: true}));
  await write({"attending.tal": "no"});
  const b = await data();
  assert.ok(b.playerIds.includes("noa"));
  assert.ok(b.playerIds.includes("tal"), "tal stays in the room");
  assert.deepStrictEqual(onList(b).length, 6);
  assert.strictEqual(b.full, true);
  // tal waits to come back, and moves up when moshe can't make it.
  await w.joinWaitlist(db, auth("tal"), {bookingId: "g1"}, NOW, deps);
  await write({"attending.moshe": "no"});
  const after = await data();
  assert.strictEqual(after.attending.tal, undefined, "back with no answer");
  assert.deepStrictEqual(after.waitIds, []);
  assert.strictEqual(onList(after).length, 6);
  assert.strictEqual(after.full, true);
});

test("two leave at once, five wait: exactly two move up, in order, never past the limit", async () => {
  const waiting = ["noa", "lea", "gal", "omer", "yael"];
  await db.doc("bookings/g1").set(game({waitIds: waiting, waitNames: Object.fromEntries(waiting.map((u) => [u, u])), full: true}));
  const before = await data();
  await Promise.all([
    db.doc("bookings/g1").update(leave("ziv", "Ziv")),
    db.doc("bookings/g1").update({"attending.tal": "no"}),
  ]);
  const after = await data();
  // Every trigger for those writes at the same time, twice over.
  await Promise.all(Array.from({length: 6}, () => w.onBookingWaitlist(db, "g1", before, after, NOW, {push, FieldValue})));
  await settle(after);
  const b = await data();
  assert.strictEqual(onList(b).length, 6);
  assert.deepStrictEqual(b.playerIds.slice(-2), ["noa", "lea"]);
  assert.deepStrictEqual(b.waitIds, ["gal", "omer", "yael"]);
  assert.strictEqual(pushes.filter((p) => p.msg.title.startsWith("🎉")).length, 2, "one push each");
});

test("teams drawn: they move into the team with the gap and hear which", async () => {
  // Threes in a game of 6? Teams are at least five: fives, max 10, A five and B five.
  const ten = ["dana", "avi", "moshe", "rami", "tal", "b1", "b2", "b3", "b4", "b5"];
  await db.doc("bookings/g1").set(game({maxPlayers: 10, teamSize: 5, playerIds: ten, players: ten, roster: Object.fromEntries(ten.map((u) => [u, u])),
    attending: Object.fromEntries(ten.map((u) => [u, "yes"])), teams: Object.fromEntries(ten.map((u, i) => [u, i < 5 ? "A" : "B"])),
    waitIds: ["noa"], waitNames: {noa: "Noa"}, full: true}));
  await write({"attending.b3": "no"});
  const b = await data();
  assert.strictEqual(b.teams.noa, "B");
  assert.strictEqual(b.movedUp.noa.team, "B");
  assert.ok(pushedTo("noa")[0].body.includes("נכנסת לקבוצה ב׳"), pushedTo("noa")[0].body);
  // The room shows them in B before they answer.
  assert.ok(notify.lineupOf(b).b.includes("noa"));
});

test("at night the push waits for the morning, unless the game is within three hours", async () => {
  await db.doc("bookings/g1").set(game({waitIds: ["noa", "lea"], waitNames: {noa: "Noa", lea: "Lea"}, full: true}));
  await write(leave("ziv", "Ziv"), NIGHT);
  let b = await data();
  assert.ok(b.playerIds.includes("noa"), "moves up at once");
  assert.strictEqual(b.movedUp.noa.pushed, false);
  assert.strictEqual(b.waitPushDue, true);
  assert.deepStrictEqual(pushes, []);
  // Still night: nothing.
  assert.strictEqual(await w.tick(db, israelTime(2026, 12, 25, 3, 0), {push}), 0);
  assert.deepStrictEqual(pushes, []);
  // 08:00: the player and the organizer hear it, once.
  assert.strictEqual(await w.tick(db, israelTime(2026, 12, 25, 8, 0), {push}), 1);
  assert.deepStrictEqual(pushedTo("noa").map((m) => m.title), ["🎉 התפנה מקום! נכנסת למשחק"]);
  assert.deepStrictEqual(pushedTo("dana").map((m) => m.title), ["Noa עלה מרשימת ההמתנה"]);
  b = await data();
  assert.strictEqual(b.waitPushDue, false);
  assert.strictEqual(b.movedUp.noa.pushed, true);
  assert.strictEqual(await w.tick(db, israelTime(2026, 12, 25, 8, 15), {push}), 0);
  assert.strictEqual(pushes.length, 2);

  // A game at 01:00: a move up at 23:30 goes out right away.
  pushes = [];
  await db.doc("bookings/g2").set(game({date: "25/12", time: "01:00 - 02:00", waitIds: ["gal"], waitNames: {gal: "Gal"}, full: true}));
  await write(leave("ziv", "Ziv"), NIGHT, "g2");
  assert.deepStrictEqual(pushedTo("gal").map((m) => m.title), ["🎉 התפנה מקום! נכנסת למשחק"]);
  assert.strictEqual((await data("g2")).waitPushDue, undefined);
});

test("the organizer takes out one who moved up and didn't answer: the next moves up", async () => {
  await db.doc("bookings/g1").set(game({waitIds: ["noa", "lea"], waitNames: {noa: "Noa", lea: "Lea"}, full: true}));
  await write(leave("ziv", "Ziv"));
  assert.ok((await data()).playerIds.includes("noa"));
  const before = await data();
  await og.removePlayer(db, auth("dana"), {bookingId: "g1", uid: "noa"}, NOW, deps);
  await settle(before);
  const b = await data();
  assert.ok(!b.playerIds.includes("noa"));
  assert.strictEqual((b.movedUp || {}).noa, undefined);
  assert.ok(b.playerIds.includes("lea"));
  assert.deepStrictEqual(b.waitIds, []);
  assert.strictEqual(b.full, true);
});

test("off the waiting list: by the player, or the organizer (no way back); leaving the game ends the wait too", async () => {
  await db.doc("bookings/g1").set(game({waitIds: ["noa", "lea"], waitNames: {noa: "Noa", lea: "Lea"}, waitOpen: {lea: true}, full: true}));
  assert.deepStrictEqual(await w.leaveWaitlist(db, auth("noa"), {bookingId: "g1"}, NOW, deps), {status: "left"});
  let b = await data();
  assert.deepStrictEqual(b.waitIds, ["lea"]);
  assert.strictEqual(b.waitNames.noa, undefined);
  assert.deepStrictEqual(await w.leaveWaitlist(db, auth("noa"), {bookingId: "g1"}, NOW, deps), {status: "left"}, "again: nothing to do");
  assert.strictEqual(await reason(og.removePlayer(db, auth("avi"), {bookingId: "g1", uid: "lea"}, NOW, deps)), "not_organizer");
  await og.removePlayer(db, auth("dana"), {bookingId: "g1", uid: "lea"}, NOW, deps);
  b = await data();
  assert.deepStrictEqual(b.waitIds, []);
  assert.strictEqual(b.waitOpen.lea, undefined);
  assert.deepStrictEqual(b.removedIds, ["lea"]);
  assert.strictEqual(b.full, true);
  assert.deepStrictEqual(pushedTo("lea").map((m) => m.title), ["עודכנה רשימת המשחק"]);
  assert.strictEqual(await reason(joins.joinGame(db, auth("lea"), link({waitlist: true}), NOW, deps)), "refused");
  // A player who said "not coming" (kim took the spot), waits, then leaves the game in an older app: they stop waiting.
  await db.doc("bookings/g2").set(game({playerIds: [...SIX, "kim"], players: [...game().players, "Kim"], roster: {...game().roster, kim: "Kim"},
    attending: {...game().attending, ziv: "no", kim: "yes"}, waitIds: ["gal", "ziv"], waitNames: {gal: "Gal", ziv: "Ziv"}, full: true}));
  await write(leave("ziv", "Ziv"), NOW, "g2");
  const g2 = await data("g2");
  assert.deepStrictEqual(g2.waitIds, ["gal"]);
  assert.ok(!g2.playerIds.includes("ziv"));
  assert.ok(!g2.playerIds.includes("gal"), "ziv held no spot: nothing freed");
});

test("nothing moves once the game started; a game with room and nobody waiting is left alone", async () => {
  await db.doc("bookings/g1").set(game({waitIds: ["noa"], waitNames: {noa: "Noa"}, full: true}));
  await write(leave("ziv", "Ziv"), israelTime(2026, 12, 26, 18, 10));
  const b = await data();
  assert.ok(!b.playerIds.includes("noa"));
  assert.deepStrictEqual(b.waitIds, ["noa"]);
  await db.doc("bookings/g2").set(game({maxPlayers: 15}));
  const before = await data("g2");
  assert.deepStrictEqual(await w.onBookingWaitlist(db, "g2", null, before, NOW, {push, FieldValue}), []);
  assert.deepStrictEqual(await data("g2"), before, "no write");
});

// ---------- open games ----------

async function request(uid) {
  await db.doc(`open_games/g1/requests/${uid}`).set({uid, name: uid[0].toUpperCase() + uid.slice(1), status: "pending", message: "שוער, משחק כל שבוע"});
}

test("an open game that filled up keeps its requests: a yes puts them on the waiting list, and they move up", async () => {
  await db.doc("bookings/g1").set(game({openGame: {on: true, missing: 2, note: ""}}));
  await request("noa");
  await request("lea");
  const before = await data();
  await og.onBookingOpen(db, "g1", null, before, NOW, push);
  let b = await data();
  assert.strictEqual(b.openGame.on, false);
  assert.strictEqual(b.openGame.closedBy, "full");
  assert.strictEqual(b.openGame.keepRequests, true);
  await og.onBookingOpen(db, "g1", before, b, NOW, push);
  assert.strictEqual((await db.doc("open_games/g1").get()).data().status, "full", "out of Discover");
  assert.strictEqual((await db.doc("open_games/g1/requests/noa").get()).data().status, "pending", "kept");
  // Without the flag (an older app): full. With it: on the waiting list.
  assert.strictEqual(await reason(og.answerRequest(db, auth("dana"), {bookingId: "g1", uid: "noa", approve: true}, NOW, deps)), "full");
  assert.deepStrictEqual(await og.answerRequest(db, auth("dana"), {bookingId: "g1", uid: "noa", approve: true, waitlist: true}, NOW, deps),
    {status: "waiting", place: 1});
  b = await data();
  assert.deepStrictEqual(b.waitIds, ["noa"]);
  assert.strictEqual(b.waitOpen.noa, true);
  const req = (await db.doc("open_games/g1/requests/noa").get()).data();
  assert.strictEqual(req.status, "approved");
  assert.strictEqual(req.waiting, true);
  assert.deepStrictEqual(pushedTo("noa").map((m) => m.title), ["אושרת · בהמתנה, מקום 1"]);
  // A spot frees up: they move up, and count as having come through the open game.
  pushes = [];
  await write(leave("ziv", "Ziv"));
  b = await data();
  assert.ok(b.playerIds.includes("noa"));
  assert.strictEqual(b.openJoined.noa, true);
  assert.strictEqual(b.waitOpen.noa, undefined);
  assert.deepStrictEqual(pushedTo("noa").map((m) => m.title), ["🎉 התפנה מקום! נכנסת למשחק"]);
});

test("kept requests expire two hours before (the 15-minute job)", async () => {
  await db.doc("bookings/g1").set(game({openGame: {on: false, missing: 1, closedBy: "full", keepRequests: true}}));
  await db.doc("open_games/g1").set({status: "full", startAt: israelTime(2026, 12, 26, 18, 0), stadiumName: "Court 1"});
  await request("noa");
  await og.openGamesTick(db, israelTime(2026, 12, 26, 12, 0), {push, bookingsOn: async () => [], tomorrow: "27/12"});
  assert.strictEqual((await db.doc("open_games/g1/requests/noa").get()).data().status, "pending");
  await og.openGamesTick(db, israelTime(2026, 12, 26, 16, 0), {push, bookingsOn: async () => [], tomorrow: "27/12"});
  assert.strictEqual((await db.doc("open_games/g1/requests/noa").get()).data().status, "expired");
  assert.strictEqual((await db.doc("open_games/g1").get()).data().status, "closed");
  assert.deepStrictEqual(pushedTo("noa").map((m) => m.title), ["המשחק נסגר לבקשות"]);
});

test("found the missing players without filling the game: the requests left expire as before", async () => {
  await db.doc("bookings/g1").set(game({maxPlayers: 10, openGame: {on: true, missing: 1, note: ""}}));
  await request("noa");
  await request("lea");
  await og.answerRequest(db, auth("dana"), {bookingId: "g1", uid: "noa", approve: true}, NOW, deps);
  const b = await data();
  assert.strictEqual(b.openGame.closedBy, "full");
  assert.strictEqual(b.openGame.keepRequests, false);
  await og.onBookingOpen(db, "g1", {...b, openGame: {on: true, missing: 1}}, b, NOW, push);
  assert.strictEqual((await db.doc("open_games/g1/requests/lea").get()).data().status, "expired");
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
