// Waitlist promotion against the Firestore emulator (the server's own
// transaction, no rules). Run from the project root:
//   firebase emulators:exec --only firestore --project demo-stadium "node functions/games.test.js"
const assert = require("assert");
const admin = require("firebase-admin");
const {promoteFromWaitlist, israelParts, nextWeeklyStart, weeklyOpensAt, createNextWeekly, countFinishedGame, mergeCommunityVenues} = require("./games");

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error("run inside firebase emulators:exec");
admin.initializeApp({projectId: "demo-stadium"});
const db = admin.firestore();
const {FieldValue, Timestamp} = admin.firestore;

async function clear() {
  const games = await db.collection("games").get();
  for (const g of games.docs) {
    for (const sub of ["players", "contacts", "private"]) {
      const docs = await g.ref.collection(sub).get();
      await Promise.all(docs.docs.map((d) => d.ref.delete()));
    }
    await g.ref.delete();
  }
  for (const v of (await db.collection("community_venues").get()).docs) {
    const ps = await v.ref.collection("players").get();
    await Promise.all(ps.docs.map((d) => d.ref.delete()));
    await v.ref.delete();
  }
  const codes = await db.collection("game_codes").get();
  await Promise.all(codes.docs.map((d) => d.ref.delete()));
}

const at = (s) => Timestamp.fromMillis(Date.UTC(2026, 11, 14, 20, 0, s));

async function seed({confirmed, waiting, max = 3, waitMax = 4, status = "open"}) {
  await db.doc("games/g1").set({status, maxPlayers: max, waitMax, confirmedCount: confirmed.length, waitCount: waiting.length});
  for (const id of confirmed) await db.doc(`games/g1/players/${id}`).set({status: "confirmed", joinedAt: at(0)});
  for (const [id, s] of waiting) await db.doc(`games/g1/players/${id}`).set({status: "waitlisted", joinedAt: at(s)});
}

async function run(name, fn) {
  await clear();
  await fn();
  console.log("  ✔", name);
}

