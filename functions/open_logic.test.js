// Joins and open games, the decisions: tokens, codes and the limit on
// wrong tries, who may join or ask, when an open game closes, the numbers
// on a request card, the no-show ban and the day-before nudge. The cases in
// test/fixtures/open_games_cases.json are checked by the app's tests too.
// No emulator needed: node functions/open_logic.test.js
const assert = require("assert");
const path = require("path");
const fs = require("fs");
const o = require("./open_logic");
const {israelTime} = require("./notify");

const tests = [];
const test = (name, fn) => tests.push([name, fn]);

const MIN = 60e3;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
/** Noon in Israel on 24/12/2026 (Thursday). */
const NOW = israelTime(2026, 12, 24, 12, 0);
const at = (d, h, m = 0) => israelTime(2026, 12, d, h, m);

/** dana's game on 26/12 at 18:00: dana, avi and moshe are in. */
const game = (more = {}) => ({
  userId: "dana", userName: "Dana Levi", stadiumId: "s1", stadiumName: "Court 1", date: "26/12", time: "18:00 - 20:00",
  maxPlayers: 14, playerIds: ["dana", "avi", "moshe"], attending: {avi: "yes"}, joinToken: "A".repeat(22), ...more,
});
const opened = (more = {}) => game({openGame: {on: true, missing: 3, note: "Goalie"}, ...more});

const cases = JSON.parse(fs.readFileSync(path.join(__dirname, "..", "test", "fixtures", "open_games_cases.json"), "utf8"));

// ---------- the shared cases ----------

test("missing for two full teams (open_games_cases.json)", () => {
  assert.ok(cases.missing.length >= 8);
  for (const c of cases.missing) assert.strictEqual(o.missingForTwoTeams(c.booking, c.courtMax), c.missing, c.name);
});

test("the no-show ban (open_games_cases.json)", () => {
  for (const c of cases.bans) {
    const entries = c.entries.map((e) => ({gameAt: e.gameDay * DAY, markedAt: e.markedDay * DAY}));
    assert.strictEqual(o.noShowBanUntil(entries), c.untilDay === null ? null : c.untilDay * DAY, c.name);
  }
});

test("a request card's numbers (open_games_cases.json)", () => {
  for (const c of cases.stats) assert.deepStrictEqual(o.requestStats(c.uid, c.games, c.list), c.expect, c.name);
});

// ---------- dates without a year ----------

test("a game's year: from when it was booked, else within 180 days of now (both ways)", () => {
  const {startsAt} = require("./notify");
  const jan3 = israelTime(2027, 1, 3, 12, 0);
  // A December game seen in January: last month, not next December.
  assert.strictEqual(startsAt({date: "28/12", time: "18:00 - 20:00"}, jan3).getTime(), israelTime(2026, 12, 28, 18, 0).getTime());
  // A January game seen in December: next month.
  assert.strictEqual(startsAt({date: "2/1", time: "18:00 - 20:00"}, NOW).getTime(), israelTime(2027, 1, 2, 18, 0).getTime());
  // Booked on 20/12/2026: "28/12" is that December, "2/1" the January after, whenever we look.
  for (const [createdAt, date, want] of [
    ["2026-12-20T10:00:00.000", "28/12", israelTime(2026, 12, 28, 18, 0)],
    ["2026-12-20T10:00:00.000", "2/1", israelTime(2027, 1, 2, 18, 0)],
    [new Date(Date.UTC(2026, 11, 20, 10)), "2/1", israelTime(2027, 1, 2, 18, 0)],
  ]) {
    assert.strictEqual(startsAt({date, time: "18:00 - 20:00", createdAt}, israelTime(2027, 6, 1, 12, 0)).getTime(), want.getTime(), date);
  }
  // So a December game can still be marked "didn't come" in January.
  assert.strictEqual(o.joinProblem(game({date: "28/12"}), "rami", {now: jan3}), "past");
});

// ---------- the link's token and the code ----------

