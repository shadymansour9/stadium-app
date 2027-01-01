// Game pushes for players: who gets what and when (lineup, the evening before,
// two hours before), at most one of each per person per game, and nothing
// new between 23:00 and 08:00 except two hours before.
// No emulator needed: node functions/notify.test.js
const assert = require("assert");
const path = require("path");
const fs = require("fs");
const notify = require("./notify");
const {dayOfKey} = require("./mail");

const {israelTime: il} = notify;
// The game: Wednesday 23 December 2026, 20:00 - 21:30. Now: Tuesday noon.
const NOW = il(2026, 12, 22, 12, 0);
const DAY = dayOfKey("23/12", NOW); // יום רביעי
const LINK = "https://stadium-d5b5f.web.app/?join=bk1";

const ids = (prefix, n) => Array.from({length: n}, (_, i) => `${prefix}${i + 1}`);
const all = (list, v) => Object.fromEntries(list.map((id) => [id, v]));
const YES = ["o", ...ids("y", 11)]; // the organizer and 11 more coming
/** Organizer o; coming y1-y11; m1 maybe, n1 not coming, q1 no answer; teams of five. */
const game = (more = {}) => ({
  userId: "o", stadiumId: "arena_1", stadiumName: "מגרש מרכזי", date: "23/12", time: "20:00 - 21:30", maxPlayers: 15,
  playerIds: [...YES, "m1", "n1", "q1"],
  attending: {...all(YES, "yes"), m1: "maybe", n1: "no"},
  ...more,
});
const drawn = (more = {}) => game({
  teamSize: 5, drawnAt: il(2026, 12, 22, 12, 0).getTime(),
  teams: {...all(["o", "y1", "y2", "y3", "y4"], "A"), ...all(["y5", "y6", "y7", "y8", "y9"], "B"), y10: "C", y11: "C"},
  ...more,
});
const byUid = (pushes) => Object.fromEntries(pushes.map(({uid, msg}) => [uid, msg]));
const uids = (pushes) => pushes.map((p) => p.uid);

const tests = [];
const test = (name, fn) => tests.push([name, fn]);

// ---------- the lineup is ready ----------

test("lineup: everyone coming hears their team, one push each", () => {
  const pushes = notify.lineupPushes(drawn(), "bk1", DAY);
  assert.deepStrictEqual(uids(pushes), ids("y", 11));
  const m = byUid(pushes);
  assert.deepStrictEqual(m.y1, {
    title: "⚽ ההרכבים מוכנים", body: "יום רביעי 20:00 · מגרש מרכזי · אתה בקבוצה א׳", tag: "lineup-bk1", link: LINK,
  });
  assert.strictEqual(m.y5.body, "יום רביעי 20:00 · מגרש מרכזי · אתה בקבוצה ב׳");
  assert.strictEqual(m.y10.body, "יום רביעי 20:00 · מגרש מרכזי · אתה בקבוצה ג׳ · על הספסל");
});

test("lineup: not the organizer (who drew it), maybe, not coming or no answer", () => {
  const got = uids(notify.lineupPushes(drawn(), "bk1", DAY));
  for (const uid of ["o", "m1", "n1", "q1"]) assert.ok(!got.includes(uid), uid);
});

test("lineup: past three full teams, the last to sign up are waiting", () => {
  const many = ids("y", 16);
  const b = drawn({
    playerIds: ["o", ...many], attending: all(["o", ...many], "yes"),
    teams: {...all(["o", "y1", "y2", "y3", "y4"], "A"), ...all(["y5", "y6", "y7", "y8", "y9"], "B"), ...all(ids("y", 16).slice(9), "C")},
  });
  const m = byUid(notify.lineupPushes(b, "bk1", DAY));
  assert.strictEqual(m.y14.body, "יום רביעי 20:00 · מגרש מרכזי · אתה בקבוצה ג׳ · על הספסל");
  assert.strictEqual(m.y15.body, "יום רביעי 20:00 · מגרש מרכזי · אתה בהמתנה");
  assert.strictEqual(m.y16.body, "יום רביעי 20:00 · מגרש מרכזי · אתה בהמתנה");
});

