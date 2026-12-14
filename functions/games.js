// Player games on the server: when a seat opens (someone cancels or the
// organizer takes them out), the first player on the waitlist gets it, in
// one transaction. Firebase calls only through the [db] given, so the
// emulator test (games.test.js) runs the same code.

/**
 * Moves waiting players into free seats, first come first served.
 * Returns the ids promoted (usually one).
 */
async function promoteFromWaitlist(db, gameId, FieldValue) {
  return db.runTransaction(async (tx) => {
    const gRef = db.collection("games").doc(gameId);
    const g = (await tx.get(gRef)).data();
    if (!g || g.status !== "open") return [];
    const free = Number(g.maxPlayers || 0) - Number(g.confirmedCount || 0);
    if (free <= 0 || Number(g.waitCount || 0) <= 0) return [];
    const waiting = await tx.get(gRef.collection("players").where("status", "==", "waitlisted"));
    const order = waiting.docs
      .map((d) => ({id: d.id, ref: d.ref, at: atMillis(d.data().joinedAt)}))
      .sort((a, b) => a.at - b.at || (a.id < b.id ? -1 : 1))
      .slice(0, free);
    if (!order.length) return [];
    for (const p of order) tx.update(p.ref, {status: "confirmed", promotedAt: FieldValue.serverTimestamp()});
    tx.update(gRef, {
      confirmedCount: Number(g.confirmedCount || 0) + order.length,
      waitCount: Math.max(Number(g.waitCount || 0) - order.length, 0),
      lastSeat: order[order.length - 1].id,
    });
    return order.map((p) => p.id);
  });
}

function atMillis(t) {
  if (!t) return Number.MAX_SAFE_INTEGER;
  if (typeof t.toMillis === "function") return t.toMillis();
  if (t instanceof Date) return t.getTime();
  return Number.MAX_SAFE_INTEGER;
}

/** "Thursday 17/12 · 18:00" (Hebrew), from a Date, in Israel time. */
function gameWhen(date) {
  const parts = new Intl.DateTimeFormat("he-IL", {
    timeZone: "Asia/Jerusalem", weekday: "long", day: "numeric", month: "numeric", hour: "2-digit", minute: "2-digit", hour12: false,
  }).formatToParts(date);
  const get = (t) => (parts.find((p) => p.type === t) || {}).value || "";
  return `${get("weekday")} ${get("day")}/${get("month")} · ${get("hour")}:${get("minute")}`;
}

const {APP_URL, shell, esc} = require("./mail");

/** Email to a player: in from the waitlist, or the game was cancelled. */
function gameEmail(kind, {name, game, link}) {
  const when = game.startAt && typeof game.startAt.toDate === "function" ? gameWhen(game.startAt.toDate()) : "";
  const place = [game.venueName, game.venueCity].filter(Boolean).join(", ");
  const t = kind === "promoted"
    ? {subject: `נכנסת למשחק! ${place} · ${when}`, head: "התפנה מקום, ואתה בפנים 🎉", text: "מישהו ביטל, ואתה הראשון ברשימת ההמתנה. נתראה במגרש!"}
    : {subject: `המשחק בוטל: ${place} · ${when}`, head: "המשחק בוטל", text: "המארגן ביטל את המשחק."};
  const html = shell(`
    <h2 style="margin:0 0 8px">${name ? `${esc(name)}, ` : ""}${t.head}</h2>
    <p>${t.text}</p>
    <table style="font-size:15px;border-spacing:0 6px">
      <tr><td style="color:#666;padding-left:12px">איפה</td><td><b>${esc(place)}</b></td></tr>
      <tr><td style="color:#666;padding-left:12px">מתי</td><td><b>${esc(when)}</b></td></tr>
    </table>
    <p style="text-align:center;margin-top:18px"><a href="${link || APP_URL}" style="background:#d4e57a;color:#1a1d21;padding:10px 22px;border-radius:10px;text-decoration:none;font-weight:900">לדף המשחק</a></p>`);
  return {subject: t.subject, html};
}