test("a token is 22 random characters and only the same one matches", () => {
  const seen = new Set();
  for (let i = 0; i < 200; i++) {
    const t = o.newToken();
    assert.match(t, /^[A-Za-z0-9_-]{22}$/);
    seen.add(t);
  }
  assert.strictEqual(seen.size, 200);
  const b = game({joinToken: "Abcdefghijklmnopqrstuv"});
  assert.ok(o.tokenMatches(b, "Abcdefghijklmnopqrstuv"));
  for (const bad of ["abcdefghijklmnopqrstuv", "Abcdefghijklmnopqrstu", "", null, undefined, 42]) assert.ok(!o.tokenMatches(b, bad));
  // A booking without a token (from before) can't be joined by any link.
  assert.ok(!o.tokenMatches(game({joinToken: undefined}), ""));
  assert.ok(!o.tokenMatches(game({joinToken: "short"}), "short"));
});

test("a new code is 4 digits and never one an upcoming game has", () => {
  const taken = new Set();
  for (let i = 0; i < 2000; i++) {
    const c = o.newCode(taken);
    assert.match(c, /^[1-9][0-9]{3}$/);
    assert.ok(!taken.has(c));
    taken.add(c);
  }
  // Nearly all taken: still finds the free ones, then gives up.
  const all = new Set(Array.from({length: 9000}, (_, i) => String(1000 + i)));
  all.delete("4821");
  assert.strictEqual(o.newCode(all, () => 0), "4821");
  all.add("4821");
  assert.strictEqual(o.newCode(all), null);
  assert.ok(o.isCode("4821") && !o.isCode("482") && !o.isCode("48211") && !o.isCode("48a1") && !o.isCode(null));
});

test("wrong codes: 5 in 15 minutes, then wait; 20 in a day, then wait longer", () => {
  const now = NOW.getTime();
  assert.strictEqual(o.codeWait([], now), null);
  const four = [1, 2, 3, 4].map((m) => now - m * MIN);
  assert.strictEqual(o.codeWait(four, now), null);
  const five = [...four, now - 5 * MIN];
  // The oldest of the five was 5 minutes ago: 10 minutes to wait.
  assert.strictEqual(o.codeWait(five, now), 10);
  assert.strictEqual(o.codeWait(five, now + 10 * MIN), null);
  // 20 spread over the day (one every 70 minutes) never hit the 15-minute limit but do hit the day's.
  const day = Array.from({length: 20}, (_, i) => now - (i + 1) * 70 * MIN);
  const wait = o.codeWait(day, now);
  // The oldest of the 20 was 23h20m ago: 40 minutes to wait.
  assert.strictEqual(wait, 40);
  // Only the last day is kept.
  assert.deepStrictEqual(o.withFail([now - DAY - 1, now - HOUR], now), [now - HOUR, now]);
});

// ---------- joining ----------

test("joining: in already, over, taken out / blocked / declined (one answer), full, guests", () => {
  const b = game();
  assert.strictEqual(o.joinProblem(b, "rami", {now: NOW}), null);
  assert.strictEqual(o.joinProblem(b, "avi", {now: NOW}), "in");
  assert.strictEqual(o.joinProblem(b, "dana", {now: NOW}), "in");
  assert.strictEqual(o.joinProblem(b, "rami", {now: NOW, member: false}), "guest");
  assert.strictEqual(o.joinProblem(null, "rami", {now: NOW}), "gone");
  assert.strictEqual(o.joinProblem(game({removedIds: ["rami"]}), "rami", {now: NOW}), "refused");
  assert.strictEqual(o.joinProblem(b, "rami", {now: NOW, blocked: true}), "refused");
  assert.strictEqual(o.joinProblem(b, "rami", {now: NOW, declined: true}), "refused");
  const full = game({maxPlayers: 3});
  assert.strictEqual(o.joinProblem(full, "rami", {now: NOW}), "full");
  // Older football bookings without a limit take 15.
  const old = game({maxPlayers: undefined, playerIds: Array.from({length: 15}, (_, i) => `p${i}`)});
  assert.strictEqual(o.joinProblem(old, "rami", {now: NOW}), "full");
  // Until the game ends, as the link always allowed (20:00 here).
  assert.strictEqual(o.joinProblem(b, "rami", {now: at(26, 19, 59)}), null);
  assert.strictEqual(o.joinProblem(b, "rami", {now: at(26, 20, 0)}), "past");
});

