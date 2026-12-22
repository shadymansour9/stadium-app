// Play with a friend on the server, against the Firestore emulator (the
// server's own code, no rules): the draw request is handled once, the write
// that saves the teams doesn't draw again, the lineup push fires exactly once
// per draw, and picks that no longer make sense are deleted. Run from the
// project root:
//   firebase emulators:exec --only firestore --project demo-stadium "node functions/picks.test.js"
const assert = require("assert");
const admin = require("firebase-admin");
const teams = require("./teams");
const notify = require("./notify");

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error("run inside firebase emulators:exec");
admin.initializeApp({projectId: "demo-stadium"});
const db = admin.firestore();
const {FieldValue} = admin.firestore;

const seeded = (seed) => () => {
  seed = (seed + 0x6D2B79F5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};

const ids = (n) => Array.from({length: n}, (_, i) => `p${i + 1}`);
const COMING = ids(12);
const BK = "bookings/k1";
const ref = db.doc(BK);
const pick = (uid) => db.doc(`${BK}/picks/${uid}`);
const NOON = notify.israelTime(2026, 12, 22, 12, 0);

async function clear() {
  for (const b of (await db.collection("bookings").get()).docs) {
    const ps = await b.ref.collection("picks").get();
    await Promise.all(ps.docs.map((d) => d.ref.delete()));
    await b.ref.delete();
  }
}

/** Twelve coming in fives (5, 5, 2 on the bench), plus a maybe. */
async function seed(more = {}, picks = {}) {
  await ref.set({
    userId: "p1", stadiumName: "Court", date: "23/12", time: "20:00 - 21:30", maxPlayers: 15, teamSize: 5,
    playerIds: [...COMING, "m1"],
    attending: {...Object.fromEntries(COMING.map((id) => [id, "yes"])), m1: "maybe"},
    ...more,
  });
  for (const [uid, friend] of Object.entries(picks)) await pick(uid).set({with: friend, at: FieldValue.serverTimestamp()});
}

const data = async () => (await ref.get()).data();
const pickIds = async () => (await ref.collection("picks").get()).docs.map((d) => d.id).sort();

/** The app's request, as the booking-update trigger sees it: [before] and [after]. */
async function ask(id, request = {}) {
  const before = await data();
  await ref.update({drawRequest: {id, teamSize: 5, racket: false, at: FieldValue.serverTimestamp(), ...request}});
  return {before, after: await data()};
}

async function run(name, fn) {
  await clear();
  await fn();
  console.log("  ✔", name);
}

(async () => {
  let failed = 0;
  const tests = [
    ["a request draws once: teams with the pair together, drawnAt, the request taken off", async () => {
      await seed({}, {p2: "p9", p9: "p2", p4: "p11"});
      const {before, after} = await ask("r1");
      assert.strictEqual(await teams.onBookingChange(db, "k1", before, after, FieldValue, seeded(3)), true);
      const b = await data();
      assert.strictEqual(b.drawRequest, undefined);
      assert.strictEqual(b.teamSize, 5);
      assert.ok(b.drawnAt && typeof b.drawnAt.toMillis === "function");
      assert.strictEqual(b.teams.p2, b.teams.p9);
      assert.strictEqual(b.teams.p4, b.teams.p11);
      const l = notify.lineupOf(b);
      assert.deepStrictEqual([l.a.length, l.b.length, l.bench.length], [5, 5, 2]);
      // Picks stay: a redraw uses them too.
      assert.deepStrictEqual(await pickIds(), ["p2", "p4", "p9"]);
    }],

    ["no loop: our own write comes back without a request and draws nothing; one lineup push per draw", async () => {
      await seed({}, {p2: "p9", p9: "p2"});
      const first = await ask("r1");
      await teams.onBookingChange(db, "k1", first.before, first.after, FieldValue, seeded(5));
      const drawn = await ref.get();
      // The update our transaction made, as the trigger gets it next.
      const second = {before: first.after, after: drawn.data()};
      assert.strictEqual(await teams.onBookingChange(db, "k1", second.before, second.after, FieldValue, seeded(6)), false);
      const again = await ref.get();
      assert.strictEqual(again.updateTime.toMillis(), drawn.updateTime.toMillis(), "the booking was written again");
      // The lineup push goes by drawnAt: not for the request, once for the teams
      // (at night the 08:00 run sends that one instead).
      assert.strictEqual(notify.newDraw(first.before, first.after), false);
      assert.strictEqual(notify.lineupNow(first.before, first.after, NOON), false);
      assert.strictEqual(notify.newDraw(second.before, second.after), true);
      const quiet = notify.isQuiet(new Date(notify.drawTime(second.after)));
      assert.strictEqual(notify.lineupNow(second.before, second.after, NOON), !quiet);
      // The function run again for the same request (a retry): nothing new.
      assert.strictEqual(await teams.onBookingChange(db, "k1", first.before, first.after, FieldValue, seeded(7)), false);
      assert.strictEqual((await ref.get()).updateTime.toMillis(), drawn.updateTime.toMillis());
    }],

    ["a redraw: a new request draws again, with a new drawnAt", async () => {
      await seed({}, {p2: "p9", p9: "p2"});
      const one = await ask("r1");
      await teams.onBookingChange(db, "k1", one.before, one.after, FieldValue, seeded(1));
      const at1 = (await data()).drawnAt.toMillis();
      await new Promise((r) => setTimeout(r, 5));
      const two = await ask("r2");
      assert.strictEqual(await teams.onBookingChange(db, "k1", two.before, two.after, FieldValue, seeded(2)), true);
      const b = await data();
      assert.ok(b.drawnAt.toMillis() > at1);
      assert.strictEqual(b.teams.p2, b.teams.p9);
    }],

    ["a request replaced by a newer one is skipped; the newer one draws", async () => {
      await seed();
      const old = await ask("r1");
      const newer = await ask("r2");
      assert.strictEqual(await teams.onBookingChange(db, "k1", old.before, old.after, FieldValue), false);
      assert.strictEqual((await data()).teams, undefined);
      assert.strictEqual(await teams.onBookingChange(db, "k1", newer.before, newer.after, FieldValue), true);
    }],

    ["fewer than two coming: the request is taken off, no teams", async () => {
      await seed({playerIds: ["p1", "m1"], attending: {p1: "yes", m1: "maybe"}});
      const {before, after} = await ask("r1");
      assert.strictEqual(await teams.onBookingChange(db, "k1", before, after, FieldValue), false);
      const b = await data();
      assert.strictEqual(b.drawRequest, undefined);
      assert.strictEqual(b.teams, undefined);
      assert.strictEqual(b.drawnAt, undefined);
    }],

    ["picking turned off: the server draw ignores the picks", async () => {
      await seed({pairsOff: true}, {p2: "p9", p9: "p2"});
      const {before, after} = await ask("r1");
      await teams.onBookingChange(db, "k1", before, after, FieldValue, seeded(11));
      assert.deepStrictEqual((await data()).teams, teams.drawTeams(COMING, 5, {}, seeded(11)));
    }],

    ["an older app's draw on the phone (teams, no request): nothing runs, the picks stay", async () => {
      await seed({}, {p2: "p9", p9: "p2"});
      const before = await data();
      await ref.update({teams: teams.drawTeams(COMING, 5, {}, seeded(1)), teamSize: 5});
      const after = await data();
      const written = (await ref.get()).updateTime.toMillis();
      assert.strictEqual(await teams.onBookingChange(db, "k1", before, after, FieldValue), false);
      assert.strictEqual((await ref.get()).updateTime.toMillis(), written);
      assert.deepStrictEqual(await pickIds(), ["p2", "p9"]);
    }],

    ["someone stops coming: their pick and the picks pointing to them are deleted", async () => {
      await seed({}, {p2: "p9", p9: "p2", p4: "p9", p5: "p6"});
      const before = await data();
      await ref.update({"attending.p9": "maybe"});
      await teams.onBookingChange(db, "k1", before, await data(), FieldValue);
      assert.deepStrictEqual(await pickIds(), ["p5"]);
    }],

    ["someone leaves the game: the same", async () => {
      await seed({}, {p2: "p3", p3: "p2", p6: "p7"});
      const before = await data();
      await ref.update({playerIds: FieldValue.arrayRemove("p6")});
      await teams.onBookingChange(db, "k1", before, await data(), FieldValue);
      assert.deepStrictEqual(await pickIds(), ["p2", "p3"]);
    }],

    ["the count: pairs who picked each other; a pick that makes no sense is deleted", async () => {
      await seed();
      await pick("p2").set({with: "p9"});
      assert.strictEqual(await teams.onPickChange(db, "k1"), 0);
      await pick("p9").set({with: "p2"});
      assert.strictEqual(await teams.onPickChange(db, "k1"), 1);
      assert.strictEqual((await data()).pairCount, 1);
      // A pick of a "maybe": deleted, the count stays.
      await pick("p3").set({with: "m1"});
      assert.strictEqual(await teams.onPickChange(db, "k1"), 1);
      assert.deepStrictEqual(await pickIds(), ["p2", "p9"]);
      // Cleared: back to 0. The count is written only when it changes.
      await pick("p9").delete();
      assert.strictEqual(await teams.onPickChange(db, "k1"), 0);
      const written = (await ref.get()).updateTime.toMillis();
      assert.strictEqual(await teams.onPickChange(db, "k1"), 0);
      assert.strictEqual((await ref.get()).updateTime.toMillis(), written);
    }],

    ["the count's own write doesn't set anything off", async () => {
      await seed({}, {p2: "p9", p9: "p2"});
      const before = await data();
      await teams.onPickChange(db, "k1");
      const after = await data();
      assert.strictEqual(after.pairCount, 1);
      assert.strictEqual(await teams.onBookingChange(db, "k1", before, after, FieldValue), false);
      assert.deepStrictEqual(await pickIds(), ["p2", "p9"]);
    }],

    ["a cancelled game (the booking deleted): its picks go too", async () => {
      await seed({}, {p2: "p9", p9: "p2"});
      await ref.delete();
      assert.strictEqual(await teams.cleanPicks(db, "k1"), 2);
      assert.deepStrictEqual(await pickIds(), []);
      assert.strictEqual(await teams.onPickChange(db, "k1"), null);
    }],
  ];
  for (const [name, fn] of tests) {
    try {
      await run(name, fn);
    } catch (e) {
      failed++;
      console.log("  ✘", name, "\n", e);
    }
  }
  console.log(failed ? `${failed} failed` : `${tests.length} passed`);
  process.exit(failed ? 1 : 0);
})();
