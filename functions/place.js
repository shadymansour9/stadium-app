// Where a game is, and whether anyone booked it with the court.
//
// A venue takes bookings through the app only once its owner agreed
// (venues/{id}.connected === true, turned on by the app's owner; missing
// means not connected). At every other court players organize their own
// games: a booking with ownGame: true, placeId (the court; empty when the
// player typed the place, with its city in placeCity) and an empty stadiumId, so nothing of it reaches the court's admins, reports,
// customers or time slots. Same rules as lib/services/catalog.dart.

const NOT_BOOKED = "לא הוזמן מול המגרש";
const NOT_CONNECTED_NOTE = "המגרש לא מחובר ל-STADIUM. את המגרש סוגרים מול המגרש עצמו.";

const goodId = (v) => typeof v === "string" && v.length > 0 && !v.includes("/");

/** The court's id: the one booked, or the place of a player's own game. */
const placeIdOf = (b) => (b && (b.stadiumId || b.placeId)) || "";

const isOwnGame = (b) => !!b && b.ownGame === true;

/** A player's own game at a place they typed: no court of the app. */
const isTypedPlace = (b) => isOwnGame(b) && !placeIdOf(b);

/**
 * Nobody booked the court through its venue. [court] as courtsById() gives
 * it, with `connected`; an unknown court says nothing about the booking.
 */
const notWithCourt = (b, court) => isOwnGame(b) || (!!court && court.connected === false);

/** Courts by id (of [ids]), each with `connected`: whether its venue is. */
async function courtsById(db, ids) {
  const courts = {};
  const venues = {};
  for (const id of new Set(ids.filter(goodId))) {
    const c = await db.collection("stadiums").doc(id).get();
    if (!c.exists) continue;
    const venueId = c.data().venueId;
    if (goodId(venueId) && !(venueId in venues)) {
      const v = await db.collection("venues").doc(venueId).get();
      venues[venueId] = v.exists && v.data().connected === true;
    }
    courts[id] = {...c.data(), connected: venues[venueId] === true};
  }
  return courts;
}

module.exports = {NOT_BOOKED, NOT_CONNECTED_NOTE, placeIdOf, isOwnGame, isTypedPlace, notWithCourt, courtsById};