// ---------- opening and closing ----------

test("the organizer opens until two hours before, while there's room", () => {
  const b = game();
  assert.strictEqual(o.openProblem(b, "dana", NOW), null);
  assert.strictEqual(o.openProblem(b, "avi", NOW), "not_organizer");
  assert.strictEqual(o.openProblem(b, "dana", at(26, 15, 59)), null);
  assert.strictEqual(o.openProblem(b, "dana", at(26, 16, 0)), "too_late");
  assert.strictEqual(o.openProblem(game({maxPlayers: 3}), "dana", NOW), "full");
});

test("how many and the note: 1 to 10 and no more than the room left; the note short", () => {
  const b = game();
  assert.deepStrictEqual(o.openSettings(b, {missing: 3, note: "  שוער,   רמה  בינונית "}), {missing: 3, note: "שוער, רמה בינונית"});
  assert.deepStrictEqual(o.openSettings(b, {missing: 10, note: ""}), {missing: 10, note: ""});
  for (const bad of [0, -1, 11, "x", null, 2.6e9]) assert.strictEqual(o.openSettings(b, {missing: bad}), null, String(bad));
  assert.strictEqual(o.openSettings(game({maxPlayers: 5}), {missing: 3}), null); // 2 places left
  assert.deepStrictEqual(o.openSettings(game({maxPlayers: 5}), {missing: 2}), {missing: 2, note: ""});
  assert.strictEqual(o.openSettings(b, {missing: 2, note: "x".repeat(81)}), null);
});

test("an open game closes when full or two hours before", () => {
  assert.strictEqual(o.closeReason(game(), NOW), null); // not open
  assert.strictEqual(o.closeReason(opened(), NOW), null);
  assert.strictEqual(o.closeReason(opened(), at(26, 16, 0)), "time");
  assert.strictEqual(o.closeReason(opened({openGame: {on: true, missing: 0}}), NOW), "full");
  assert.strictEqual(o.closeReason(opened({maxPlayers: 3}), NOW), "full");
});

test("the public card: no phones, first name, open or closed", () => {
  const card = o.openCard(opened({phone: "0501234567"}), {city: "Haifa", venueName: "Sport Center", now: NOW});
  assert.strictEqual(card.organizerName, "Dana");
  assert.strictEqual(card.missing, 3);
  assert.strictEqual(card.note, "Goalie");
  assert.strictEqual(card.status, "open");
  assert.strictEqual(card.startAt.getTime(), at(26, 18).getTime());
  assert.ok(!JSON.stringify(card).includes("0501234567"));
  assert.ok(!("joinToken" in card) && !("bookingCode" in card));
  assert.strictEqual(o.openCard(game(), {now: NOW}).status, "closed");
});

// ---------- asking ----------

test("asking: guests, bans, closed games, own games, taken out, declined, pending", () => {
  const b = opened();
  const ok = {now: NOW, message: "שוער, משחק כל שבוע"};
  assert.strictEqual(o.requestProblem(b, "rami", ok), null);
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, member: false}), "guest");
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, banUntil: NOW.getTime() + HOUR}), "banned");
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, banUntil: NOW.getTime() - 1}), null);
  assert.strictEqual(o.requestProblem(game(), "rami", ok), "closed");
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, now: at(26, 16, 0)}), "closed");
  assert.strictEqual(o.requestProblem(b, "dana", ok), "in");
  assert.strictEqual(o.requestProblem(b, "avi", ok), "in");
  assert.strictEqual(o.requestProblem(opened({removedIds: ["rami"]}), "rami", ok), "refused");
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, blocked: true}), "refused");
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, request: {status: "declined"}}), "declined");
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, request: {status: "pending"}}), "pending");
  // Cancelled or expired before: may ask again.
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, request: {status: "cancelled"}}), null);
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, request: {status: "expired"}}), null);
});