// ---------------- weekly games (Israel wall-clock time) ----------------

/** Israel's offset from UTC in minutes at [date] (120 winter, 180 summer). */
function israelOffset(date) {
  const p = new Intl.DateTimeFormat("en-US", {
    timeZone: "Asia/Jerusalem", year: "numeric", month: "numeric", day: "numeric",
    hour: "numeric", minute: "numeric", second: "numeric", hour12: false,
  }).formatToParts(date);
  const get = (t) => Number((p.find((x) => x.type === t) || {}).value);
  const asUtc = Date.UTC(get("year"), get("month") - 1, get("day"), get("hour") % 24, get("minute"), get("second"));
  return Math.round((asUtc - date.getTime()) / 60000);
}

/** Israel wall-clock parts of [date]: {y, m (1-12), d, h, mi, wd (1 Mon .. 7 Sun)}. */
function israelParts(date) {
  const local = new Date(date.getTime() + israelOffset(date) * 60000);
  const wd = local.getUTCDay();
  return {y: local.getUTCFullYear(), m: local.getUTCMonth() + 1, d: local.getUTCDate(),
    h: local.getUTCHours(), mi: local.getUTCMinutes(), wd: wd === 0 ? 7 : wd};
}

/** The instant of an Israel wall-clock time (day may overflow, like Date.UTC). */
function israelTime(y, m, d, h, mi) {
  const guess = new Date(Date.UTC(y, m - 1, d, h, mi));
  const first = new Date(guess.getTime() - israelOffset(guess) * 60000);
  return new Date(guess.getTime() - israelOffset(first) * 60000);
}

/** Next week's game: same weekday and wall-clock time in Israel. */
function nextWeeklyStart(start) {
  const p = israelParts(start);
  return israelTime(p.y, p.m, p.d + 7, p.h, p.mi);
}

/** When registration opens for a weekly game at [start]: the last
 * weekly.openWeekday at openHour:openMinute (Israel time) before it. */
function weeklyOpensAt(start, weekly) {
  const p = israelParts(start);
  for (let back = 0; back <= 7; back++) {
    const t = israelTime(p.y, p.m, p.d - back, weekly.openHour || 0, weekly.openMinute || 0);
    if (israelParts(t).wd === weekly.openWeekday && t < start) return t;
  }
  return israelTime(p.y, p.m, p.d - 7, weekly.openHour || 0, weekly.openMinute || 0);
}

/** A 6-digit join code (same as newGameCode in the app), not starting with 0. */
function newCode() {
  let c = String(1 + Math.floor(Math.random() * 9));
  for (let i = 0; i < 5; i++) c += Math.floor(Math.random() * 10);
  return c;
}

/**
 * After a weekly game ends: next week's game, with a new code and link, the
 * organizer in (if they played), registration opening at the set time.
 * Once per game (nextGameId marks it). Returns {gameId, code} or null.
 */
