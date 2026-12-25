// Joins and open games: the decisions, without Firestore (tested in
// open_logic.test.js; the Dart twin is lib/games/open_games.dart, and
// both are checked against test/fixtures/open_games_cases.json).
//
//   joins      every way into a game goes through the server (joins.js):
//              the link's secret token, or the 4-digit code with a limit on
//              wrong tries. A booking id alone is never enough.
//   open game  a group missing players opens its game to others; players
//              ask, the organizer says yes or no (open_games.js).
const crypto = require("crypto");
const {startsAt, teamSizeOf, isQuiet, israelParts} = require("./notify");
const {timesOverlap, APP_URL} = require("./mail");

const YES = "yes";
const NO = "no";
const MIN = 60e3;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;

// ---------- limits (the same numbers in lib/games/open_games.dart) ----------
const OPEN_MISSING_MAX = 10;
const OPEN_NOTE_MAX = 80;
const MESSAGE_MIN = 5;
const MESSAGE_MAX = 200;
const OPEN_REQUESTS_MAX = 3;
/** An open game closes this long before it starts. */
const CLOSES_BEFORE = 2 * HOUR;
/** Discover looks this many days ahead. */
const DISCOVER_DAYS = 7;
/** Two "didn't come" marks from open games within 30 days: no requests for 14 days. */
const NO_SHOW_WINDOW = 30 * DAY;
const NO_SHOW_COUNT = 2;
const NO_SHOW_BAN = 14 * DAY;
/** The owner's suspension after a report. */
const SUSPEND = 30 * DAY;
/** Wrong codes an account may try: 5 in 15 minutes, 20 in a day. */
const CODE_TRIES = [{count: 5, window: 15 * MIN}, {count: 20, window: DAY}];
/** The day-before nudge goes out from noon (and never at night). */
const NUDGE_FROM_HOUR = 12;
/** Older football bookings without a limit take 15, as joining always allowed. */
const DEFAULT_MAX = 15;

const ms = (t) => {
  if (t == null) return null;
  if (typeof t === "number") return t;
  if (t instanceof Date) return t.getTime();
  if (typeof t.toMillis === "function") return t.toMillis();
  if (typeof t._seconds === "number") return t._seconds * 1000 + Math.floor((t._nanoseconds || 0) / 1e6);
  if (typeof t === "string") return Date.parse(t) || null;
  return null;
};

// ---------- the booking ----------
const isRacket = (b) => /^(padel|tennis)$/i.test(String(b.sport || ""));
const maxOf = (b, courtMax = DEFAULT_MAX) => (typeof b.maxPlayers === "number" ? b.maxPlayers : courtMax);

/** Everyone on the list, in sign-up order. */
function idsOf(b) {
  const out = [];
  for (const id of b.playerIds || []) {
    const s = String(id);
    if (s && !out.includes(s)) out.push(s);
  }
  return out;
}

/** On the list and hasn't said "not coming". */
const onList = (b) => idsOf(b).filter((id) => (b.attending || {})[id] !== NO);

/** When it ends: the start plus its length (two hours when it has none). */
function endsAt(b, now) {
  const start = startsAt(b, now);
  if (!start) return null;
  return new Date(start.getTime() + (Number(b.durationMinutes) || 120) * MIN);
}

/**
 * Players missing for two full teams of the chosen size (a racket game: its
 * own number, 2 or 4), counting everyone on the list who hasn't said no.
 * Never more than the game's limit allows.
 */
function missingForTwoTeams(b, courtMax = DEFAULT_MAX) {
  const max = maxOf(b, courtMax);
  const need = isRacket(b) ? max : Math.min(2 * teamSizeOf(b, courtMax), max);
  return Math.max(0, need - onList(b).length);
}

/** Room left on the list. */
const roomLeft = (b, courtMax = DEFAULT_MAX) => Math.max(0, maxOf(b, courtMax) - idsOf(b).length);

// ---------- the link's secret and the code ----------
/** 16 random bytes, base64url: 22 characters. */
const newToken = () => crypto.randomBytes(16).toString("base64url");

/** The token in a link matches the booking's (in constant time). */
function tokenMatches(b, token) {
  const want = String((b && b.joinToken) || "");
  const got = String(token || "");
  if (want.length < 20 || got.length !== want.length) return false;
  return crypto.timingSafeEqual(Buffer.from(want), Buffer.from(got));
}

/** A 4-digit code no other upcoming game has. [rand] for tests. */
function newCode(taken, rand = Math.random) {
  const used = new Set([...taken].map(String));
  for (let i = 0; i < 200; i++) {
    const code = String(1000 + Math.floor(rand() * 9000));
    if (!used.has(code)) return code;
  }
  for (let n = 1000; n <= 9999; n++) if (!used.has(String(n))) return String(n);
  return null;
}