test("at most 3 open requests; none for a game at the same time as another of yours", () => {
  const b = opened();
  const ok = {now: NOW, message: "שוער, משחק כל שבוע"};
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, openRequests: 2}), null);
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, openRequests: 3}), "too_many");
  const same = {date: "26/12", time: "19:00 - 21:00"};
  const before = {date: "26/12", time: "16:00 - 18:00"};
  const other = {date: "27/12", time: "18:00 - 20:00"};
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, mine: [same]}), "overlap");
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, mine: [before, other]}), null);
  // Past midnight: 23:00 - 01:00 on 25/12 doesn't touch 26/12 18:00.
  assert.strictEqual(o.requestProblem(b, "rami", {...ok, mine: [{date: "25/12", time: "23:00 - 01:00"}]}), null);
});

test("the message: required, 5 to 200 characters after trimming", () => {
  const b = opened();
  for (const bad of ["", "   ", "abcd", "  ab  c ", "x".repeat(201)]) {
    assert.strictEqual(o.requestProblem(b, "rami", {now: NOW, message: bad}), "message", JSON.stringify(bad));
  }
  assert.strictEqual(o.requestProblem(b, "rami", {now: NOW, message: "אני שוער"}), null);
  assert.strictEqual(o.cleanMessage("  אני   שוער \n משחק "), "אני שוער משחק");
});

// ---------- bans ----------

test("the ban in force: the later of no-shows and the owner's suspension", () => {
  const now = 200 * DAY;
  const marks = [{gameAt: 190 * DAY, markedAt: 190 * DAY}, {gameAt: 195 * DAY, markedAt: 196 * DAY}]; // until day 210
  assert.deepStrictEqual(o.banOf({openNoShows: marks}, now), {until: 210 * DAY, reason: "no_shows"});
  assert.deepStrictEqual(o.banOf({openNoShows: marks, openSuspendedUntil: 220 * DAY}, now), {until: 220 * DAY, reason: "report"});
  assert.deepStrictEqual(o.banOf({openNoShows: marks, openSuspendedUntil: 205 * DAY}, now), {until: 210 * DAY, reason: "no_shows"});
  assert.deepStrictEqual(o.banOf({openNoShows: marks}, 211 * DAY), {until: null, reason: null});
  assert.deepStrictEqual(o.banOf({}, now), {until: null, reason: null});
});

// ---------- the day before ----------

test("the nudge: the day before from noon, not at night, once, not open, not full, missing players", () => {
  const b = game({date: "25/12"}); // tomorrow at 18:00, 3 on the list of 14: 7 missing
  assert.ok(o.nudgeDue(b, NOW));
  assert.ok(!o.nudgeDue(b, at(24, 11, 45)), "before noon");
  assert.ok(o.nudgeDue(b, at(24, 22, 45)), "late evening");
  assert.ok(!o.nudgeDue(b, at(24, 23, 0)), "night");
  assert.ok(!o.nudgeDue(game({date: "26/12"}), NOW), "two days away");
  assert.ok(!o.nudgeDue(game({date: "24/12"}), NOW), "today");
  assert.ok(!o.nudgeDue({...b, openNudgeSent: true}, NOW), "once");
  assert.ok(!o.nudgeDue({...b, openGame: {on: true, missing: 2}}, NOW), "already open");
  assert.ok(!o.nudgeDue({...b, isDemo: true}, NOW));
  assert.ok(!o.nudgeDue({...b, userId: "manual"}, NOW), "a court's walk-in");
  assert.ok(!o.nudgeDue({...b, maxPlayers: 3}, NOW), "full");
  const ten = Array.from({length: 10}, (_, i) => `p${i}`);
  assert.ok(!o.nudgeDue({...b, playerIds: ten}, NOW), "two teams there");
  // Opened once and closed again: the organizer knows the switch, no nudge.
  assert.ok(!o.nudgeDue({...b, openGame: {on: false, missing: 2}}, NOW), "opened before");
});

