// The public face of a booking (booking_slots/{id}): what any signed-in user
// may see to know a time is taken or to join with a code. No phone, first
// names only. Same fields as bookingSlotOf() in the app.
const first = (n) => String(n || "").trim().split(/\s+/)[0] || "";

function bookingSlot(b) {
  const out = {
    stadiumId: b.stadiumId || "",
    stadiumName: b.stadiumName || "",
    day: b.day || "",
    date: b.date || "",
    time: b.time || "",
    bookingCode: b.bookingCode || "",
    players: (b.players || []).map(first),
    playerIds: b.playerIds || [],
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
  if (typeof b.maxPlayers === "number") out.maxPlayers = b.maxPlayers;
  return out;
}

module.exports = {bookingSlot};
