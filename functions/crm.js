// CRM: a card per customer per venue, built from bookings (venue_customers).
// Pure functions (no Firebase) so they can be checked with plain node.
//
// venue_customers/{venueId}__{key}: key = the player's uid, or "tel_<digits>"
// for a booking the court entered by hand for someone without an account.
//   venueId, key, userId, name, phone, firstVisit, lastVisit (yyyy-MM-dd),
//   bookings (as booker), joined (games of others), cancellations,
//   visits [yyyy-MM-dd, newest first, up to 100], favoriteCourt,
//   favoriteSlot ("<weekday 1-7> HH:MM"), totalPaid, debt, sports,
//   storeSpent, storeOrders  — written by the server
//   notes, tags — written by the venue's admins only

/** "050-123 4567" / "+972501234567" -> "0501234567". */
function normPhone(p) {
  let d = String(p || "").replace(/\D/g, "");
  if (d.startsWith("972")) d = "0" + d.slice(3);
  return d;
}

/** A booking's day as yyyy-MM-dd. Dates are "d/M" with no year: the year is
 * the booking's creation year (next year when that lands well before it). */
function bookingYmd(b, now = new Date()) {
  const [d, m] = String(b.date || "").split("/").map(Number);
  if (!d || !m) return "";
  const created = b.createdAt ? new Date(typeof b.createdAt.toDate === "function" ? b.createdAt.toDate() : b.createdAt) : now;
  const base = isNaN(created) ? now : created;
  let y = base.getUTCFullYear();
  if (Date.UTC(y, m - 1, d) < base.getTime() - 60 * 864e5) y++;
  return `${y}-${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
}

const isManual = (b) => !b.userId || b.userId === "manual" || b.isManual === true;

/** Who a booking belongs to as customers: the booker (account or phone) and
 * the players who joined with their account. */
function customersOf(b) {
  const out = [];
  if (isManual(b)) {
    const tel = normPhone(b.phone);
    if (tel.length >= 9) out.push({key: `tel_${tel}`, role: "booker", userId: "", name: b.userName || "", phone: tel});
  } else {
    out.push({key: b.userId, role: "booker", userId: b.userId, name: b.userName || "", phone: normPhone(b.phone)});
  }
  for (const uid of b.playerIds || []) {
    if (uid && uid !== b.userId) out.push({key: uid, role: "joined", userId: uid, name: "", phone: ""});
  }
  return out;
}

function topKey(counts) {
  let best = "", n = 0;
  for (const [k, v] of Object.entries(counts)) if (v > n) [best, n] = [k, v];
  return best;
}

/** The weekday (1 = Monday ... 7 = Sunday) of a yyyy-MM-dd. */
function weekday(ymd) {
  const d = new Date(`${ymd}T12:00:00Z`).getUTCDay();
  return d === 0 ? 7 : d;
}

/**
 * Cards for one venue from its bookings ([courtIds] are the venue's courts).
 * Returns {key: card}. [today] is yyyy-MM-dd in Israel.
 */
function buildCustomers({venueId, courtIds, bookings, today}) {
  const courts = new Set(courtIds);
  const cards = {};
  for (const b of bookings) {
    if (!courts.has(b.stadiumId) || b.isDemo === true) continue;
    const day = bookingYmd(b);
    if (!day) continue;
    for (const c of customersOf(b)) {
      const card = cards[c.key] = cards[c.key] || {
        venueId, key: c.key, userId: c.userId, name: "", phone: "", firstVisit: "", lastVisit: "",
        bookings: 0, joined: 0, visits: [], courtCounts: {}, slotCounts: {}, totalPaid: 0, debt: 0, sports: [],
      };
      if (c.name && !card.name) card.name = c.name;
      if (c.phone && !card.phone) card.phone = c.phone;
      if (c.role === "booker") {
        card.bookings++;
        const price = Number(b.priceAmount || 0);
        const paid = Number(b.paidAmount || 0);
        card.totalPaid += paid;
        const owes = b.paymentStatus === "unpaid" || b.paymentStatus === "partial";
        if (owes && day < today && b.noShow !== true) card.debt += Math.max(price - paid, 0);
      } else {
        card.joined++;
      }
      if (b.noShow === true) continue;
      card.visits.push(day);
      card.courtCounts[b.stadiumId] = (card.courtCounts[b.stadiumId] || 0) + 1;
      const start = String(b.time || "").split(" - ")[0].trim();
      if (start) card.slotCounts[`${weekday(day)} ${start}`] = (card.slotCounts[`${weekday(day)} ${start}`] || 0) + 1;
      const sport = b.sport || "";
      if (sport && !card.sports.includes(sport)) card.sports.push(sport);
    }
  }
  for (const card of Object.values(cards)) {
    card.visits = [...new Set(card.visits)].sort().reverse();
    const past = card.visits.filter((v) => v <= today);
    card.firstVisit = card.visits.length ? card.visits[card.visits.length - 1] : "";
    card.lastVisit = past.length ? past[0] : "";
    card.visits = card.visits.slice(0, 100);
    card.favoriteCourt = topKey(card.courtCounts);
    card.favoriteSlot = topKey(card.slotCounts);
    delete card.courtCounts;
    delete card.slotCounts;
  }
  return cards;
}

module.exports = {normPhone, bookingYmd, customersOf, buildCustomers, weekday};
