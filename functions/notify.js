// Game pushes for players (no Firestore here, tested in notify.test.js):
//   lineup     the organizer drew the teams (bookings/{id}.drawnAt changed):
//              everyone who said "coming" hears their team. One push per draw,
//              tag lineup-<id> so a redraw replaces it. Drawn between 23:00
//              and 08:00: sent at 08:00 instead.
//   evening    20:00 the day before, one push each: coming -> time, court and
//              team; maybe / no answer -> asked to answer; not coming ->
//              nothing; the organizer -> a summary of the answers.
//   soon       two hours before, to everyone coming. Also at night.
//   mvp        a quarter of an hour after the end, to everyone who was coming:
//              vote for the MVP in the match room. Also at night (most games
//              end late).
// Every push carries the game's link: a tap opens its match room.
const {APP_URL} = require("./mail");
const {NOT_BOOKED} = require("./place");

const YES = "yes";
const MAYBE = "maybe";
const NO = "no";

// ---------- the lineup, exactly as the match room shows it ----------
// Same as lineupOf() in lib/home/match_teams.dart (both are checked against
// test/fixtures/lineup_cases.json).
const A = "A";
const B = "B";
const C = "C";
const SIZES = [5, 6, 7];
const clamp = (n, lo, hi) => Math.min(hi, Math.max(lo, n));

/** Everyone in the game, in sign-up order (the booker first). */
function rosterOf(b) {
  const ids = [];
  for (const id of b.playerIds || []) {
    const s = String(id);
    if (s && !ids.includes(s)) ids.push(s);
  }
  return ids;
}

function attendanceOf(b) {
  const out = {};
  for (const [k, v] of Object.entries(b.attending || {})) out[String(k)] = String(v);
  return out;
}

function savedTeams(b) {
  const out = {};
  for (const [k, v] of Object.entries(b.teams || {})) if ([A, B, C].includes(v)) out[String(k)] = v;
  return out;
}

/** [courtMax]: the court's limit, for a booking without its own. */
function teamSizeOf(b, courtMax = 15) {
  const saved = Number(b.teamSize);
  if (SIZES.includes(saved)) return saved;
  const counts = {};
  for (const t of Object.values(savedTeams(b))) counts[t] = (counts[t] || 0) + 1;
  const biggest = Math.max(counts[A] || 0, counts[B] || 0);
  if (biggest > 0) return clamp(biggest, 5, 7);
  const max = typeof b.maxPlayers === "number" ? b.maxPlayers : courtMax;
  return clamp(Math.ceil(max / 3), 5, 7);
}

function lineupOf(b, courtMax = 15) {
  const order = rosterOf(b);
  const att = attendanceOf(b);
  const size = teamSizeOf(b, courtMax);
  const answered = (v) => order.filter((id) => att[id] === v);
  const coming = answered(YES);
  const maybe = answered(MAYBE);
  const out = answered(NO);
  const saved = savedTeams(b);
  const team = (t) => order.filter((id) => saved[id] === t && !maybe.includes(id) && !out.includes(id));
  const a = team(A);
  const bb = team(B);
  const c = team(C);
  if (a.length || bb.length || c.length) {
    for (const id of coming) {
      if (id in saved) continue;
      if (a.length < size && a.length <= bb.length) a.push(id);
      else if (bb.length < size) bb.push(id);
      else c.push(id);
    }
  }
  const bench = order.filter((id) => c.includes(id));
  return {
    size, order, a, b: bb,
    bench: bench.slice(0, size), waiting: bench.slice(size),
    coming, maybe, out,
    noAnswer: order.filter((id) => ![YES, MAYBE, NO].includes(att[id])),
    drawn: a.length > 0 || bb.length > 0 || bench.length > 0,
  };
}

/** Where [uid] plays: "A", "B", "C" (the bench), "wait" (past three teams) or null. */
function placeOf(l, uid) {
  if (l.a.includes(uid)) return A;
  if (l.b.includes(uid)) return B;
  if (l.bench.includes(uid)) return C;
  if (l.waiting.includes(uid)) return "wait";
  return null;
}

const PLACE_LINE = {
  [A]: "אתה בקבוצה א׳",
  [B]: "אתה בקבוצה ב׳",
  [C]: "אתה בקבוצה ג׳ · על הספסל",
  wait: "אתה בהמתנה",
};

// ---------- time (Israel) ----------
const QUIET_FROM = 23;
const QUIET_TO = 8;

/** {y, m, d, hour, minute} of [date] in Israel. */
function israelParts(date) {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Asia/Jerusalem", year: "numeric", month: "numeric", day: "numeric",
    hour: "numeric", minute: "numeric", hourCycle: "h23",
  }).formatToParts(date);
  const get = (t) => Number(parts.find((p) => p.type === t).value);
  return {y: get("year"), m: get("month"), d: get("day"), hour: get("hour"), minute: get("minute")};
}

