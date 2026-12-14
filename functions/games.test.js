// Waitlist promotion against the Firestore emulator (the server's own
// transaction, no rules). Run from the project root:
//   firebase emulators:exec --only firestore --project demo-stadium "node functions/games.test.js"
const assert = require("assert");
const admin = require("firebase-admin");
const {promoteFromWaitlist} = require("./games");

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error("run inside firebase emulators:exec");
admin.initializeApp({projectId: "demo-stadium"});
const db = admin.firestore();
const {FieldValue, Timestamp} = admin.firestore;

async function clear() {
  const games = await db.collection("games").get();
  for (const g of games.docs) {
    const players = await g.ref.collection("players").get();
    await Promise.all(players.docs.map((d) => d.ref.delete()));
    await g.ref.delete();
  }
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

  console.log("games tests passed");
  process.exit(0);
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