test("lineup: someone who says 'coming' after the draw hears where the room puts them", () => {
  const b = drawn({playerIds: [...game().playerIds, "late"], attending: {...game().attending, late: "yes"}});
  assert.strictEqual(byUid(notify.lineupPushes(b, "bk1", DAY)).late.body, "יום רביעי 20:00 · מגרש מרכזי · אתה בקבוצה ג׳ · על הספסל");
});

test("lineup: no teams, no push", () => {
  assert.deepStrictEqual(notify.lineupPushes(game(), "bk1", DAY), []);
});

test("lineup: only a draw sends it (not a move, a new size, an answer or clearing)", () => {
  const t1 = {toMillis: () => 1000};
  const t2 = {toMillis: () => 2000};
  assert.strictEqual(notify.newDraw({}, {drawnAt: t1}), true, "first draw");
  assert.strictEqual(notify.newDraw({drawnAt: t1}, {drawnAt: t2}), true, "draw again");
  assert.strictEqual(notify.newDraw({drawnAt: t1, teams: {a: "A"}}, {drawnAt: {toMillis: () => 1000}, teams: {a: "B"}}), false, "a move");
  assert.strictEqual(notify.newDraw({drawnAt: t1, teamSize: 5}, {drawnAt: t1, teamSize: 6}), false, "a new size");
  assert.strictEqual(notify.newDraw({drawnAt: t1}, {}), false, "cleared");
  assert.strictEqual(notify.newDraw({}, {teams: {a: "A"}}), false, "teams without a draw (older app)");
  assert.strictEqual(notify.drawTime({drawnAt: {_seconds: 2, _nanoseconds: 5e8}}), 2500);
  assert.strictEqual(notify.drawTime({drawnAt: "2026-12-22T10:00:00.000Z"}), Date.UTC(2026, 11, 22, 10));
});

test("lineup at night waits for 08:00", () => {
  const draw = (at) => ({drawnAt: at.getTime()});
  for (const [h, m, now] of [[22, 59, true], [23, 0, false], [3, 0, false], [7, 59, false], [8, 0, true], [12, 0, true]]) {
    const at = il(2026, 12, h < 12 ? 23 : 22, h, m);
    assert.strictEqual(notify.lineupNow({}, draw(at), at), now, `${h}:${m}`);
  }
  // A drawnAt the app didn't write (daytime, saved at night) doesn't get through either.
  assert.strictEqual(notify.lineupNow({}, draw(il(2026, 12, 22, 12, 0)), il(2026, 12, 23, 2, 0)), false);
  const morning = il(2026, 12, 23, 8, 0);
  for (const [d, h, m, sends] of [[22, 22, 59, false], [22, 23, 0, true], [23, 2, 0, true], [23, 7, 59, true], [23, 8, 0, false], [22, 3, 0, false]]) {
    assert.strictEqual(notify.drawnLastNight(draw(il(2026, 12, d, h, m)), morning), sends, `${d}/12 ${h}:${m}`);
  }
});

test("lineup: each draw is sent exactly once, right away or at 08:00", () => {
  const mornings = [21, 22, 23, 24].map((d) => il(2026, 12, d, 8, 0));
  for (let t = il(2026, 12, 21, 8, 0).getTime(); t < il(2026, 12, 24, 8, 0).getTime(); t += 7 * 60e3) {
    const b = {drawnAt: t};
    const sends = (notify.lineupNow({}, b, new Date(t)) ? 1 : 0) + mornings.filter((m) => notify.drawnLastNight(b, m)).length;
    assert.strictEqual(sends, 1, new Date(t).toISOString());
  }
});

// ---------- 20:00 the day before ----------

test("evening: coming -> time, court and team", () => {
  const m = byUid(notify.eveningPushes(drawn(), "bk1", DAY));
  assert.deepStrictEqual(m.y1, {
    title: "⏰ מחר 20:00 · מגרש מרכזי", body: "אתה בקבוצה א׳ · יום רביעי 23/12", tag: "reminder-bk1", link: LINK,
  });
  assert.strictEqual(m.y10.body, "אתה בקבוצה ג׳ · על הספסל · יום רביעי 23/12");
});

test("evening: coming, teams not drawn yet -> the day, and how to drop out", () => {
  const m = byUid(notify.eveningPushes(game(), "bk1", DAY));
  assert.deepStrictEqual(m.y1, {
    title: "⏰ מחר 20:00 · מגרש מרכזי", body: "יום רביעי 23/12 · לא מגיע? עדכן באפליקציה", tag: "reminder-bk1", link: LINK,
  });
});