test("the nudge reads as asked, one player or more, and opens the switch", () => {
  const b = game({date: "25/12"});
  const p = o.nudgePush(b, "g1");
  assert.strictEqual(p.title, "חסרים 7 שחקנים למחר · לפתוח את המשחק לשחקנים נוספים?");
  assert.strictEqual(p.link, "https://stadium-d5b5f.web.app/?join=g1&focus=open");
  const nine = Array.from({length: 9}, (_, i) => `p${i}`);
  assert.strictEqual(o.nudgePush({...b, playerIds: nine}, "g1").title, "חסר שחקן אחד למחר · לפתוח את המשחק לשחקנים נוספים?");
});

test("the other pushes: who wants in, approved, declined (politely), closed, report", () => {
  const b = opened();
  assert.strictEqual(o.requestPush("Rami Cohen", b, "g1").title, "Rami רוצה להצטרף");
  assert.strictEqual(o.requestPush("Rami", b, "g1").link, "https://stadium-d5b5f.web.app/?join=g1&focus=requests");
  assert.strictEqual(o.approvedPush(b, "g1").title, "אושרת למשחק");
  assert.ok(o.approvedPush(b, "g1").body.includes("מגיע"));
  assert.ok(!/נדחית|דחה/.test(o.declinedPush(b, "g1").title + o.declinedPush(b, "g1").body));
  assert.ok(o.expiredPush(b, "g1").title.includes("נסגר"));
  assert.strictEqual(o.reportPush({targetName: "Rami Cohen", reason: "abuse", text: "x", targetUid: "rami"}).title, "דיווח חדש על Rami");
});

