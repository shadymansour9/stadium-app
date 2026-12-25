// Joins on the server, against the Firestore emulator: the link's secret,
// the 4-digit code and the limit on wrong tries (one account, one network,
// all at once), who is refused, the player limit with many joining at once,
// a new link, and the token and code every booking gets. Run from the
// project root:
//   firebase emulators:exec --only firestore --project demo-stadium "node functions/joins.test.js"
const assert = require("assert");
const admin = require("firebase-admin");
const joins = require("./joins");
const {israelTime} = require("./notify");

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error("run inside firebase emulators:exec");
admin.initializeApp({projectId: "demo-stadium"});
const db = admin.firestore();
const {FieldValue} = admin.firestore;

const NOW = israelTime(2026, 12, 24, 12, 0);
const MIN = 60e3;
const TOKEN = "Abcdefghijklmnopqrstuv";
const auth = (uid, provider = "password") => ({uid, token: {firebase: {sign_in_provider: provider}, email: `${uid}@test.com`, email_verified: true}});
const deps = (more = {}) => ({FieldValue, ip: "", ...more});

const game = (more = {}) => ({
  userId: "dana", userName: "Dana Levi", stadiumId: "s1", stadiumName: "Court 1", day: "שבת", date: "26/12", time: "18:00 - 20:00",
  maxPlayers: 14, bookingCode: "4821", joinToken: TOKEN, playerIds: ["dana"], players: ["Dana"], roster: {dana: "Dana"}, ...more,
});

async function clear() {
  for (const c of ["bookings", "rate_limits", "users", "open_games", "notifications"]) {
    const docs = await db.collection(c).listDocuments();
    await Promise.all(docs.map((d) => db.recursiveDelete(d)));
  }
}

/** The reason a call was refused with (or "ok"). */
async function reason(p) {
  try {
    await p;
    return "ok";
  } catch (e) {
    if (e instanceof joins.Refused) return e.reason;
    throw e;
  }
}

const tests = [];
const test = (name, fn) => tests.push([name, fn]);
const data = async (id = "g1") => (await db.doc(`bookings/${id}`).get()).data();

test("a link with the game's secret puts you in, with your answer; again: you're in already", async () => {
  await db.doc("bookings/g1").set(game());
  await db.doc("users/rami").set({name: "Rami Cohen", phone: "0521111111"});
  const r = await joins.joinGame(db, auth("rami"), {bookingId: "g1", token: TOKEN, answer: "yes"}, NOW, deps());
  assert.deepStrictEqual(r, {status: "joined", bookingId: "g1"});
  const b = await data();
  assert.deepStrictEqual(b.playerIds, ["dana", "rami"]);
  assert.deepStrictEqual(b.players, ["Dana", "Rami Cohen"]);
  assert.strictEqual(b.roster.rami, "Rami Cohen");
  assert.strictEqual(b.attending.rami, "yes");
  const notes = await db.collection("notifications").get();
  assert.deepStrictEqual(notes.docs.map((d) => d.data().userId).sort(), ["dana", "rami"]);
  assert.strictEqual((await joins.joinGame(db, auth("rami"), {bookingId: "g1", token: TOKEN}, NOW, deps())).status, "in");
  // An answer that isn't yes or maybe isn't saved.
  await joins.joinGame(db, auth("tal"), {bookingId: "g1", token: TOKEN, answer: "no"}, NOW, deps());
  assert.strictEqual((await data()).attending.tal, undefined);
  assert.strictEqual((await data()).roster.tal, "שחקן"); // no profile, no name on the account
});

test("the booking id alone, an old link or a wrong secret: no way in", async () => {
  await db.doc("bookings/g1").set(game());
  assert.strictEqual(await reason(joins.joinGame(db, auth("rami"), {bookingId: "g1"}, NOW, deps())), "bad_link");
  assert.strictEqual(await reason(joins.joinGame(db, auth("rami"), {bookingId: "g1", token: "x".repeat(22)}, NOW, deps())), "bad_link");
  assert.strictEqual(await reason(joins.joinGame(db, auth("rami"), {bookingId: "nope", token: TOKEN}, NOW, deps())), "gone");
  assert.strictEqual(await reason(joins.joinGame(db, auth("rami"), {bookingId: "a/b", token: TOKEN}, NOW, deps())), "bad_link");
  // A booking that has no token yet can't be joined by any link.
  const old = game();
  delete old.joinToken;
  await db.doc("bookings/g2").set(old);
  assert.strictEqual(await reason(joins.joinGame(db, auth("rami"), {bookingId: "g2", token: ""}, NOW, deps())), "bad_link");
  assert.deepStrictEqual((await data()).playerIds, ["dana"]);
  // The old links counted nothing; the wrong secret and the game that isn't there, a try each.
  assert.strictEqual(((await db.doc("rate_limits/rami").get()).data().fails || []).length, 2);
});