test("evening: maybe or no answer -> asked to answer; not coming -> nothing", () => {
  const m = byUid(notify.eveningPushes(game(), "bk1", DAY));
  const ask = {title: "⏰ מחר 20:00 · עוד לא אישרת הגעה", body: "מגיע? ענה באפליקציה", tag: "reminder-bk1", link: LINK};
  assert.deepStrictEqual(m.m1, ask);
  assert.deepStrictEqual(m.q1, ask);
  assert.strictEqual(m.n1, undefined);
});

test("evening: a game the court booked (\"manual\"): no summary, the players who joined get theirs", () => {
  const b = game({userId: "manual", playerIds: ["y1", "m1", "n1"], attending: {y1: "yes", m1: "maybe", n1: "no"}});
  assert.deepStrictEqual(uids(notify.eveningPushes(b, "bk1", DAY)), ["y1", "m1"]);
  assert.deepStrictEqual(notify.eveningEmailUids(b), ["y1", "m1"]);
  assert.deepStrictEqual(uids(notify.soonPushes(b, "bk1")), ["y1"]);
});

test("evening: the organizer gets one summary instead", () => {
  const pushes = notify.eveningPushes(game(), "bk1", DAY);
  assert.deepStrictEqual(pushes[0], {uid: "o", msg: {
    title: "⏰ מחר 20:00 · 12 מגיעים · 1 עוד לא ענה", body: "מגרש מרכזי · 1 אולי", tag: "reminder-bk1", link: LINK,
  }});
  assert.strictEqual(pushes.filter((p) => p.uid === "o").length, 1);
  const few = game({playerIds: ["o", "a", "b", "c"], attending: {o: "yes", a: "no"}});
  assert.strictEqual(notify.eveningPushes(few, "bk1", DAY)[0].msg.title, "⏰ מחר 20:00 · 1 מגיע · 2 עוד לא ענו");
  assert.strictEqual(notify.eveningPushes(few, "bk1", DAY)[0].msg.body, "מגרש מרכזי");
  const done = game({playerIds: ["o", "a"], attending: {o: "yes", a: "yes"}});
  assert.strictEqual(notify.eveningPushes(done, "bk1", DAY)[0].msg.title, "⏰ מחר 20:00 · 2 מגיעים · כולם ענו");
});

test("evening: one push per person", () => {
  const got = uids(notify.eveningPushes(drawn(), "bk1", DAY));
  assert.deepStrictEqual(got, ["o", ...ids("y", 11), "m1", "q1"]);
});

test("evening email: everyone but those not coming (the organizer always)", () => {
  assert.deepStrictEqual(notify.eveningEmailUids(game()), [...YES, "m1", "q1"]);
  assert.deepStrictEqual(notify.eveningEmailUids(game({attending: {o: "no"}})), ["o", ...ids("y", 11), "m1", "n1", "q1"]);
});

// ---------- two hours before ----------

test("two hours before: everyone coming, the organizer too, with their team", () => {
  const pushes = notify.soonPushes(drawn(), "bk1");
  assert.deepStrictEqual(uids(pushes), YES);
  const m = byUid(pushes);
  assert.deepStrictEqual(m.y5, {title: "⚽ בעוד שעתיים · מגרש מרכזי", body: "20:00 · אתה בקבוצה ב׳", tag: "reminder-bk1", link: LINK});
  assert.strictEqual(m.o.body, "20:00 · אתה בקבוצה א׳");
  assert.strictEqual(byUid(notify.soonPushes(game(), "bk1")).y1.body, "המשחק ב-20:00");
});

