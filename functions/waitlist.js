// The waiting list of a full game, on the server only (the rules let no app
// write it): bookings/{id}.waitIds (in sign-up order, at most 5), waitNames
// (uid -> name), waitOpen (uid -> true: asked through the open game) and
// full (no spot for anyone new, nor for a player who said "not coming" to
// take back; the rules read it). Players get on the list through joinGame
// (joins.js), the organizer's yes to a request (open_games.js) or
// joinWaitlist below.
//
// When a spot frees up (someone leaves, is taken out or says "not coming",
// from any app version: every booking write comes here), the first in line
// moves up in one transaction, never past the limit: into the game with no
// answer yet, and into the team with a gap once the teams are drawn.
// movedUp.{uid} {at, team, pushed} keeps it for the room ("עלה מההמתנה")
// and the push. Between 23:00 and 08:00 the push waits for the morning
// (waitPushDue, the 15-minute tick), unless the game starts within three
// hours. Tested on the emulator in waitlist.test.js; the decisions are in
// open_logic.js.
const o = require("./open_logic");
const {startsAt} = require("./notify");
const {Refused, caller} = require("./joins");

/** Marks a field to delete in a [plan]'s update. */
const DEL = Symbol("delete");
const stamp = (now) => new Date(o.ms(now));
const goodId = (s) => typeof s === "string" && s.length > 0 && s.length <= 128 && !s.includes("/");

/**
 * What the waiting list does to [b] now: {moves, update, next}. [quit]:
 * players who left the game in this write (an older app's "leave"): they
 * stop waiting too. [pushed]: the moves are pushed right away. update:
 * field paths -> values ([DEL]: delete), or null when nothing changes;
 * next: the booking after it.
 */
function plan(b, now, {quit = [], pushed = true} = {}) {
  const {moves, drop} = o.promotions(b, now);
  const waiting = (b.waitIds || []).map(String);
  const off = new Set([...drop, ...quit.map(String).filter((u) => waiting.includes(u)), ...moves.map((m) => m.uid)]);
  const update = {};
  const ids = o.idsOf(b);
  const players = [...(b.players || [])];
  const roster = {...(b.roster || {})};
  const attending = {...(b.attending || {})};
  const teams = {...(b.teams || {})};
  for (const m of moves) {
    if (!ids.includes(m.uid)) {
      ids.push(m.uid);
      players.push(m.name);
      roster[m.uid] = m.name;
      update[`roster.${m.uid}`] = m.name;
    }
    // "Not coming" before: no answer now; they have to say "coming".
    if (m.uid in attending) {
      delete attending[m.uid];
      update[`attending.${m.uid}`] = DEL;
    }
    if (m.team) {
      teams[m.uid] = m.team;
      update[`teams.${m.uid}`] = m.team;
    }
    if (m.open) update[`openJoined.${m.uid}`] = true;
    update[`movedUp.${m.uid}`] = {at: stamp(now), team: m.team || null, pushed};
  }
  if (moves.length) {
    update.playerIds = ids;
    update.players = players;
    if (!pushed) update.waitPushDue = true;
  }
  const waitIds = waiting.filter((u) => !off.has(u));
  if (off.size) {
    update.waitIds = waitIds;
    for (const u of off) {
      update[`waitNames.${u}`] = DEL;
      update[`waitOpen.${u}`] = DEL;
    }
  }
  const next = {...b, playerIds: ids, players, roster, attending, teams, waitIds};
  const full = o.noRoom(next);
  if ((b.full === true) !== full) update.full = full;
  return {moves, update: Object.keys(update).length ? update : null, next};
}

/** [plan]'s update for Firestore. */
const forFirestore = (update, FieldValue) =>
  Object.fromEntries(Object.entries(update).map(([k, v]) => [k, v === DEL ? FieldValue.delete() : v]));

/** "בהמתנה, מקום X" for a player who moved up but still waits past three teams, else 0. */
const pastTeamsPlace = (b, uid) => o.pastTeams(b).indexOf(uid) + 1;

/**
 * The pushes for [players] who moved up in [b], and one to its organizer
 * about [told] (all of them, unless given).
 */
async function sendMoves(b, bookingId, players, push, told = players) {
  for (const uid of players) {
    const m = (b.movedUp || {})[uid] || {};
    await push([uid], o.movedUpPush(b, bookingId, {team: m.team || null, place: pastTeamsPlace(b, uid)}));
  }
  const names = told.filter((u) => u !== b.userId).map((u) => (b.roster || {})[u] || "");
  if (names.length && b.userId && b.userId !== "manual") await push([b.userId], o.movedUpOrganizerPush(names, b, bookingId));
}

/**
 * Every booking write (index.js): players move up into spots that freed up,
 * waiting players who left the game stop waiting, and [full] follows.
 * Returns the ids that moved up.
 */