const isCode = (code) => /^[0-9]{4}$/.test(String(code || ""));

/**
 * Wrong tries in the last day ([fails]: times in ms) -> null when another
 * try is allowed, else the minutes to wait.
 */
function codeWait(fails, now) {
  const t = ms(now);
  let wait = 0;
  for (const {count, window} of CODE_TRIES) {
    const recent = (fails || []).map(ms).filter((f) => f !== null && t - f < window).sort((a, b) => a - b);
    if (recent.length >= count) wait = Math.max(wait, recent[recent.length - count] + window - t);
  }
  return wait > 0 ? Math.ceil(wait / MIN) : null;
}

/** The wrong tries worth keeping (the last day), with one more at [now]. */
const withFail = (fails, now) => [...(fails || []).map(ms).filter((f) => f !== null && ms(now) - f < DAY), ms(now)];

// ---------- joining (a link or a code) ----------
/**
 * Why [uid] can't join [b] now, or null. [blocked]: the organizer blocked
 * them. [declined]: the organizer said no to their request for this game.
 * Taken out, blocked and declined all read the same to the player.
 */
function joinProblem(b, uid, {now, member = true, blocked = false, declined = false, courtMax = DEFAULT_MAX} = {}) {
  if (!member) return "guest";
  if (!b) return "gone";
  if (b.userId === uid || idsOf(b).includes(uid)) return "in";
  const end = endsAt(b, now);
  if (end && ms(now) >= end.getTime()) return "past";
  if ((b.removedIds || []).includes(uid) || blocked || declined) return "refused";
  const max = typeof b.maxPlayers === "number" ? b.maxPlayers : DEFAULT_MAX;
  if (idsOf(b).length >= max) return "full";
  return null;
}

// ---------- the open game ----------
const openOn = (b) => !!(b && b.openGame && b.openGame.on === true);

/** Why the organizer can't open [b] now, or null. */
function openProblem(b, uid, now, courtMax = DEFAULT_MAX) {
  if (!b || b.userId !== uid) return "not_organizer";
  const start = startsAt(b, now);
  if (!start || start.getTime() - ms(now) <= CLOSES_BEFORE) return "too_late";
  if (roomLeft(b, courtMax) <= 0) return "full";
  return null;
}

/** The organizer's numbers, cleaned: missing 1..10 (and the room left), the note trimmed. */
function openSettings(b, {missing, note}, courtMax = DEFAULT_MAX) {
  const n = Math.round(Number(missing));
  const most = Math.min(OPEN_MISSING_MAX, roomLeft(b, courtMax));
  if (!Number.isFinite(n) || n < 1 || n > most) return null;
  const text = String(note || "").replace(/\s+/g, " ").trim();
  if (text.length > OPEN_NOTE_MAX) return null;
  return {missing: n, note: text};
}

/** Why an open game closes now, or null: full, two hours before, or over. */
function closeReason(b, now, courtMax = DEFAULT_MAX) {
  if (!openOn(b)) return null;
  const start = startsAt(b, now);
  if (!start || start.getTime() - ms(now) <= CLOSES_BEFORE) return "time";
  if ((Number(b.openGame.missing) || 0) <= 0 || roomLeft(b, courtMax) <= 0) return "full";
  return null;
}

const first = (n) => String(n || "").trim().split(/\s+/)[0] || "";

/** The public card (open_games/{bookingId}): no phones, the organizer's first name. */
function openCard(b, {city = "", venueName = "", now}) {
  const start = startsAt(b, now);
  return {
    stadiumId: b.stadiumId || "",
    stadiumName: b.stadiumName || "",
    venueName,
    city,
    sport: b.sport || "football",
    date: b.date || "",
    time: b.time || "",
    startAt: start,
    missing: Number((b.openGame || {}).missing) || 0,
    note: String((b.openGame || {}).note || ""),
    organizerId: b.userId || "",
    organizerName: first(b.userName),
    players: idsOf(b).length,
    maxPlayers: maxOf(b),
    status: openOn(b) ? "open" : "closed",
  };
}

// ---------- asking to join ----------
const cleanMessage = (m) => String(m || "").replace(/\s+/g, " ").trim();
const messageOk = (m) => cleanMessage(m).length >= MESSAGE_MIN && cleanMessage(m).length <= MESSAGE_MAX;

/** The time of [b] as [start, end] in ms, for overlaps across days. */
function span(b, now) {
  const start = startsAt(b, now);
  const end = endsAt(b, now);
  return start && end ? [start.getTime(), end.getTime()] : null;
}

/** Two games on the same day whose times overlap. */
function overlaps(x, y, now) {
  const a = span(x, now);
  const c = span(y, now);
  if (a && c) return a[0] < c[1] && c[0] < a[1];
  return String(x.date) === String(y.date) && timesOverlap(x.time, y.time);
}