/** The moment it is [hour]:[minute] in Israel on y-m-d. */
function israelTime(y, m, d, hour, minute) {
  const guess = Date.UTC(y, m - 1, d, hour, minute);
  const p = israelParts(new Date(guess));
  const offset = Date.UTC(p.y, p.m - 1, p.d, p.hour, p.minute) - guess;
  return new Date(guess - offset);
}

/** 23:00 - 08:00 in Israel: only the two-hours-before reminder and the MVP vote go out. */
function isQuiet(date) {
  const {hour} = israelParts(date);
  return hour >= QUIET_FROM || hour < QUIET_TO;
}

/** "20:00" from "20:00 - 21:30". */
const startOf = (b) => String(b.time || "").split("-")[0].trim();

/** The day a booking was made: {y, m, d}, or null. */
function madeOn(b) {
  const c = b.createdAt;
  const iso = typeof c === "string" ? /^(\d{4})-(\d{2})-(\d{2})/.exec(c) : null;
  if (iso) return {y: Number(iso[1]), m: Number(iso[2]), d: Number(iso[3])};
  const t = c && typeof c.toMillis === "function" ? c.toMillis() : c instanceof Date ? c.getTime() : null;
  return t === null ? null : israelParts(new Date(t));
}

/**
 * When the game starts. Dates have no year. As in the app
 * (reportBookingStart): a game is played after it was booked, so the
 * booking's own date settles it. Without one, the year that puts it within
 * 180 days of [now] (a January date seen in December is next year, a
 * December one seen in January last year).
 */
function startsAt(b, now = new Date()) {
  const [d, m] = String(b.date || "").split("/").map(Number);
  const [hh, mm] = startOf(b).split(":").map(Number);
  if (!d || !m || !Number.isFinite(hh)) return null;
  const made = madeOn(b);
  if (made) {
    const before = m < made.m || (m === made.m && d < made.d);
    return israelTime(before ? made.y + 1 : made.y, m, d, hh, mm || 0);
  }
  const today = israelParts(now);
  let at = israelTime(today.y, m, d, hh, mm || 0);
  if (now - at > 180 * 864e5) at = israelTime(today.y + 1, m, d, hh, mm || 0);
  else if (at - now > 180 * 864e5) at = israelTime(today.y - 1, m, d, hh, mm || 0);
  return at;
}

/** When the organizer last drew the teams (ms), or null. */
function drawTime(b) {
  const t = b && b.drawnAt;
  if (!t) return null;
  if (typeof t.toMillis === "function") return t.toMillis();
  if (typeof t === "number") return t;
  if (typeof t === "string") return Date.parse(t) || null;
  if (typeof t._seconds === "number") return t._seconds * 1000 + Math.floor((t._nanoseconds || 0) / 1e6);
  return null;
}

/** The organizer drew (or redrew) the teams in this update. */
const newDraw = (before, after) => {
  const t = drawTime(after);
  return t !== null && t !== drawTime(before);
};

/**
 * The update trigger sends the lineup right away: a new draw, outside
 * 23:00 - 08:00 both by the write's own time [at] (the app can't set it) and
 * by drawnAt, which the 08:00 run goes by. Both the app's draw and the
 * server's (teams.js, with friend picks) save drawnAt as the server's time,
 * so the two agree and exactly one of them sends it.
 */
const lineupNow = (before, after, at) =>
  newDraw(before, after) && !isQuiet(at) && !isQuiet(new Date(drawTime(after)));

/** The 08:00 run: drawn during the night that just ended (23:00 - 08:00). */
function drawnLastNight(b, at) {
  const t = drawTime(b);
  if (t === null) return false;
  const p = israelParts(at);
  const end = israelTime(p.y, p.m, p.d, QUIET_TO, 0);
  const start = new Date(end.getTime() - (24 - QUIET_FROM + QUIET_TO) * 3600e3);
  return t >= start.getTime() && t < end.getTime();
}

/** The two-hours-before reminder runs every 15 minutes; each covers its own quarter hour. */
const SOON_EARLY = 105;
const SOON_LATE = 120;

/** Due in the run scheduled at [at]: starts in (1:45, 2:00]. */
function dueSoon(b, at) {
  const start = startsAt(b, at);
  if (!start) return false;
  const minutes = (start - at) / 60000;
  return minutes > SOON_EARLY && minutes <= SOON_LATE;
}

/** The MVP push, in the same runs: each game is in exactly one of them. */
const MVP_FROM = 15;
const MVP_TO = 30;

/** When the game ends: as in the app (bookingEnd), two hours when it has no length. */
function endsAt(b, now) {
  const start = startsAt(b, now);
  if (!start) return null;
  const minutes = typeof b.durationMinutes === "number" ? b.durationMinutes : 120;
  return new Date(start.getTime() + minutes * 60000);
}

/** Due in the run scheduled at [at]: ended [15, 30) minutes ago. */
function dueMvp(b, at) {
  const end = endsAt(b, at);
  if (!end) return false;
  const minutes = (at - end) / 60000;
  return minutes >= MVP_FROM && minutes < MVP_TO;
}