async function onBookingWaitlist(db, id, before, after, now, {push, FieldValue}) {
  if (!after) return [];
  const quit = before ? o.idsOf(before).filter((u) => !o.idsOf(after).includes(u)) : [];
  if (!plan(after, now, {quit}).update) return [];
  const ref = db.collection("bookings").doc(id);
  const result = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return null;
    const b = snap.data();
    const pushed = o.pushNow(b, now);
    const p = plan(b, now, {quit, pushed});
    if (!p.update) return null;
    tx.update(ref, forFirestore(p.update, FieldValue));
    return {...p, pushed, b};
  });
  if (!result || !result.moves.length) return [];
  const uids = result.moves.map((m) => m.uid);
  const at = stamp(now).toISOString();
  const b = result.b;
  await Promise.all(uids.map((uid) => db.collection("notifications").add({
    userId: uid, title: "התפנה מקום! נכנסת למשחק", body: `${b.stadiumName || ""} · ${b.date || ""} ${b.time || ""}. ענה "מגיע" בחדר המשחק.`,
    read: false, createdAt: at,
  }))).catch(() => {});
  const next = {...result.next, movedUp: {...(b.movedUp || {}), ...Object.fromEntries(result.moves.map((m) => [m.uid, {team: m.team || null}]))}};
  if (result.pushed) await sendMoves(next, id, uids, push);
  return uids;
}

/**
 * Every 15 minutes (index.js): moves up held back by the night are pushed
 * once it's morning, or earlier when the game is less than three hours
 * away. A player who answered meanwhile, left, or a game that started:
 * nothing to send.
 */
async function tick(db, now, {push}) {
  const due = await db.collection("bookings").where("waitPushDue", "==", true).get();
  let sent = 0;
  for (const d of due.docs) {
    const b = d.data();
    const start = startsAt(b, now);
    const started = start && o.ms(now) >= start.getTime();
    if (!started && !o.pushNow(b, now)) continue;
    const held = Object.entries(b.movedUp || {}).filter(([, m]) => m && m.pushed === false).map(([u]) => u);
    const update = {waitPushDue: false};
    for (const u of held) update[`movedUp.${u}.pushed`] = true;
    await d.ref.update(update);
    if (started) continue;
    // The organizer hears about everyone still in the game; the player only if they haven't answered yet.
    const inGame = held.filter((u) => o.idsOf(b).includes(u));
    const unanswered = inGame.filter((u) => !((b.attending || {})[u]));
    await sendMoves(b, d.id, unanswered, push, inGame);
    sent += unanswered.length;
  }
  return sent;
}

/**
 * A player in the game who said "not coming" wants to come back while the
 * game is full: they wait in line. {status: "waiting", place} (also when
 * they wait already), "room" (a spot is free: answer instead) or "in".
 */
async function joinWaitlist(db, auth, {bookingId} = {}, now, {FieldValue} = {}) {
  const who = caller(auth);
  if (!who.member) throw new Refused("guest");
  if (!goodId(bookingId)) throw new Refused("gone");
  const ref = db.collection("bookings").doc(bookingId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) throw new Refused("gone");
    const b = snap.data();
    if (!o.idsOf(b).includes(who.uid)) throw new Refused("not_in");
    const problem = o.waitProblem(b, who.uid, {now});
    if (problem === "waiting") return {status: "waiting", place: o.waitPlace(b, who.uid)};
    if (problem === "in" || problem === "room") return {status: problem};
    if (problem) throw new Refused(problem);
    const next = {...b, waitIds: [...(b.waitIds || []), who.uid]};
    tx.update(ref, {waitIds: FieldValue.arrayUnion(who.uid), [`waitNames.${who.uid}`]: String((b.roster || {})[who.uid] || "שחקן"),
      full: o.noRoom(next)});
    return {status: "waiting", place: o.waitPlace(next, who.uid)};
  });
}

/** The caller stops waiting for a spot in the game. */
async function leaveWaitlist(db, auth, {bookingId} = {}, now, {FieldValue} = {}) {
  const who = caller(auth);
  if (!goodId(bookingId)) throw new Refused("gone");
  const ref = db.collection("bookings").doc(bookingId);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) throw new Refused("gone");
    const b = snap.data();
    if (!(b.waitIds || []).includes(who.uid)) return;
    const next = {...b, waitIds: (b.waitIds || []).filter((u) => u !== who.uid)};
    tx.update(ref, {waitIds: FieldValue.arrayRemove(who.uid), [`waitNames.${who.uid}`]: FieldValue.delete(),
      [`waitOpen.${who.uid}`]: FieldValue.delete(), full: o.noRoom(next)});
  });
  return {status: "left"};
}

module.exports = {DEL, plan, forFirestore, onBookingWaitlist, tick, joinWaitlist, leaveWaitlist};
