// A new booking: the person who booked gets an email and a push that it is
// set, the court's admins get a push. A player's own game (ownGame) is their
// own business: they hear it's ready, never that a court was booked. Demo bookings and bookings the court
// adds by hand are announced to nobody.
const {dayOfKey} = require("./mail");
const {linkOf} = require("./notify");
const {isOwnGame, NOT_BOOKED} = require("./place");

/** Whether anyone hears about this new booking. */
function announced(b) {
  return !!b && b.isDemo !== true && !!b.userId && b.userId !== "manual" && b.isManual !== true;
}

/** "יום שלישי 23/12 20:00 - 21:30" (no day name if the date can't be read). */
function when(b, day) {
  return `${day ? `יום ${day.dayName} ` : ""}${b.date} ${b.time}`;
}

/** To the person who booked; a tap opens the game's match room. */
function bookerPush(b, bookingId, day) {
  if (isOwnGame(b)) {
    return {
      title: "⚽ המשחק נוצר", body: `${when(b, day)} · ${b.stadiumName || ""} · ${NOT_BOOKED}`, tag: `booked-${bookingId}`,
      link: linkOf(bookingId),
    };
  }
  return {
    title: "✅ ההזמנה נקבעה", body: `${when(b, day)} · ${b.stadiumName || ""}`, tag: `booked-${bookingId}`,
    link: linkOf(bookingId),
  };
}

/** To the court's admins. */
function adminPush(b, bookingId, day) {
  return {
    title: `📅 הזמנה חדשה · ${when(b, day)}`,
    body: `${b.userName || ""}${b.phone ? " · " + b.phone : ""} · ${b.stadiumName}`,
    tag: `new-${bookingId}`,
  };
}

/**
 * Runs everything for a new booking [b]. [send] does the sending:
 * email(b, day) for the confirmation email, push(uids, msg), pushCourtAdmins(stadiumId, msg).
 * One that fails doesn't stop the others.
 */
async function bookingCreated(b, bookingId, send, now = new Date()) {
  if (!announced(b)) return false;
  const day = dayOfKey(b.date, now);
  const step = (name, run) => Promise.resolve().then(run).catch((e) => send.failed && send.failed(name, e));
  await step("email", () => send.email(b, day));
  await step("booker push", () => send.push([b.userId], bookerPush(b, bookingId, day)));
  if (!isOwnGame(b)) await step("admin push", () => send.pushCourtAdmins(b.stadiumId, adminPush(b, bookingId, day)));
  return true;
}

module.exports = {announced, bookerPush, adminPush, bookingCreated};