async function createNextWeekly(db, gameId, {FieldValue, Timestamp}, now = new Date()) {
  const gRef = db.collection("games").doc(gameId);
  for (let attempt = 0; attempt < 3; attempt++) {
    const code = newCode();
    const result = await db.runTransaction(async (tx) => {
      const snap = await tx.get(gRef);
      const g = snap.exists ? snap.data() : null;
      if (!g || !g.weekly || g.nextGameId || g.status === "cancelled") return null;
      const start = g.startAt.toDate();
      if (start.getTime() + (g.durationMin || 60) * 60000 > now.getTime()) return null; // not over yet
      const codeRef = db.collection("game_codes").doc(code);
      if ((await tx.get(codeRef)).exists) return "retry";
      const organizerIn = (await tx.get(gRef.collection("players").doc(g.organizerId))).data();
      const contact = (await tx.get(gRef.collection("contacts").doc(g.organizerId))).data();
      const plays = !!organizerIn && organizerIn.status === "confirmed";
      const nextStart = nextWeeklyStart(start);
      const nRef = db.collection("games").doc();
      const keep = ["organizerId", "organizerName", "communityVenueId", "venueName", "venueCity", "sport",
        "durationMin", "maxPlayers", "waitMax", "weekly", "price", "payBit", "payPaybox", "payCash", "notes", "public"];
      const next = {};
      for (const k of keep) if (g[k] !== undefined) next[k] = g[k];
      Object.assign(next, {
        startAt: Timestamp.fromDate(nextStart),
        opensAt: Timestamp.fromDate(weeklyOpensAt(nextStart, g.weekly)),
        status: "open", confirmedCount: plays ? 1 : 0, waitCount: 0,
        previousGameId: gameId, seriesId: g.seriesId || gameId, weeklyPending: true, counted: false,
        createdAt: FieldValue.serverTimestamp(),
      });
      if (plays) next.lastSeat = g.organizerId;
      tx.set(nRef, next);
      tx.set(nRef.collection("private").doc("meta"), {code});
      tx.set(codeRef, {gameId: nRef.id});
      if (plays) {
        tx.set(nRef.collection("players").doc(g.organizerId), {
          name: organizerIn.name || "", status: "confirmed", joinedAt: FieldValue.serverTimestamp(), guest: false,
        });
        tx.set(nRef.collection("contacts").doc(g.organizerId), {
          fullName: (contact && contact.fullName) || "", phone: (contact && contact.phone) || "", email: (contact && contact.email) || "",
        });
      }
      tx.update(gRef, {nextGameId: nRef.id, weeklyPending: false, status: "done"});
      return {gameId: nRef.id, code, game: next};
    });
    if (result !== "retry") return result;
  }
  return null;
}

/** Reminder before a game (to each confirmed player with an email). */
function reminderEmail({name, game, link}) {
  const when = gameWhen(game.startAt.toDate());
  const place = [game.venueName, game.venueCity].filter(Boolean).join(", ");
  const html = shell(`
    <h2 style="margin:0 0 8px">${name ? `${esc(name)}, ` : ""}תזכורת: יש לך משחק ⚽</h2>
    <table style="font-size:15px;border-spacing:0 6px">
      <tr><td style="color:#666;padding-left:12px">איפה</td><td><b>${esc(place)}</b></td></tr>
      <tr><td style="color:#666;padding-left:12px">מתי</td><td><b>${esc(when)}</b></td></tr>
    </table>
    <p style="color:#666">לא יכול להגיע? בטל בדף המשחק, כדי שמישהו מרשימת ההמתנה ייכנס במקומך.</p>
    <p style="text-align:center;margin-top:18px"><a href="${link || APP_URL}" style="background:#d4e57a;color:#1a1d21;padding:10px 22px;border-radius:10px;text-decoration:none;font-weight:900">לדף המשחק</a></p>`);
  return {subject: `תזכורת: ${place} · ${when}`, html};
}

/** To the organizer: next week's game is ready, send the link to the group. */
function nextWeekEmail({name, game, link, opensAt}) {
  const when = gameWhen(game.startAt.toDate());
  const message = `⚽ ${game.venueName || ""} · ${when}\n${game.maxPlayers} שחקנים\nההרשמה נפתחת ${gameWhen(opensAt)}\nהרשמה: ${link}`;
  const wa = `https://wa.me/?text=${encodeURIComponent(message)}`;
  const html = shell(`
    <h2 style="margin:0 0 8px">${name ? `${esc(name)}, ` : ""}המשחק של השבוע הבא מוכן</h2>
    <p><b>${esc(game.venueName || "")}</b> · ${esc(when)}<br>ההרשמה נפתחת ${esc(gameWhen(opensAt))}.</p>
    <p>אתה כבר בפנים. שלח את הקישור החדש לקבוצה:</p>
    <p style="text-align:center;margin-top:18px"><a href="${wa}" style="background:#25D366;color:#fff;padding:10px 22px;border-radius:10px;text-decoration:none;font-weight:900">שלח בוואטסאפ</a></p>
    <p style="text-align:center"><a href="${link}" style="color:#666">${esc(link)}</a></p>`);
  return {subject: `המשחק של השבוע הבא מוכן · ${when}`, html};
}

