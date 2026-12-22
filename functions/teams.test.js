// Play with a friend: the draw with picks (pairs who picked each other,
// one-sided picks, chains, more pairs than fit), which picks count, and the
// same team sizes, bench and waiting list as the app's own draw.
// No emulator needed: node functions/teams.test.js
const assert = require("assert");
const path = require("path");
const fs = require("fs");
const teams = require("./teams");
const notify = require("./notify");

/** A seeded random (mulberry32): the same draw every run. */
const seeded = (seed) => () => {
  seed = (seed + 0x6D2B79F5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};
const SEEDS = Array.from({length: 300}, (_, i) => i + 1);

const ids = (n, prefix = "p") => Array.from({length: n}, (_, i) => `${prefix}${i + 1}`);
const sizes = (t) => {
  const n = {A: 0, B: 0, C: 0};
  for (const v of Object.values(t)) n[v]++;
  return n;
};
const together = (t, ...who) => who.every((id) => t[id] === t[who[0]]);

/** A booking: [coming] said yes, plus a maybe, a no and one who hasn't answered. */
const game = (coming, more = {}) => ({
  userId: coming[0], date: "23/12", time: "20:00 - 21:30", maxPlayers: 21,
  playerIds: [...coming, "m1", "n1", "q1"],
  attending: {...Object.fromEntries(coming.map((id) => [id, "yes"])), m1: "maybe", n1: "no"},
  ...more,
});

const tests = [];
const test = (name, fn) => tests.push([name, fn]);

// ---------- the same sizes as the app ----------

test("team sizes: the same table as the app (test/fixtures/team_targets.json)", () => {
  const cases = JSON.parse(fs.readFileSync(path.join(__dirname, "..", "test", "fixtures", "team_targets.json"), "utf8"));
  assert.ok(cases.length >= 10);
  for (const c of cases) {
    assert.deepStrictEqual(teams.teamTargets(c.players, c.size), {a: c.a, b: c.b, bench: c.bench}, JSON.stringify(c));
  }
});

test("no picks: everyone once, the sizes as today, past three teams the last to sign up wait", () => {
  for (const [n, size] of [[2, 5], [8, 5], [9, 5], [10, 5], [14, 5], [15, 5], [17, 5], [18, 6], [23, 7], [4, 2], [5, 3]]) {
    const coming = ids(n);
    for (const seed of SEEDS.slice(0, 40)) {
      const t = teams.drawTeams(coming, size, {}, seeded(seed));
      assert.deepStrictEqual(Object.keys(t).sort(), [...coming].sort());
      const target = teams.teamTargets(Math.min(n, size * 3), size);
      const got = sizes(t);
      assert.deepStrictEqual(got, {A: target.a, B: target.b, C: target.bench + Math.max(0, n - size * 3)}, `${n} in ${size}s`);
      for (const id of coming.slice(size * 3)) assert.strictEqual(t[id], "C");
    }
  }
});

test("the room shows a server draw like the app's: A, B, the bench and the waiting list", () => {
  const coming = ids(17);
  const b = game(coming, {teamSize: 5});
  const drawn = teams.drawFor(b, {p1: "p2", p2: "p1"}, {teamSize: 5}, seeded(7));
  assert.strictEqual(drawn.teamSize, 5);
  assert.ok(Object.values(drawn.teams).every((v) => ["A", "B", "C"].includes(v)));
  const l = notify.lineupOf({...b, teams: drawn.teams});
  assert.strictEqual(l.a.length, 5);
  assert.strictEqual(l.b.length, 5);
  assert.strictEqual(l.bench.length, 5);
  assert.deepStrictEqual(l.waiting, ["p16", "p17"]);
  assert.deepStrictEqual([...l.a, ...l.b, ...l.bench, ...l.waiting].sort(), [...coming].sort());
});

test("still random: without picks anyone can land anywhere", () => {
  const coming = ids(15);
  const seen = {A: 0, B: 0, C: 0};
  for (const seed of SEEDS) seen[teams.drawTeams(coming, 5, {}, seeded(seed)).p1]++;
  for (const k of ["A", "B", "C"]) assert.ok(seen[k] > 50, JSON.stringify(seen));
});

// ---------- pairs ----------

test("mutual: two who picked each other always play in the same team, in any team", () => {
  const coming = ids(15);
  const where = {A: 0, B: 0, C: 0};
  for (const seed of SEEDS) {
    const t = teams.drawTeams(coming, 5, {p3: "p9", p9: "p3"}, seeded(seed));
    assert.ok(together(t, "p3", "p9"), `seed ${seed}`);
    where[t.p3]++;
    assert.deepStrictEqual(sizes(t), {A: 5, B: 5, C: 5});
  }
  for (const k of ["A", "B", "C"]) assert.ok(where[k] > 50, JSON.stringify(where));
});

test("mutual: several pairs, each kept, the sizes still as today", () => {
  const coming = ids(14);
  const picks = {p1: "p2", p2: "p1", p3: "p4", p4: "p3", p5: "p6", p6: "p5", p13: "p14", p14: "p13"};
  for (const seed of SEEDS) {
    const t = teams.drawTeams(coming, 5, picks, seeded(seed));
    for (const [x, y] of [["p1", "p2"], ["p3", "p4"], ["p5", "p6"], ["p13", "p14"]]) assert.ok(together(t, x, y), `seed ${seed}`);
    assert.deepStrictEqual(sizes(t), {A: 5, B: 5, C: 4});
  }
});

test("one-sided: kept when there's room, never at the cost of even teams", () => {
  // Room: the friend's team has places left.
  for (const seed of SEEDS) assert.ok(together(teams.drawTeams(ids(15), 5, {p4: "p11"}, seeded(seed)), "p4", "p11"));
  // No room: four players, two a side, p1 and p2 picked each other. p3 also
  // wants p1, but that team is full: 2 and 2, p3 on the other side.
  for (const seed of SEEDS) {
    const t = teams.drawTeams(ids(4), 5, {p1: "p2", p2: "p1", p3: "p1"}, seeded(seed));
    assert.deepStrictEqual(sizes(t), {A: 2, B: 2, C: 0});
    assert.ok(together(t, "p1", "p2"));
    assert.notStrictEqual(t.p3, t.p1);
  }
});

test("one-sided: a pair who picked each other comes first", () => {
  // p1 and p2 picked each other; p3 picked p2. Two sides of two: p3 can't join them.
  for (const seed of SEEDS) {
    const t = teams.drawTeams(ids(4), 5, {p1: "p2", p2: "p1", p3: "p2"}, seeded(seed));
    assert.ok(together(t, "p1", "p2"));
  }
});

test("chains: a -> b -> c, a circle, and someone who picked one of a pair", () => {
  for (const seed of SEEDS) {
    const chain = teams.drawTeams(ids(15), 5, {p1: "p2", p2: "p3"}, seeded(seed));
    assert.ok(together(chain, "p1", "p2", "p3"), `chain, seed ${seed}`);
    const circle = teams.drawTeams(ids(15), 5, {p1: "p2", p2: "p3", p3: "p1"}, seeded(seed));
    assert.ok(together(circle, "p1", "p2", "p3"), `circle, seed ${seed}`);
    const toPair = teams.drawTeams(ids(15), 5, {p1: "p2", p2: "p1", p7: "p1", p8: "p7"}, seeded(seed));
    assert.ok(together(toPair, "p1", "p2", "p7", "p8"), `to a pair, seed ${seed}`);
    assert.deepStrictEqual(sizes(toPair), {A: 5, B: 5, C: 5});
  }
});

test("a long chain fills a team and stops there: the rest of it plays elsewhere", () => {
  const picks = {p1: "p2", p2: "p3", p3: "p4", p4: "p5", p5: "p6", p6: "p7", p7: "p8"};
  for (const seed of SEEDS) {
    const t = teams.drawTeams(ids(10), 5, picks, seeded(seed));
    assert.deepStrictEqual(sizes(t), {A: 5, B: 5, C: 0});
  }
});

test("more pairs than fit: as many as the teams hold, the rest split, the sizes as today", () => {
  // Ten in fives, 5 and 5: two pairs fit in each team, four of the five pairs.
  const coming = ids(10);
  const picks = {};
  for (let i = 1; i <= 10; i += 2) Object.assign(picks, {[`p${i}`]: `p${i + 1}`, [`p${i + 1}`]: `p${i}`});
  for (const seed of SEEDS) {
    const t = teams.drawTeams(coming, 5, picks, seeded(seed));
    const kept = [1, 3, 5, 7, 9].filter((i) => together(t, `p${i}`, `p${i + 1}`)).length;
    assert.strictEqual(kept, 4, `seed ${seed}`);
    assert.deepStrictEqual(sizes(t), {A: 5, B: 5, C: 0});
  }
  // Padel, six coming, three a side: one pair a side, the third pair splits.
  for (const seed of SEEDS) {
    const t = teams.drawTeams(ids(6), 3, {p1: "p2", p2: "p1", p3: "p4", p4: "p3", p5: "p6", p6: "p5"}, seeded(seed));
    const kept = [1, 3, 5].filter((i) => together(t, `p${i}`, `p${i + 1}`)).length;
    assert.strictEqual(kept, 2);
  }
});

test("a pick to someone waiting (past three teams) is left out of the draw", () => {
  for (const seed of SEEDS) {
    const t = teams.drawTeams(ids(17), 5, {p1: "p17", p17: "p1"}, seeded(seed));
    assert.strictEqual(t.p17, "C");
    assert.deepStrictEqual(sizes(t), {A: 5, B: 5, C: 7});
  }
});

// ---------- which picks count ----------

test("only picks between two players coming count; the rest are to delete", () => {
  const b = game(ids(6), {playerIds: [...ids(6), "m1", "n1", "q1"]});
  const picks = {
    p1: "p2", p2: "p1", // a pair
    p3: "p3", // themselves
    p4: "m1", // a maybe
    p5: "gone", // left the game
    m1: "p1", // a maybe picking
    q1: "p2", // no answer, picking
    out: "p1", // not in the game at all
    p6: 7, // not a player
  };
  assert.deepStrictEqual(teams.livePicks(b, picks), {p1: "p2", p2: "p1"});
  assert.deepStrictEqual(teams.stalePicks(b, picks).sort(), ["m1", "out", "p3", "p4", "p5", "p6", "q1"]);
  assert.strictEqual(teams.pairCount(b, picks), 1);
});

test("the count: pairs who picked each other, not one-sided picks", () => {
  const b = game(ids(8));
  assert.strictEqual(teams.pairCount(b, {}), 0);
  assert.strictEqual(teams.pairCount(b, {p1: "p2"}), 0);
  assert.strictEqual(teams.pairCount(b, {p1: "p2", p2: "p1"}), 1);
  assert.strictEqual(teams.pairCount(b, {p1: "p2", p2: "p1", p3: "p4", p4: "p3", p5: "p1"}), 2);
  // p2 said "maybe": the pair no longer counts.
  assert.strictEqual(teams.pairCount({...b, attending: {...b.attending, p2: "maybe"}}, {p1: "p2", p2: "p1"}), 0);
});

test("who left the draw in an update: stopped coming or left the game", () => {
  const before = game(ids(5));
  assert.deepStrictEqual(teams.leftTheDraw(before, before), []);
  assert.deepStrictEqual(teams.leftTheDraw(before, {...before, attending: {...before.attending, p2: "maybe", p3: "no"}}), ["p2", "p3"]);
  assert.deepStrictEqual(teams.leftTheDraw(before, {...before, playerIds: before.playerIds.filter((id) => id !== "p4")}), ["p4"]);
  // Someone new coming is not leaving.
  assert.deepStrictEqual(teams.leftTheDraw(before, {...before, attending: {...before.attending, q1: "yes"}}), []);
});

// ---------- the request ----------

test("a request: new only when its id changes; our own write (request taken off) is not one", () => {
  const b = game(ids(4));
  const asked = {...b, drawRequest: {id: "r1", teamSize: 5, racket: false}};
  assert.strictEqual(teams.newRequest(b, asked), true);
  assert.strictEqual(teams.newRequest(asked, {...asked, attending: {...asked.attending, q1: "yes"}}), false);
  assert.strictEqual(teams.newRequest(asked, {...b, teams: {p1: "A"}}), false);
  assert.strictEqual(teams.newRequest(asked, {...b, drawRequest: {id: "r2"}}), true);
  // An older app's draw: teams on the phone, no request.
  assert.strictEqual(teams.newRequest(b, {...b, teams: {p1: "A", p2: "B"}, teamSize: 5}), false);
  for (const bad of [null, {}, {id: 3}, "r1"]) assert.strictEqual(teams.newRequest(b, {...b, drawRequest: bad}), false);
});

test("drawFor: the asked team size, two sides for racket games, picks off when the organizer turned them off", () => {
  const coming = ids(9);
  const b = game(coming);
  assert.strictEqual(teams.drawFor(b, {}, {teamSize: 6}, seeded(1)).teamSize, 6);
  // Not a size: the booking's own.
  assert.strictEqual(teams.drawFor({...b, teamSize: 7}, {}, {teamSize: 9}, seeded(1)).teamSize, 7);
  // Padel / tennis: everyone plays, two sides (5 and 4).
  assert.deepStrictEqual(sizes(teams.drawFor(b, {}, {teamSize: 5, racket: true}, seeded(1)).teams), {A: 5, B: 4, C: 0});
  // Fewer than two coming: no draw.
  assert.strictEqual(teams.drawFor(game(["p1"]), {}, {teamSize: 5}, seeded(1)), null);
  // Picking turned off: the same draw as with no picks at all.
  const picks = {p1: "p2", p2: "p1"};
  for (const seed of SEEDS.slice(0, 50)) {
    assert.deepStrictEqual(teams.drawFor({...b, pairsOff: true}, picks, {teamSize: 5}, seeded(seed)).teams,
      teams.drawTeams(coming, 5, {}, seeded(seed)));
  }
});

(async () => {
  let failed = 0;
  for (const [name, fn] of tests) {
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
