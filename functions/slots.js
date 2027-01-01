// The public face of a booking (booking_slots/{id}): what any signed-in user
// may see to know a time is taken and who's playing. No phone, first names
// only, and never the 4-digit code or the link's token: with those anyone
// could join (joins go through joins.js). Same fields as bookingSlotOf() in
// the app. [listed]: on the list and not "not coming" (who holds a spot);
// [waitIds]: the waiting list of a full game.
const first = (n) => String(n || "").trim().split(/\s+/)[0] || "";
const NO = "no";

function bookingSlot(b) {
  const out = {
    stadiumId: b.stadiumId || "",
    stadiumName: b.stadiumName || "",
    placeId: b.placeId || "",
    ownGame: b.ownGame === true,
    day: b.day || "",
    date: b.date || "",
    time: b.time || "",
    players: (b.players || []).map(first),
    playerIds: b.playerIds || [],
    listed: [...new Set((b.playerIds || []).map(String))].filter((id) => id && (b.attending || {})[id] !== NO).length,
    waitIds: b.waitIds || [],
    userId: b.userId || "",
    userName: first(b.userName),
    sport: b.sport || "",
    format: b.format || "",
    isDemo: b.isDemo === true,
    bookingType: b.bookingType || "",
    bookingTypeEn: b.bookingTypeEn || "",
    bookingTypeIcon: b.bookingTypeIcon || "",
    bookingTypeColor: b.bookingTypeColor || "",
  };
  // The city of a place the player typed (own games only).
  if (b.placeCity) out.placeCity = String(b.placeCity);
  if (typeof b.maxPlayers === "number") out.maxPlayers = b.maxPlayers;
  return out;
}

module.exports = {bookingSlot};