test("two hours before: each game in exactly one quarter-hour run, at night too", () => {
  const runs = [];
  for (let t = il(2026, 12, 22, 0, 0).getTime(); t < il(2026, 12, 26, 0, 0).getTime(); t += 15 * 60e3) runs.push(new Date(t));
  const runOf = (b) => {
    const due = runs.filter((at) => notify.dueSoon(b, at));
    assert.strictEqual(due.length, 1, `${b.date} ${b.time}: ${due.map((d) => d.toISOString())}`);
    return due[0].getTime();
  };
  assert.strictEqual(runOf(game()), il(2026, 12, 23, 18, 0).getTime());
  assert.strictEqual(runOf(game({time: "20:10 - 21:40"})), il(2026, 12, 23, 18, 15).getTime());
  assert.strictEqual(runOf(game({time: "07:00 - 08:30"})), il(2026, 12, 23, 5, 0).getTime());
  // After midnight: the run the evening before, on the day before.
  assert.strictEqual(runOf(game({date: "24/12", time: "00:30 - 02:00"})), il(2026, 12, 23, 22, 30).getTime());
  assert.strictEqual(runOf(game({date: "24/12", time: "01:00 - 02:30"})), il(2026, 12, 23, 23, 0).getTime());
  assert.strictEqual(notify.dueSoon(game({time: "?"}), il(2026, 12, 23, 18, 0)), false);
});

test("the year ends: a game on 1/1 is next year", () => {
  const b = game({date: "1/1", time: "10:00 - 11:30"});
  assert.strictEqual(notify.startsAt(b, il(2026, 12, 31, 20, 0)).getTime(), il(2027, 1, 1, 10, 0).getTime());
  assert.strictEqual(notify.dueSoon(b, il(2027, 1, 1, 8, 0)), true);
});

// ---------- after the game: the MVP vote ----------

test("MVP: everyone who was coming, the organizer too, and nobody else", () => {
  const pushes = notify.mvpPushes(game(), "bk1");
  assert.deepStrictEqual(uids(pushes), YES);
  assert.deepStrictEqual(pushes[0].msg, {title: "מי היה ה-MVP?", body: "הצביעו בחדר המשחק", tag: "mvp-bk1", link: LINK});
  assert.deepStrictEqual(notify.mvpPushes(game({playerIds: ["o"], attending: {o: "yes"}}), "bk1"), [], "nobody to vote for");
  assert.deepStrictEqual(notify.mvpPushes(game({noShow: true}), "bk1"), [], "nobody came");
  assert.deepStrictEqual(uids(notify.mvpPushes(game({userId: "manual", playerIds: ["y1", "y2"], attending: {y1: "yes", y2: "yes"}}), "bk1")), ["y1", "y2"]);
});

test("MVP: one run, 15 minutes after the end (by its length, past midnight too)", () => {
  const runs = [];
  for (let t = il(2026, 12, 22, 0, 0).getTime(); t < il(2027, 1, 3, 0, 0).getTime(); t += 15 * 60e3) runs.push(new Date(t));
  const runOf = (b) => {
    const due = runs.filter((at) => notify.dueMvp(b, at));
    assert.strictEqual(due.length, 1, `${b.date} ${b.time}`);
    return due[0].getTime();
  };
  assert.strictEqual(runOf(game({durationMinutes: 90})), il(2026, 12, 23, 21, 45).getTime());
  assert.strictEqual(runOf(game()), il(2026, 12, 23, 22, 15).getTime(), "no length: two hours, as in the app");
  assert.strictEqual(runOf(game({time: "20:10 - 21:40", durationMinutes: 90})), il(2026, 12, 23, 22, 0).getTime());
  assert.strictEqual(runOf(game({date: "1/1", time: "22:00 - 00:00", durationMinutes: 120, createdAt: "2027-01-01T15:23:19"})),
    il(2027, 1, 2, 0, 15).getTime());
  assert.strictEqual(runOf(game({date: "31/12", time: "23:00 - 00:30", durationMinutes: 90})), il(2027, 1, 1, 0, 45).getTime());
  assert.strictEqual(notify.dueMvp(game({time: "?"}), il(2026, 12, 23, 22, 15)), false);
});

// ---------- quiet hours ----------

test("quiet hours are 23:00 - 08:00 in Israel, summer and winter", () => {
  for (const [y, mo, d] of [[2026, 12, 22], [2027, 7, 1]]) {
    for (const [h, m, quiet] of [[22, 59, false], [23, 0, true], [0, 0, true], [3, 0, true], [7, 59, true], [8, 0, false], [20, 0, false]]) {
      assert.strictEqual(notify.isQuiet(il(y, mo, d, h, m)), quiet, `${d}/${mo} ${h}:${m}`);
    }
  }
});

// ---------- a whole game, person by person ----------