(async () => {
  await run("a cancel lets the first in line in (by join time)", async () => {
    await seed({confirmed: ["a", "b"], waiting: [["late", 9], ["first", 1], ["second", 5]]});
    assert.deepStrictEqual(await promoteFromWaitlist(db, "g1", FieldValue), ["first"]);
    const g = (await db.doc("games/g1").get()).data();
    assert.deepStrictEqual([g.confirmedCount, g.waitCount], [3, 2]);
    assert.strictEqual((await db.doc("games/g1/players/first").get()).data().status, "confirmed");
    assert.strictEqual((await db.doc("games/g1/players/second").get()).data().status, "waitlisted");
  });

  await run("no free seat, no waiting player, or a cancelled game: nobody moves", async () => {
    await seed({confirmed: ["a", "b", "c"], waiting: [["w", 1]]});
    assert.deepStrictEqual(await promoteFromWaitlist(db, "g1", FieldValue), []);
    await clear();
    await seed({confirmed: ["a"], waiting: []});
    assert.deepStrictEqual(await promoteFromWaitlist(db, "g1", FieldValue), []);
    await clear();
    await seed({confirmed: ["a"], waiting: [["w", 1]], status: "cancelled"});
    assert.deepStrictEqual(await promoteFromWaitlist(db, "g1", FieldValue), []);
  });

  await run("two seats free at once, two promotions at once: never over the cap", async () => {
    await seed({confirmed: ["a"], waiting: [["w1", 1], ["w2", 2], ["w3", 3]]});
    const results = await Promise.all([promoteFromWaitlist(db, "g1", FieldValue), promoteFromWaitlist(db, "g1", FieldValue)]);
    assert.strictEqual(results.flat().length, 2);
    const g = (await db.doc("games/g1").get()).data();
    assert.deepStrictEqual([g.confirmedCount, g.waitCount], [3, 1]);
    assert.strictEqual((await db.doc("games/g1/players/w3").get()).data().status, "waitlisted");
  });

  // Weekly games, in Israel time.
  const iso = (d) => d.toISOString();
  const thu = new Date("2026-12-17T16:00:00Z"); // Thursday 18:00 (winter)
  assert.deepStrictEqual(israelParts(thu), {y: 2026, m: 12, d: 17, h: 18, mi: 0, wd: 4});
  assert.strictEqual(iso(nextWeeklyStart(thu)), "2026-12-24T16:00:00.000Z");
  assert.strictEqual(iso(nextWeeklyStart(new Date("2027-03-25T16:00:00Z"))), "2027-04-01T15:00:00.000Z"); // summer time
  const sun20 = {openWeekday: 7, openHour: 20, openMinute: 0};
  assert.strictEqual(iso(weeklyOpensAt(thu, sun20)), "2026-12-13T18:00:00.000Z");
  assert.strictEqual(iso(weeklyOpensAt(new Date("2026-12-20T17:00:00Z"), sun20)), "2026-12-13T18:00:00.000Z");
  assert.strictEqual(iso(weeklyOpensAt(new Date("2026-12-20T19:00:00Z"), sun20)), "2026-12-20T18:00:00.000Z");
  console.log("  ✔ weekly times in Israel time (incl. the summer-time switch)");

  await run("after a weekly game: next week's game, new code, the organizer in, once", async () => {
    const start = Timestamp.fromDate(new Date("2026-12-17T16:00:00Z"));
    await db.doc("games/w1").set({
      organizerId: "org", organizerName: "Shady", venueName: "Court X", maxPlayers: 15, waitMax: 4, durationMin: 120,
      weekly: sun20, weeklyPending: true, status: "open", startAt: start, confirmedCount: 12, waitCount: 3,
    });
    await db.doc("games/w1/players/org").set({name: "Shady", status: "confirmed"});
    await db.doc("games/w1/contacts/org").set({fullName: "Shady M", phone: "0501234567", email: "o@x.com"});
    const fs = {FieldValue, Timestamp};
    assert.strictEqual(await createNextWeekly(db, "w1", fs, new Date("2026-12-17T17:00:00Z")), null); // still playing
    const made = await createNextWeekly(db, "w1", fs, new Date("2026-12-17T19:00:00Z"));
    assert.ok(made && /^[1-9][0-9]{5}$/.test(made.code));
    const next = (await db.doc(`games/${made.gameId}`).get()).data();
    assert.strictEqual(iso(next.startAt.toDate()), "2026-12-24T16:00:00.000Z");
    assert.strictEqual(iso(next.opensAt.toDate()), "2026-12-20T18:00:00.000Z");
    assert.deepStrictEqual([next.confirmedCount, next.waitCount, next.status, next.seriesId], [1, 0, "open", "w1"]);
    assert.strictEqual((await db.doc(`games/${made.gameId}/players/org`).get()).data().status, "confirmed");
    assert.strictEqual((await db.doc(`game_codes/${made.code}`).get()).data().gameId, made.gameId);
    const old = (await db.doc("games/w1").get()).data();
    assert.deepStrictEqual([old.nextGameId, old.weeklyPending, old.status], [made.gameId, false, "done"]);
    assert.strictEqual(await createNextWeekly(db, "w1", fs, new Date("2026-12-17T20:00:00Z")), null); // only once
  });

  await run("a finished game counts once for its court; a returning player counts once", async () => {
    const start = Timestamp.fromDate(new Date("2026-12-17T16:00:00Z"));
    const base = {communityVenueId: "cv1", status: "open", durationMin: 120, startAt: start, counted: false};
    await db.doc("community_venues/cv1").set({name: "Court X"});
    await db.doc("games/c1").set(base);
    await db.doc("games/c1/players/a").set({status: "confirmed"});
    await db.doc("games/c1/players/guestX").set({status: "confirmed"});
    await db.doc("games/c1/players/w").set({status: "waitlisted"});
    await db.doc("games/c1/contacts/guestX").set({phone: "+972 50-111-2222"});
    const later = new Date("2026-12-17T19:00:00Z");
    assert.strictEqual(await countFinishedGame(db, "c1", FieldValue, new Date("2026-12-17T17:00:00Z")), false); // still on
    assert.strictEqual(await countFinishedGame(db, "c1", FieldValue, later), true);
    assert.strictEqual(await countFinishedGame(db, "c1", FieldValue, later), false); // once
    // Next week: the same guest from a new device (another uid, same phone) and a new player.
    await db.doc("games/c2").set(base);
    await db.doc("games/c2/players/a").set({status: "confirmed"});
    await db.doc("games/c2/players/guestY").set({status: "confirmed"});
    await db.doc("games/c2/players/b").set({status: "confirmed"});
    await db.doc("games/c2/contacts/guestY").set({phone: "0501112222"});
    assert.strictEqual(await countFinishedGame(db, "c2", FieldValue, later), true);
    // A cancelled game doesn't count.
    await db.doc("games/c3").set({...base, status: "cancelled"});
    assert.strictEqual(await countFinishedGame(db, "c3", FieldValue, later), false);
    const v = (await db.doc("community_venues/cv1").get()).data();
    assert.deepStrictEqual([v.gamesCount, v.uniquePlayersCount], [2, 3]);
    assert.strictEqual((await db.doc("games/c3").get()).data().counted, true);
  });

  await run("merging a duplicate court: games move, counts add up, shared players count once", async () => {
    await db.doc("community_venues/dup").set({name: "Benedictus Nazareth", gamesCount: 3, uniquePlayersCount: 2});
    await db.doc("community_venues/dup/players/a").set({at: 1});
    await db.doc("community_venues/dup/players/b").set({at: 1});
    await db.doc("community_venues/main").set({name: "מגרש בנדקטוס", city: "נצרת", gamesCount: 10, uniquePlayersCount: 2});
    await db.doc("community_venues/main/players/a").set({at: 0});
    await db.doc("community_venues/main/players/c").set({at: 0});
    await db.doc("games/m1").set({communityVenueId: "dup", venueName: "Benedictus Nazareth"});
    await db.doc("games/m2").set({communityVenueId: "dup", venueName: "Benedictus Nazareth"});
    const r = await mergeCommunityVenues(db, "dup", "main", FieldValue);
    assert.deepStrictEqual(r, {games: 2, players: 1});
    const main = (await db.doc("community_venues/main").get()).data();
    assert.deepStrictEqual([main.gamesCount, main.uniquePlayersCount], [13, 3]);
    const g = (await db.doc("games/m1").get()).data();
    assert.deepStrictEqual([g.communityVenueId, g.venueName, g.movedFrom], ["main", "מגרש בנדקטוס", "dup"]);
    const dup = (await db.doc("community_venues/dup").get()).data();
    assert.deepStrictEqual([dup.gamesCount, dup.uniquePlayersCount], [0, 0]);
    // Running it again changes nothing.
    assert.deepStrictEqual(await mergeCommunityVenues(db, "dup", "main", FieldValue), {games: 0, players: 0});
    assert.strictEqual((await db.doc("community_venues/main").get()).data().gamesCount, 13);
  });

  console.log("games tests passed");
  process.exit(0);
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