/**
 * A game that has ended counts once for its court: gamesCount + 1, and each
 * player who played joins the court's unique players (by phone when they
 * left one, else by account, so a guest who comes back counts once).
 * Returns true when it counted now.
 */
async function countFinishedGame(db, gameId, FieldValue, now = new Date()) {
  const gRef = db.collection("games").doc(gameId);
  return db.runTransaction(async (tx) => {
    const g = (await tx.get(gRef)).data();
    if (!g || g.counted !== false) return false;
    const end = g.startAt.toDate().getTime() + (g.durationMin || 60) * 60000;
    if (end > now.getTime()) return false;
    const vRef = g.communityVenueId ? db.collection("community_venues").doc(g.communityVenueId) : null;
    if (g.status === "cancelled" || !vRef) {
      tx.update(gRef, {counted: true});
      return false;
    }
    const players = await tx.get(gRef.collection("players").where("status", "==", "confirmed"));
    const keys = new Set();
    for (const p of players.docs) {
      const c = (await tx.get(gRef.collection("contacts").doc(p.id))).data() || {};
      const phone = String(c.phone || "").replace(/\D/g, "").replace(/^972/, "0");
      keys.add(phone.length >= 9 ? `tel_${phone}` : p.id);
    }
    const refs = [...keys].map((k) => vRef.collection("players").doc(k));
    const seen = await Promise.all(refs.map((r) => tx.get(r)));
    const fresh = refs.filter((r, i) => !seen[i].exists);
    for (const r of fresh) tx.set(r, {firstGameId: gameId, at: g.startAt});
    tx.set(vRef, {
      gamesCount: FieldValue.increment(1),
      uniquePlayersCount: FieldValue.increment(fresh.length),
      lastGameAt: g.startAt,
    }, {merge: true});
    tx.update(gRef, {counted: true});
    return true;
  });
}

/**
 * The owner merged court [fromId] into [toId]: its games move over (court id
 * and name), its counts add up, and its unique players join the target's
 * (each counted once). Safe to run again: moved games and players aren't
 * counted twice (the source is left empty and marked merged).
 */
async function mergeCommunityVenues(db, fromId, toId, FieldValue) {
  const from = db.collection("community_venues").doc(fromId);
  const to = db.collection("community_venues").doc(toId);
  const target = (await to.get()).data();
  if (!target || fromId === toId) return {games: 0, players: 0};
  const games = await db.collection("games").where("communityVenueId", "==", fromId).get();
  for (let i = 0; i < games.docs.length; i += 400) {
    const batch = db.batch();
    for (const g of games.docs.slice(i, i + 400)) {
      batch.update(g.ref, {communityVenueId: toId, venueName: target.name || "", venueCity: target.city || "", movedFrom: fromId});
    }
    await batch.commit();
  }
  const players = await from.collection("players").get();
  let added = 0;
  for (const p of players.docs) {
    const fresh = await db.runTransaction(async (tx) => {
      const there = await tx.get(to.collection("players").doc(p.id));
      tx.delete(p.ref);
      if (there.exists) return false;
      tx.set(to.collection("players").doc(p.id), p.data());
      return true;
    });
    if (fresh) added++;
  }
  await db.runTransaction(async (tx) => {
    const f = (await tx.get(from)).data() || {};
    tx.set(to, {gamesCount: FieldValue.increment(Number(f.gamesCount || 0)), uniquePlayersCount: FieldValue.increment(added)}, {merge: true});
    tx.set(from, {gamesCount: 0, uniquePlayersCount: 0, mergedAt: FieldValue.serverTimestamp()}, {merge: true});
  });
  return {games: games.size, players: added};
}

module.exports = {
  promoteFromWaitlist, gameWhen, gameEmail, reminderEmail, nextWeekEmail, countFinishedGame, mergeCommunityVenues,
  israelOffset, israelParts, israelTime, nextWeeklyStart, weeklyOpensAt, createNextWeekly,
};