/**
 * Why [uid] can't ask to join [b], or null. [mine]: their upcoming games
 * and the games of their open requests. [request]: their earlier request
 * for this game. [banUntil]: ms.
 */
function requestProblem(b, uid, {now, member = true, banUntil = null, blocked = false, request = null,
  openRequests = 0, mine = [], message = ""} = {}) {
  if (!member) return "guest";
  if (banUntil && ms(banUntil) > ms(now)) return "banned";
  if (!b || closeReason(b, now) !== null || !openOn(b)) return "closed";
  if (b.userId === uid || idsOf(b).includes(uid)) return "in";
  if ((b.removedIds || []).includes(uid) || blocked) return "refused";
  if (request && request.status === "declined") return "declined";
  if (request && request.status === "pending") return "pending";
  if (openRequests >= OPEN_REQUESTS_MAX) return "too_many";
  if (mine.some((g) => overlaps(g, b, now))) return "overlap";
  if (!messageOk(message)) return "message";
  return null;
}

// ---------- the request card's numbers ----------
const missedBy = (b, uid) => (b.noShow === true && b.userId === uid) || (b.missed || {})[uid] === true;
const wasThere = (b, uid) => idsOf(b).includes(uid) && (b.attending || {})[uid] !== NO && !missedBy(b, uid);

/**
 * What the organizer sees on a request, from [uid]'s finished games
 * ([games]) and the players on the open game's list ([list]: uid -> name).
 * Same counting as playerStats() in lib/home/player_stats.dart.
 */
function requestStats(uid, games, list = {}) {
  let played = 0;
  let promised = 0;
  let came = 0;
  let noShows = 0;
  const met = new Set();
  for (const b of games) {
    if (!idsOf(b).includes(uid)) continue;
    const answer = (b.attending || {})[uid];
    const missed = missedBy(b, uid);
    if (missed) noShows++;
    if (missed || answer === YES) promised++;
    if (!missed && answer === YES) came++;
    if (missed || answer === NO) continue;
    played++;
    for (const id of Object.keys(list)) if (id !== uid && wasThere(b, id)) met.add(id);
  }
  const names = [...met].map((id) => first(list[id])).filter(Boolean);
  return {games: played, promised, came, noShows, playedWith: met.size, playedWithNames: names.slice(0, 3)};
}

// ---------- no-shows and bans ----------
/**
 * The day [entries] ({gameAt, markedAt} in ms, open-game marks only) keep
 * the player from asking: two games within 30 days, 14 days from the mark
 * that made it two. Null when there's no ban.
 */
function noShowBanUntil(entries) {
  const list = (entries || []).map((e) => ({gameAt: ms(e.gameAt), markedAt: ms(e.markedAt)}))
    .filter((e) => e.gameAt !== null && e.markedAt !== null).sort((a, b) => a.gameAt - b.gameAt);
  let until = null;
  for (let i = NO_SHOW_COUNT - 1; i < list.length; i++) {
    const group = list.slice(i - NO_SHOW_COUNT + 1, i + 1);
    if (group[group.length - 1].gameAt - group[0].gameAt > NO_SHOW_WINDOW) continue;
    const end = Math.max(...group.map((e) => e.markedAt)) + NO_SHOW_BAN;
    until = until === null ? end : Math.max(until, end);
  }
  return until;
}

/** The ban in force: the later of the no-show ban and the owner's suspension. */
function banOf({openNoShows, openSuspendedUntil}, now) {
  const fromMarks = noShowBanUntil(openNoShows);
  const suspended = ms(openSuspendedUntil);
  const cands = [[fromMarks, "no_shows"], [suspended, "report"]].filter(([t]) => t !== null && t > ms(now));
  if (!cands.length) return {until: null, reason: null};
  cands.sort((a, b) => b[0] - a[0]);
  return {until: cands[0][0], reason: cands[0][1]};
}

// ---------- the day before ----------
/**
 * The organizer's "missing players tomorrow" push is due in the run at
 * [now]: the game is tomorrow in Israel, it's noon or later and not night,
 * the game was never opened nor nudged, and two full teams aren't there.
 */
function nudgeDue(b, now, courtMax = DEFAULT_MAX) {
  if (!b || b.openNudgeSent === true || b.openGame || b.isDemo === true) return false;
  if (!b.userId || b.userId === "manual") return false;
  if (isQuiet(now) || israelParts(now).hour < NUDGE_FROM_HOUR) return false;
  const start = startsAt(b, now);
  if (!start) return false;
  const today = israelParts(now);
  const day = israelParts(start);
  const tomorrow = new Date(Date.UTC(today.y, today.m - 1, today.d + 1));
  if (day.y !== tomorrow.getUTCFullYear() || day.m !== tomorrow.getUTCMonth() + 1 || day.d !== tomorrow.getUTCDate()) return false;
  if (roomLeft(b, courtMax) <= 0) return false;
  return missingForTwoTeams(b, courtMax) > 0;
}