test("the code: right one joins, wrong ones are counted, 5 in 15 minutes then wait", async () => {
  await db.doc("bookings/g1").set(game());
  assert.strictEqual((await joins.joinGame(db, auth("rami"), {code: "4821"}, NOW, deps())).status, "joined");
  for (let i = 0; i < 5; i++) {
    assert.strictEqual(await reason(joins.joinGame(db, auth("tal"), {code: String(1000 + i)}, new Date(NOW.getTime() + i * MIN), deps())), "bad_code");
  }
  // Now even the right code waits (10 minutes after the first wrong one... 15 from it).
  let refused = null;
  try {
    await joins.joinGame(db, auth("tal"), {code: "4821"}, new Date(NOW.getTime() + 5 * MIN), deps());
  } catch (e) {
    refused = e;
  }
  assert.strictEqual(refused.reason, "tries");
  assert.strictEqual(refused.extra.wait, 10);
  assert.ok(!(await data()).playerIds.includes("tal"));
  // After the wait: in.
  assert.strictEqual((await joins.joinGame(db, auth("tal"), {code: "4821"}, new Date(NOW.getTime() + 16 * MIN), deps())).status, "joined");
  // Not 4 digits: refused without a try.
  assert.strictEqual(await reason(joins.joinGame(db, auth("noa"), {code: "12a4"}, NOW, deps())), "bad_code");
  assert.strictEqual((await db.doc("rate_limits/noa").get()).exists, false);
});

test("20 wrong codes sent at once by one account: 5 counted, the rest wait", async () => {
  await db.doc("bookings/g1").set(game());
  const results = await Promise.all(Array.from({length: 20}, (_, i) =>
    reason(joins.joinGame(db, auth("tal"), {code: String(2000 + i)}, NOW, deps()))));
  assert.strictEqual(results.filter((r) => r === "bad_code").length, 5);
  assert.strictEqual(results.filter((r) => r === "tries").length, 15);
  assert.strictEqual((await db.doc("rate_limits/tal").get()).data().fails.length, 5);
});

test("one network, many accounts: 60 wrong codes a day, then everyone there waits", async () => {
  await db.doc("bookings/g1").set(game());
  const ip = "203.0.113.7";
  for (let i = 0; i < 60; i++) {
    assert.strictEqual(await reason(joins.joinGame(db, auth(`u${i}`), {code: String(3000 + i)}, NOW, deps({ip}))), "bad_code");
  }
  assert.strictEqual(await reason(joins.joinGame(db, auth("fresh"), {code: "4821"}, NOW, deps({ip}))), "tries");
  // Another network is fine; the address itself isn't kept.
  assert.strictEqual((await joins.joinGame(db, auth("fresh"), {code: "4821"}, NOW, deps({ip: "198.51.100.1"}))).status, "joined");
  const ids = (await db.collection("rate_limits").listDocuments()).map((d) => d.id);
  assert.ok(!ids.some((id) => id.includes("203.0.113.7")));
});

test("refused: guests, taken out, blocked by the organizer, declined, a game that's over or full", async () => {
  await db.doc("bookings/g1").set(game({removedIds: ["moshe"]}));
  await db.doc("users/dana/blocks/avi").set({name: "Avi", at: NOW});
  await db.doc("open_games/g1/requests/noa").set({status: "declined"});
  const join = (uid, more = {}) => reason(joins.joinGame(db, auth(uid, more.provider), {bookingId: "g1", token: TOKEN}, more.now || NOW, deps()));
  assert.strictEqual(await reason(joins.joinGame(db, null, {bookingId: "g1", token: TOKEN}, NOW, deps())), "guest");
  assert.strictEqual(await join("guest1", {provider: "anonymous"}), "guest");
  assert.strictEqual(await join("moshe"), "refused");
  assert.strictEqual(await join("avi"), "refused");
  assert.strictEqual(await join("noa"), "refused");
  assert.strictEqual(await join("rami", {now: israelTime(2026, 12, 26, 20, 0)}), "past");
  await db.doc("bookings/g3").set(game({maxPlayers: 1}));
  assert.strictEqual(await reason(joins.joinGame(db, auth("rami"), {bookingId: "g3", token: TOKEN}, NOW, deps())), "full");
});

