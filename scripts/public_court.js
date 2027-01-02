// "מגרש ציבורי": a general court for any regular game, until real courts are
// added. Not connected, no price, 06:00-24:00, shown in every city
// (regionEn: kEveryCity in lib/services/catalog.dart). Games are two hours
// and start on any full hour (lib/games/organize_game.dart). Players'
// own games never take a time, so many groups can play at the same hour.
const createdAt = new Date().toISOString();
const name = 'מגרש ציבורי';
module.exports = {
  venue: {name, nameEn: 'Public court', region: 'כל הערים', regionEn: 'All cities', description: 'מגרש לכל משחק, בכל עיר',
    descriptionEn: 'A court for any game, in any city', color: 'green', emoji: '', hasTraining: false, connected: false, active: true, createdAt},
  court: {name, type: 'Football', location: '', address: '', openTime: '06:00', closeTime: '00:00', slotMinutes: 120, maxPlayers: 15,
    openBooking: true, active: true, createdAt},
};