// ---------- the pushes ----------
const where = (b) => `${b.stadiumName || ""} · ${b.date || ""} ${b.time || ""}`.trim();
/** The game's room; [focus]: "open" (the switch) or "requests" (the cards). */
const roomLink = (bookingId, focus) =>
  `${APP_URL}/?join=${encodeURIComponent(bookingId)}${focus ? `&focus=${focus}` : ""}`;

/** "חסרים 3 שחקנים למחר · לפתוח את המשחק לשחקנים נוספים?" */
function nudgePush(b, bookingId, courtMax = DEFAULT_MAX) {
  const n = missingForTwoTeams(b, courtMax);
  const missing = n === 1 ? "חסר שחקן אחד למחר" : `חסרים ${n} שחקנים למחר`;
  return {title: `${missing} · לפתוח את המשחק לשחקנים נוספים?`, body: where(b),
    tag: `open-nudge-${bookingId}`, link: roomLink(bookingId, "open")};
}

const requestPush = (name, b, bookingId) => ({
  title: `${first(name) || "שחקן"} רוצה להצטרף`, body: where(b),
  tag: `open-request-${bookingId}`, link: roomLink(bookingId, "requests"),
});

const approvedPush = (b, bookingId) => ({
  title: "אושרת למשחק", body: `${where(b)}. ענה "מגיע" כדי לשמור את המקום.`,
  tag: `open-answer-${bookingId}`, link: roomLink(bookingId),
});

const declinedPush = (b, bookingId) => ({
  title: "הפעם זה לא הסתדר", body: `המארגן של המשחק ב${b.stadiumName || "מגרש"} בחר להמשיך בלי הבקשה. יש עוד משחקים שמחפשים שחקנים.`,
  tag: `open-answer-${bookingId}`, link: APP_URL,
});

const expiredPush = (b, bookingId) => ({
  title: "המשחק נסגר לבקשות", body: `${where(b)}. המשחק נסגר לפני שהמארגן ענה, אפשר לבקש משחק אחר.`,
  tag: `open-answer-${bookingId}`, link: APP_URL,
});

const removedPush = (b, bookingId) => ({
  title: "עודכנה רשימת המשחק", body: `${where(b)}. המארגן הוציא אותך מהרשימה.`,
  tag: `open-removed-${bookingId}`, link: APP_URL,
});

const noShowPush = (b, bookingId) => ({
  title: "המארגן סימן שלא הגעת למשחק", body: `${where(b)}. אם זו טעות, כדאי לדבר איתו.`,
  tag: `open-missed-${bookingId}`, link: roomLink(bookingId),
});

const suspendedPush = (until) => {
  const p = israelParts(new Date(ms(until)));
  return {title: "בקשות למשחקים פתוחים מושהות", body: `אפשר לשלוח בקשות שוב מ-${p.d}/${p.m}.`, tag: "open-ban", link: APP_URL};
};

const REASONS = {abuse: "התנהגות פוגענית", no_show: "לא הגיע", fake: "פרופיל מזויף", spam: "ספאם", other: "אחר"};
const reportPush = (r) => ({
  title: `דיווח חדש על ${first(r.targetName) || "שחקן"}`, body: `${REASONS[r.reason] || r.reason}${r.text ? ` · ${String(r.text).slice(0, 80)}` : ""}`,
  tag: `report-${r.targetUid}`, link: APP_URL,
});

module.exports = {
  roomLink, nudgePush, requestPush, approvedPush, declinedPush, expiredPush, removedPush, noShowPush, suspendedPush,
  reportPush, REASONS,
  OPEN_MISSING_MAX, OPEN_NOTE_MAX, MESSAGE_MIN, MESSAGE_MAX, OPEN_REQUESTS_MAX, CLOSES_BEFORE, DISCOVER_DAYS,
  NO_SHOW_WINDOW, NO_SHOW_COUNT, NO_SHOW_BAN, SUSPEND, CODE_TRIES, NUDGE_FROM_HOUR, DEFAULT_MAX,
  ms, idsOf, onList, endsAt, missingForTwoTeams, roomLeft, maxOf,
  newToken, tokenMatches, newCode, isCode, codeWait, withFail,
  joinProblem, openOn, openProblem, openSettings, closeReason, openCard,
  cleanMessage, messageOk, overlaps, requestProblem,
  missedBy, wasThere, requestStats, noShowBanUntil, banOf, nudgeDue, first,
};