test("every reason the server refuses with has its own text in the app", () => {
  const read = (...p) => fs.readFileSync(path.join(__dirname, ...p), "utf8");
  const server = ["joins.js", "open_games.js", "open_logic.js"].map((f) => read(f)).join("\n");
  const sent = new Set([...server.matchAll(/Refused\("([a-z_]+)"/g)].map((m) => m[1]));
  // openProblem / requestProblem / joinProblem / closeReason answers reach the app the same way.
  for (const m of read("open_logic.js").matchAll(/return "([a-z_]+)";/g)) sent.add(m[1]);
  const app = read("..", "lib", "games", "open_games.dart");
  const texts = app.slice(app.indexOf("String openProblemText"), app.indexOf("// ---------- the request card"));
  assert.ok(sent.size > 20, `found ${sent.size} reasons`);
  for (const r of sent) assert.ok(texts.includes(`'${r}'`), `no text in openProblemText for "${r}"`);
});

// ---------- the waiting list ----------

/** A full game of 6 (max 6): dana, avi, moshe, rami, tal, ziv, all coming. */
const full = (more = {}) => game({
  maxPlayers: 6, playerIds: ["dana", "avi", "moshe", "rami", "tal", "ziv"],
  attending: {dana: "yes", avi: "yes", moshe: "yes", rami: "yes", tal: "yes", ziv: "yes"}, ...more,
});

test('"not coming" frees the spot; whoever waits comes before a new player', () => {
  assert.strictEqual(o.roomLeft(full()), 0);
  assert.strictEqual(o.joinProblem(full(), "noa", {now: NOW}), "full");
  const out = full({attending: {...full().attending, ziv: "no"}});
  assert.strictEqual(o.roomLeft(out), 1, "ziv said no: one spot");
  assert.strictEqual(o.joinProblem(out, "noa", {now: NOW}), null);
  // Someone waits: the spot is theirs, not the new player's.
  const waiting = {...out, waitIds: ["lea"]};
  assert.strictEqual(o.freeSpots(waiting), 0);
  assert.strictEqual(o.joinProblem(waiting, "noa", {now: NOW}), "full");
  assert.strictEqual(o.noRoom(waiting), true);
  assert.strictEqual(o.noRoom(out), false);
  // A waiting id that is on the list already doesn't count.
  assert.deepStrictEqual(o.waitingOf({...full(), waitIds: ["avi", "lea", "lea"]}), ["lea"]);
});

test("who can wait: at most 5, not on the list, not taken out, not once it started", () => {
  const b = full({waitIds: ["w1", "w2"]});
  assert.strictEqual(o.waitProblem(b, "noa", {now: NOW}), null);
  assert.strictEqual(o.waitProblem(b, "w1", {now: NOW}), "waiting");
  assert.strictEqual(o.waitProblem(b, "avi", {now: NOW}), "in");
  assert.strictEqual(o.waitProblem(b, "dana", {now: NOW}), "in");
  assert.strictEqual(o.waitProblem(b, "noa", {now: NOW, member: false}), "guest");
  assert.strictEqual(o.waitProblem(b, "noa", {now: NOW, blocked: true}), "refused");
  assert.strictEqual(o.waitProblem({...b, removedIds: ["noa"]}, "noa", {now: NOW}), "refused");
  assert.strictEqual(o.waitProblem(b, "noa", {now: at(26, 18, 5)}), "started");
  assert.strictEqual(o.waitProblem(null, "noa", {now: NOW}), "gone");
  assert.strictEqual(o.waitProblem(full({waitIds: ["w1", "w2", "w3", "w4", "w5"]}), "noa", {now: NOW}), "wait_full");
  // Not full: join instead.
  assert.strictEqual(o.waitProblem(game(), "noa", {now: NOW}), "room");
  // Said "not coming" in a full game: they wait to come back.
  const back = full({attending: {...full().attending, ziv: "no"}, waitIds: ["w1"]});
  assert.strictEqual(o.waitProblem(back, "ziv", {now: NOW}), null);
  assert.strictEqual(o.WAIT_MAX, 5);
});

test('"בהמתנה, מקום X": past three teams first, then the waiting list', () => {
  // 17 coming in fives (max 18), not drawn: the last two past three teams.
  const ids = Array.from({length: 18}, (_, i) => `p${i}`);
  const b = game({maxPlayers: 18, teamSize: 5, playerIds: ids, attending: Object.fromEntries(ids.slice(0, 17).map((id) => [id, "yes"])),
    waitIds: ["w1", "w2"]});
  assert.deepStrictEqual(o.pastTeams(b), ["p15", "p16"]);
  assert.deepStrictEqual(o.waitingLine(b), ["p15", "p16", "w1", "w2"]);
  assert.strictEqual(o.waitPlace(b, "w1"), 3);
  assert.strictEqual(o.waitPlace(b, "p16"), 2);
  assert.strictEqual(o.waitPlace(b, "p0"), 0);
  // Racket games: everyone plays.
  assert.deepStrictEqual(o.pastTeams({...b, sport: "padel"}), []);
});

test("moving up: first in line first, never past the limit, nothing once it started", () => {
  const b = full({attending: {...full().attending, ziv: "no", tal: "no"}, waitIds: ["w1", "w2", "w3"],
    waitNames: {w1: "Lea", w2: "Noa", w3: "Gal"}, waitOpen: {w2: true}});
  const {moves, drop} = o.promotions(b, NOW);
  assert.deepStrictEqual(moves, [{uid: "w1", name: "Lea", team: null, open: false}, {uid: "w2", name: "Noa", team: null, open: true}]);
  assert.deepStrictEqual(drop, []);
  assert.deepStrictEqual(o.promotions(full({waitIds: ["w1"]}), NOW).moves, [], "full: nobody moves");
  assert.deepStrictEqual(o.promotions(b, at(26, 18, 0)).moves, [], "the game started");
  // On the list already, or taken out: off the waiting list.
  const p = o.promotions(full({waitIds: ["avi", "x"], removedIds: ["x"]}), NOW);
  assert.deepStrictEqual(p, {moves: [], drop: ["avi", "x"]});
  // A player who said "not coming" and waits comes back.
  const back = o.promotions(full({attending: {...full().attending, ziv: "no", tal: "no"}, waitIds: ["ziv"]}), NOW);
  assert.deepStrictEqual(back.moves.map((m) => m.uid), ["ziv"]);
});

test("moving up once the teams are drawn: the team with the gap (A, then B, else the bench)", () => {
  // Fives: A dana avi moshe rami tal, B five more, max 12. tal says no: A has a gap.
  const ids = ["dana", "avi", "moshe", "rami", "tal", "b1", "b2", "b3", "b4", "b5", "c1", "c2"];
  const teams = Object.fromEntries(ids.map((id, i) => [id, i < 5 ? "A" : i < 10 ? "B" : "C"]));
  const att = Object.fromEntries(ids.map((id) => [id, "yes"]));
  const b = game({maxPlayers: 12, teamSize: 5, playerIds: ids, teams, attending: {...att, tal: "no", b5: "no"}, waitIds: ["w1", "w2"]});
  assert.deepStrictEqual(o.promotions(b, NOW).moves.map((m) => [m.uid, m.team]), [["w1", "A"], ["w2", "B"]]);
  const c = game({maxPlayers: 12, teamSize: 5, playerIds: ids, teams, attending: {...att, c2: "no"}, waitIds: ["w1"]});
  assert.deepStrictEqual(o.promotions(c, NOW).moves.map((m) => [m.uid, m.team]), [["w1", "C"]]);
});

test("the pushes of a move up: when (night, unless within three hours) and what they say", () => {
  assert.strictEqual(o.pushNow(game(), NOW), true);
  assert.strictEqual(o.pushNow(game(), at(25, 23, 30)), false, "night, the game is tomorrow evening");
  assert.strictEqual(o.pushNow(game({date: "25/12", time: "01:00 - 02:00"}), at(24, 23, 30)), true, "night, starts in 1.5 hours");
  assert.strictEqual(o.pushNow(game({date: "25/12", time: "08:00 - 09:00"}), at(25, 4, 0)), false, "night, four hours before");
  assert.strictEqual(o.pushNow(game({date: "25/12", time: "08:00 - 09:00"}), at(25, 5, 0)), true, "three hours before");
  const p = o.movedUpPush(game(), "g1", {team: "B"});
  assert.strictEqual(p.title, "🎉 התפנה מקום! נכנסת למשחק");
  assert.ok(p.body.includes("נכנסת לקבוצה ב׳"), p.body);
  assert.ok(p.body.includes('ענה "מגיע"'), p.body);
  assert.strictEqual(p.link, "https://stadium-d5b5f.web.app/?join=g1");
  assert.ok(!o.movedUpPush(game(), "g1").body.includes("קבוצה"), "not drawn: no team");
  assert.ok(o.movedUpPush(game(), "g1", {team: "C", place: 2}).body.includes("בהמתנה, מקום 2"));
  assert.strictEqual(o.movedUpOrganizerPush(["Lea Cohen"], game(), "g1").title, "Lea עלה מרשימת ההמתנה");
  assert.strictEqual(o.movedUpOrganizerPush(["Lea Cohen", "Noa"], game(), "g1").title, "Lea, Noa עלו מרשימת ההמתנה");
  assert.strictEqual(o.waitApprovedPush(game(), "g1", 3).title, "אושרת · בהמתנה, מקום 3");
});

test("an open game that filled up keeps its requests until two hours before; the card leaves Discover", () => {
  const filled = game({openGame: {on: false, missing: 1, closedBy: "full", keepRequests: true}});
  assert.strictEqual(o.takesRequests(filled), true);
  assert.strictEqual(o.requestsOpen(filled, NOW), true);
  assert.strictEqual(o.requestsOpen(filled, at(26, 16, 30)), false, "two hours before");
  assert.strictEqual(o.openCard(filled, {now: NOW}).status, "full");
  assert.strictEqual(o.openCard(filled, {now: at(26, 16, 30)}).status, "closed");
  // Found the missing players (not full), or closed by the organizer: the requests go.
  assert.strictEqual(o.takesRequests(game({openGame: {on: false, closedBy: "full", keepRequests: false}})), false);
  assert.strictEqual(o.takesRequests(game({openGame: {on: false, closedBy: "organizer", keepRequests: true}})), false);
  assert.strictEqual(o.requestsOpen(opened(), NOW), true);
  // The card counts who holds a spot.
  assert.strictEqual(o.openCard(opened({attending: {avi: "no"}}), {now: NOW}).players, 2);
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
