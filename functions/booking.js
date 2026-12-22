// A new booking: the person who booked gets an email and a push that it is
// set, the court's admins get a push. Demo bookings and bookings the court
// adds by hand are announced to nobody.
const {dayOfKey} = require("./mail");
const {linkOf} = require("./notify");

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
  await step("admin push", () => send.pushCourtAdmins(b.stadiumId, adminPush(b, bookingId, day)));
  return true;
}

module.exports = {announced, bookerPush, adminPush, bookingCreated};