// ---------- the messages ----------
const linkOf = (bookingId) => `${APP_URL}/?join=${encodeURIComponent(bookingId)}`;
const isAccount = (u) => typeof u === "string" && u && u !== "manual";
const count = (n, one, many) => (n === 1 ? one : `${n} ${many}`);

/**
 * The lineup push for each player who said "coming", except the organizer
 * (who drew it). [day]: dayOfKey(b.date). [{uid, msg}].
 */
function lineupPushes(b, bookingId, day, courtMax) {
  const l = lineupOf(b, courtMax);
  if (!l.drawn) return [];
  const when = `${day ? `יום ${day.dayName} ` : ""}${startOf(b)}`;
  return l.coming
    .filter((uid) => uid !== b.userId && isAccount(uid) && placeOf(l, uid))
    .map((uid) => ({uid, msg: {
      title: "⚽ ההרכבים מוכנים",
      body: `${when} · ${b.stadiumName || ""} · ${PLACE_LINE[placeOf(l, uid)]}`,
      tag: `lineup-${bookingId}`,
      link: linkOf(bookingId),
    }}));
}

/**
 * 20:00 the day before: one push per person in the game. [{uid, msg}].
 * Coming: the time, court and team. Maybe or no answer: asked to answer.
 * Not coming: nothing. The organizer: only the summary, and [notBooked] when
 * nobody booked the court with the court.
 */
function eveningPushes(b, bookingId, day, courtMax, notBooked = false) {
  const l = lineupOf(b, courtMax);
  const start = startOf(b);
  const court = b.stadiumName || "";
  const tag = `reminder-${bookingId}`;
  const link = linkOf(bookingId);
  const dayLine = day ? `יום ${day.dayName} ${day.key}` : b.date || "";
  const out = [];
  if (isAccount(b.userId)) {
    const yes = l.coming.length;
    const open = l.noAnswer.length;
    out.push({uid: b.userId, msg: {
      title: `⏰ מחר ${start} · ${count(yes, "1 מגיע", "מגיעים")} · ${open ? count(open, "1 עוד לא ענה", "עוד לא ענו") : "כולם ענו"}`,
      body: [court, l.maybe.length ? `${l.maybe.length} אולי` : "", notBooked ? NOT_BOOKED : ""].filter(Boolean).join(" · "),
      tag, link,
    }});
  }
  const att = attendanceOf(b);
  for (const uid of l.order) {
    if (uid === b.userId || !isAccount(uid) || att[uid] === NO) continue;
    if (att[uid] === YES) {
      const place = placeOf(l, uid);
      out.push({uid, msg: {
        title: `⏰ מחר ${start} · ${court}`,
        body: place ? `${PLACE_LINE[place]} · ${dayLine}` : `${dayLine} · לא מגיע? עדכן באפליקציה`,
        tag, link,
      }});
    } else {
      out.push({uid, msg: {title: `⏰ מחר ${start} · עוד לא אישרת הגעה`, body: "מגיע? ענה באפליקציה", tag, link}});
    }
  }
  return out;
}

/** Who gets the evening email: everyone in the game but those who said "not coming". */
function eveningEmailUids(b) {
  const att = attendanceOf(b);
  return [...new Set([b.userId, ...rosterOf(b)])].filter((u) => isAccount(u) && (u === b.userId || att[u] !== NO));
}

/** Two hours before, to everyone who said "coming" (the organizer too). */
function soonPushes(b, bookingId, courtMax) {
  const l = lineupOf(b, courtMax);
  const start = startOf(b);
  return l.coming.filter(isAccount).map((uid) => {
    const place = placeOf(l, uid);
    return {uid, msg: {
      title: `⚽ בעוד שעתיים · ${b.stadiumName || ""}`,
      body: place ? `${start} · ${PLACE_LINE[place]}` : `המשחק ב-${start}`,
      tag: `reminder-${bookingId}`,
      link: linkOf(bookingId),
    }};
  });
}

/**
 * After the game, to everyone who was coming (the organizer too). The room
 * offers the vote when there are two players or more; nobody is asked about
 * a game the court marked as a no-show.
 */
function mvpPushes(b, bookingId) {
  const l = lineupOf(b);
  if (l.order.length < 2 || b.noShow === true) return [];
  return l.coming.filter(isAccount).map((uid) => ({uid, msg: {
    title: "מי היה ה-MVP?",
    body: "הצביעו בחדר המשחק",
    tag: `mvp-${bookingId}`,
    link: linkOf(bookingId),
  }}));
}

module.exports = {
  lineupOf, placeOf, teamSizeOf, rosterOf, PLACE_LINE,
  israelParts, israelTime, isQuiet, startsAt, drawTime, newDraw, lineupNow, drawnLastNight, dueSoon, endsAt, dueMvp,
  linkOf, lineupPushes, eveningPushes, eveningEmailUids, soonPushes, mvpPushes,
};