test("10 joining at once for the last 3 places: exactly 3 in", async () => {
  await db.doc("bookings/g1").set(game({maxPlayers: 4}));
  const results = await Promise.all(Array.from({length: 10}, (_, i) =>
    reason(joins.joinGame(db, auth(`p${i}`), {bookingId: "g1", token: TOKEN}, NOW, deps()))));
  assert.strictEqual(results.filter((r) => r === "ok").length, 3);
  assert.strictEqual(results.filter((r) => r === "full").length, 7);
  assert.strictEqual((await data()).playerIds.length, 4);
});

test("a pending request ends when you come in with a friend's link", async () => {
  await db.doc("bookings/g1").set(game());
  await db.doc("open_games/g1/requests/rami").set({status: "pending"});
  await db.doc("users/rami/join_requests/g1").set({status: "pending"});
  await joins.joinGame(db, auth("rami"), {bookingId: "g1", token: TOKEN}, NOW, deps());
  assert.strictEqual((await db.doc("open_games/g1/requests/rami").get()).data().status, "cancelled");
  assert.strictEqual((await db.doc("users/rami/join_requests/g1").get()).data().status, "cancelled");
});

test("a code two games still have (from before): ask for the link", async () => {
  await db.doc("bookings/g1").set(game());
  await db.doc("bookings/g2").set(game({date: "27/12"}));
  // A game that's over doesn't count.
  await db.doc("bookings/g0").set(game({date: "20/12", bookingCode: "5555"}));
  await db.doc("bookings/g4").set(game({date: "27/12", bookingCode: "5555"}));
  assert.strictEqual(await reason(joins.joinGame(db, auth("rami"), {code: "4821"}, NOW, deps())), "ambiguous");
  assert.strictEqual((await joins.joinGame(db, auth("rami"), {code: "5555"}, NOW, deps())).bookingId, "g4");
});

test("the Join tab's preview: the public copy, no code or token, and whether you're in", async () => {
  await db.doc("bookings/g1").set(game({phone: "0501234567"}));
  const p = await joins.previewByCode(db, auth("rami"), {code: "4821"}, NOW, {});
  assert.strictEqual(p.id, "g1");
  assert.strictEqual(p.inGame, false);
  assert.strictEqual(p.userName, "Dana");
  assert.ok(!("bookingCode" in p) && !("joinToken" in p) && !JSON.stringify(p).includes("0501234567"));
  assert.strictEqual((await joins.previewByCode(db, auth("dana"), {code: "4821"}, NOW, {})).inGame, true);
  assert.strictEqual(await reason(joins.previewByCode(db, auth("g", "anonymous"), {code: "4821"}, NOW, {})), "guest");
  assert.strictEqual(await reason(joins.previewByCode(db, auth("rami"), {code: "9999"}, NOW, {})), "bad_code");
});

test("a new link: only the organizer, and the old one stops working", async () => {
  await db.doc("bookings/g1").set(game());
  assert.strictEqual(await reason(joins.newJoinLink(db, auth("rami"), {bookingId: "g1"})), "not_organizer");
  const {token} = await joins.newJoinLink(db, auth("dana"), {bookingId: "g1"});
  assert.match(token, /^[A-Za-z0-9_-]{22}$/);
  assert.strictEqual(await reason(joins.joinGame(db, auth("rami"), {bookingId: "g1", token: TOKEN}, NOW, deps())), "bad_link");
  assert.strictEqual((await joins.joinGame(db, auth("rami"), {bookingId: "g1", token}, NOW, deps())).status, "joined");
});

test("every booking gets a token, and a new one a code no other game ahead has", async () => {
  await db.doc("bookings/g1").set(game());
  const old = game({joinToken: undefined});
  delete old.joinToken;
  await db.doc("bookings/g2").set({...old, date: "28/12"});
  const made = await joins.keepJoinSecrets(db, "g2", null, {...old, date: "28/12"}, NOW);
  assert.match(made.joinToken, /^[A-Za-z0-9_-]{22}$/);
  assert.notStrictEqual(made.bookingCode, "4821");
  assert.match(made.bookingCode, /^[0-9]{4}$/);
  const b = await data("g2");
  assert.strictEqual(b.joinToken, made.joinToken);
  // A booking with both and nothing new: nothing to do.
  assert.strictEqual(await joins.keepJoinSecrets(db, "g2", b, b, NOW), null);
  // The same code as a game that's over is fine.
  await db.doc("bookings/g0").set(game({date: "20/12", bookingCode: "7777"}));
  assert.strictEqual(await joins.keepJoinSecrets(db, "g5", null, game({bookingCode: "7777"}), NOW), null);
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
