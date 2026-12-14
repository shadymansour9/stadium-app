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

module.exports = {promoteFromWaitlist, gameWhen, gameEmail};
