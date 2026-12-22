// Play with a friend. Each player who said "coming" may pick one friend from
// the coming list: bookings/{id}/picks/{uid} = {with, at}, read only by the
// player. The organizer's draw then runs here, the only place that sees all
// the picks:
//   1. pairs who picked each other go into the same team: each pair into a
//      random team with two free places, as many pairs as fit;
//   2. then one-sided picks, where the friend's team still has a free place
//      (chains too: a -> b -> c);
//   3. everyone else at random.
// Team sizes, the bench and the waiting list are exactly as in the app's own
// draw (drawTeams in lib/home/match_teams.dart), so a one-sided pick never
// makes the teams uneven.
// Picks that no longer make sense (the player or the friend left the game or
// isn't "coming") are ignored by the draw and deleted. The organizer sees only
// bookings/{id}.pairCount: how many pairs picked each other.
//
// The app asks for a draw by writing bookings/{id}.drawRequest = {id,
// teamSize, racket, at}. One transaction saves the teams, drawnAt (the lineup
// push goes by it) and takes the request off, so the trigger that follows our
// own write finds no request and doesn't draw again. An app without picks
// (older versions, or picking turned off) still draws on the phone.
//
// Pure logic first (teams.test.js); the Firestore part only through the [db]
// given, so picks.test.js runs the same code on the emulator.
const notify = require("./notify");

const A = "A";
const B = "B";
const C = "C";
const TEAMS = [A, B, C];
const SIZES = [5, 6, 7];

/** How many play in A and B and how many sit on the bench: teamTargets() in match_teams.dart. */
function teamTargets(players, size) {
  return players < size * 2
    ? {a: Math.floor((players + 1) / 2), b: Math.floor(players / 2), bench: 0}
    : {a: size, b: size, bench: players - size * 2};
}

function shuffle(list, rng) {
  const out = [...list];
  for (let i = out.length - 1; i > 0; i--) {
    const j = Math.floor(rng() * (i + 1));
    [out[i], out[j]] = [out[j], out[i]];
  }
  return out;
}

const oneOf = (list, rng) => list[Math.floor(rng() * list.length)];

/** Everyone coming, in sign-up order. */
const comingOf = (b) => notify.lineupOf(b || {}).coming;

/** The picks that count: someone coming picks someone else coming. {uid: friend}. */
function livePicks(b, picks) {
  const coming = new Set(comingOf(b));
  const out = {};
  for (const [uid, friend] of Object.entries(picks || {})) {
    if (typeof friend === "string" && friend !== uid && coming.has(uid) && coming.has(friend)) out[uid] = friend;
  }
  return out;
}

/** The pick docs that no longer make sense: to delete. */
const stalePicks = (b, picks) => {
  const live = livePicks(b, picks);
  return Object.keys(picks || {}).filter((uid) => !(uid in live));
};

/** Pairs who picked each other, [[x, y]] with x < y. */
function mutualPairs(picks) {
  const out = [];
  for (const [x, y] of Object.entries(picks)) if (picks[y] === x && x < y) out.push([x, y]);
  return out;
}

/** What the organizer sees: how many pairs picked each other. */
const pairCount = (b, picks) => mutualPairs(livePicks(b, picks)).length;

/**
 * The draw. [coming] in sign-up order: past three full teams the last to sign
 * up wait at the end of the bench, as in the app. [picks] {uid: friend}.
 * [rng] returns [0, 1), for tests. uid -> "A" | "B" | "C".
 */
function drawTeams(coming, size, picks = {}, rng = Math.random) {
  const pool = coming.slice(0, size * 3);
  const t = teamTargets(pool.length, size);
  const cap = {[A]: t.a, [B]: t.b, [C]: t.bench};
  const used = {[A]: 0, [B]: 0, [C]: 0};
  const team = {};
  const free = (k) => cap[k] - used[k];
  const put = (id, k) => {
    team[id] = k;
    used[k]++;
  };
  const roomFor = (n) => TEAMS.filter((k) => free(k) >= n);
  const inPool = new Set(pool);
  const live = {};
  for (const [x, y] of Object.entries(picks)) if (x !== y && inPool.has(x) && inPool.has(y)) live[x] = y;

  // 1. Pairs who picked each other. Room only shrinks: once no team has two
  //    free places, no later pair fits either.
  for (const [x, y] of shuffle(mutualPairs(live), rng)) {
    const room = roomFor(2);
    if (!room.length) break;
    const k = oneOf(room, rng);
    put(x, k);
    put(y, k);
  }
  // 2. One-sided picks. A pick with one of the two already placed goes first:
  //    the other joins them if that team has a free place. Only when there is
  //    none, the next pick starts a group of its own, in a team with room for
  //    both. So a chain grows from where it is (a -> b -> a pair).
  let pending = shuffle(Object.entries(live).filter(([x, y]) => live[y] !== x), rng);
  while (pending.length) {
    pending = pending.filter(([x, y]) => !(x in team && y in team));
    const attach = pending.findIndex(([x, y]) => (x in team) !== (y in team));
    if (attach >= 0) {
      const [x, y] = pending.splice(attach, 1)[0];
      const [placed, other] = x in team ? [x, y] : [y, x];
      if (free(team[placed]) >= 1) put(other, team[placed]);
      continue;
    }
    const [x, y] = pending.shift() || [];
    if (x === undefined) break;
    const room = roomFor(2);
    if (!room.length) continue;
    const k = oneOf(room, rng);
    put(x, k);
    put(y, k);
  }
  // 3. Everyone else, at random, into the places left.
  const places = shuffle(TEAMS.flatMap((k) => Array(free(k)).fill(k)), rng);
  shuffle(pool.filter((id) => !(id in team)), rng).forEach((id, i) => put(id, places[i]));
  for (const id of coming.slice(size * 3)) team[id] = C;
  return team;
}