/**
 * Every push about one game from now to its start: the evening before (20:00),
 * the lineup (right away or at 08:00) and two hours before (every 15 minutes).
 * [{at, kind, uid, msg}].
 */
function timeline(b, from, to) {
  const out = [];
  const add = (at, kind, pushes) => pushes.forEach(({uid, msg}) => out.push({at, kind, uid, msg}));
  const drawAt = notify.drawTime(b);
  if (drawAt !== null && drawAt >= from.getTime() && notify.lineupNow({}, b, new Date(drawAt))) {
    add(new Date(drawAt), "lineup", notify.lineupPushes(b, "bk1", DAY));
  }
  const evening = il(2026, 12, 22, 20, 0).getTime(); // the game is on the 23rd
  for (let t = from.getTime(); t < to.getTime(); t += 15 * 60e3) {
    const at = new Date(t);
    const eight = new Intl.DateTimeFormat("en-GB", {timeZone: "Asia/Jerusalem", hour: "numeric", minute: "numeric", hourCycle: "h23"})
      .format(at) === "08:00";
    if (t === evening) add(at, "evening", notify.eveningPushes(b, "bk1", DAY));
    if (eight && notify.drawnLastNight(b, at) && notify.startsAt(b, at) > at) add(at, "lineup", notify.lineupPushes(b, "bk1", DAY));
    if (notify.dueSoon(b, at)) add(at, "soon", notify.soonPushes(b, "bk1"));
  }
  return out;
}

test("a whole game: at most one of each kind per person, nothing new at night but two hours before", () => {
  for (const drawnAt of [il(2026, 12, 22, 12, 0), il(2026, 12, 22, 23, 30), il(2026, 12, 23, 9, 0), null]) {
    for (const time of ["20:00 - 21:30", "07:30 - 09:00"]) {
      const b = drawn({time, drawnAt: drawnAt && drawnAt.getTime()});
      const pushes = timeline(b, NOW, il(2026, 12, 24, 0, 0));
      const seen = new Set();
      for (const p of pushes) {
        const key = `${p.kind} ${p.uid}`;
        assert.ok(!seen.has(key), `twice: ${key} (${time}, drawn ${drawnAt && drawnAt.toISOString()})`);
        seen.add(key);
        if (p.kind !== "soon") assert.ok(!notify.isQuiet(p.at), `${key} at ${p.at.toISOString()}`);
      }
      // y1 (coming) hears about the game; n1 (not coming) never does.
      assert.ok(pushes.some((p) => p.uid === "y1" && p.kind === "soon"));
      assert.ok(!pushes.some((p) => p.uid === "n1"));
    }
  }
});

test("a whole game: drawn at 23:30, the lineup comes at 08:00", () => {
  const b = drawn({drawnAt: il(2026, 12, 22, 23, 30).getTime()});
  const lineup = timeline(b, NOW, il(2026, 12, 24, 0, 0)).filter((p) => p.kind === "lineup");
  assert.strictEqual(lineup.length, 11);
  for (const p of lineup) assert.strictEqual(p.at.getTime(), il(2026, 12, 23, 8, 0).getTime());
});

// ---------- the lineup is the room's ----------

test("the same lineup as the match room (test/fixtures/lineup_cases.json)", () => {
  const file = path.join(__dirname, "..", "test", "fixtures", "lineup_cases.json");
  const cases = JSON.parse(fs.readFileSync(file, "utf8"));
  assert.ok(cases.length > 10);
  for (const c of cases) {
    const l = notify.lineupOf(c.booking);
    const got = {size: l.size, a: l.a, b: l.b, bench: l.bench, waiting: l.waiting,
      coming: l.coming, maybe: l.maybe, out: l.out, noAnswer: l.noAnswer, drawn: l.drawn};
    assert.deepStrictEqual(got, c.lineup, c.name);
  }
});

test("every push opens the game's room", () => {
  for (const pushes of [notify.lineupPushes(drawn(), "bk1", DAY), notify.eveningPushes(drawn(), "bk1", DAY), notify.soonPushes(drawn(), "bk1"), notify.mvpPushes(game(), "bk1")]) {
    for (const {msg} of pushes) assert.strictEqual(msg.link, LINK);
  }
  assert.strictEqual(notify.linkOf("a b"), "https://stadium-d5b5f.web.app/?join=a%20b");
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