/** The request's id, or null. */
const requestIdOf = (b) => (b && b.drawRequest && typeof b.drawRequest.id === "string" ? b.drawRequest.id : null);

/** The organizer asked for a draw in this update. */
const newRequest = (before, after) => requestIdOf(after) !== null && requestIdOf(after) !== requestIdOf(before);

/** Who was coming before this update and isn't now (left the game or changed their answer). */
function leftTheDraw(before, after) {
  const now = new Set(comingOf(after));
  return comingOf(before).filter((id) => !now.has(id));
}

/**
 * The teams for booking [b] as the request asks: {teams, teamSize}, or null
 * with fewer than two coming. Racket games: two sides, everyone plays, as in
 * the app. Picks only while picking is on.
 */
function drawFor(b, picks, request = {}, rng = Math.random) {
  const coming = comingOf(b);
  if (coming.length < 2) return null;
  const asked = Number(request.teamSize);
  const teamSize = SIZES.includes(asked) ? asked : notify.teamSizeOf(b);
  const size = request.racket === true ? Math.ceil(coming.length / 2) : teamSize;
  const use = b.pairsOff === true ? {} : livePicks(b, picks);
  return {teams: drawTeams(coming, size, use, rng), teamSize};
}

// ---------- Firestore ----------

const bookingRef = (db, id) => db.collection("bookings").doc(id);
const picksOf = (snap) => Object.fromEntries(snap.docs.map((d) => [d.id, d.get("with")]));

/**
 * Draws for request [requestId], once. A request already handled, or
 * replaced by a newer one, does nothing. True when it drew.
 */
function drawOnServer(db, bookingId, requestId, FieldValue, rng = Math.random) {
  const ref = bookingRef(db, bookingId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const b = snap.exists ? snap.data() : null;
    if (!b || requestIdOf(b) !== requestId) return false;
    const picks = picksOf(await tx.get(ref.collection("picks")));
    const drawn = drawFor(b, picks, b.drawRequest, rng);
    if (!drawn) {
      tx.update(ref, {drawRequest: FieldValue.delete()});
      return false;
    }
    tx.update(ref, {
      teams: drawn.teams,
      teamSize: drawn.teamSize,
      drawnAt: FieldValue.serverTimestamp(),
      drawRequest: FieldValue.delete(),
    });
    return true;
  });
}

/** Deletes the picks that no longer make sense (all of them for a booking that's gone). How many. */
async function cleanPicks(db, bookingId) {
  const ref = bookingRef(db, bookingId);
  const [snap, picks] = await Promise.all([ref.get(), ref.collection("picks").get()]);
  const stale = snap.exists ? new Set(stalePicks(snap.data(), picksOf(picks))) : null;
  const gone = picks.docs.filter((d) => stale === null || stale.has(d.id));
  await Promise.all(gone.map((d) => d.ref.delete()));
  return gone.length;
}

/** Saves the booking's pairCount when it changed. The count, or null for a booking that's gone. */
async function recountPairs(db, bookingId) {
  const ref = bookingRef(db, bookingId);
  const [snap, picks] = await Promise.all([ref.get(), ref.collection("picks").get()]);
  if (!snap.exists) return null;
  const n = pairCount(snap.data(), picksOf(picks));
  if (snap.data().pairCount !== n) await ref.update({pairCount: n});
  return n;
}

/**
 * The booking-update trigger: a new draw request, then the picks of anyone
 * who left the draw. Our own write (teams, drawnAt, the request taken off)
 * comes back here as an update without a new request: nothing to do.
 */
async function onBookingChange(db, bookingId, before, after, FieldValue, rng = Math.random) {
  let drew = false;
  if (newRequest(before, after)) drew = await drawOnServer(db, bookingId, requestIdOf(after), FieldValue, rng);
  if (leftTheDraw(before, after).length) await cleanPicks(db, bookingId);
  return drew;
}

/** The pick trigger: a pick that doesn't make sense is deleted, and the count follows. */
async function onPickChange(db, bookingId) {
  await cleanPicks(db, bookingId);
  return recountPairs(db, bookingId);
}

module.exports = {
  teamTargets, livePicks, stalePicks, mutualPairs, pairCount, drawTeams, drawFor,
  requestIdOf, newRequest, leftTheDraw,
  drawOnServer, cleanPicks, recountPairs, onBookingChange, onPickChange,
};
