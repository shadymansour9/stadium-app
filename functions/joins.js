// Every way into a game goes through the server: the rules let no app add a
// player to a booking (firestore.rules, noOneAdded). Here: a link, which
// carries the game's secret token, and the 4-digit code from the Join tab,
// with a limit on wrong tries per account and per network. The organizer's
// yes to a request is in open_games.js. A full game offers its waiting list
// (the app asks first and calls again with waitlist: true; older apps never
// do, so they hear "full" as before; waitlist.js moves players up). Tested
// on the emulator in joins.test.js and waitlist.test.js; the decisions are
// in open_logic.js.
const crypto = require("crypto");
const o = require("./open_logic");
const {bookingSlot} = require("./slots");

/** A refusal the app shows to the player ([reason]: see openProblemText in the app). */
class Refused extends Error {
  constructor(reason, extra = {}) {
    super(reason);
    this.reason = reason;
    this.extra = extra;
  }
}

const ANSWERS = ["yes", "maybe"];
/** Wrong codes from one network in a day, whoever tries them (many accounts, one phone). */
const NETWORK_TRIES = 60;
const DAY = 864e5;

/**
 * Who is calling: [auth] is the callable's request.auth ({uid, token}).
 * Guests are signed in anonymously and can't join.
 */
function caller(auth) {
  if (!auth || !auth.uid) throw new Refused("guest");
  const provider = (auth.token && auth.token.firebase && auth.token.firebase.sign_in_provider) || "";
  return {
    uid: auth.uid,
    member: provider !== "anonymous",
    email: String((auth.token && auth.token.email) || "").toLowerCase(),
    emailVerified: !!(auth.token && auth.token.email_verified),
    name: String((auth.token && auth.token.name) || ""),
  };
}

/** The name the game shows: the profile's, else the account's (never the email). */
function playerName(user, who) {
  const n = String((user && user.name) || who.name || "").replace(/\s+/g, " ").trim();
  return n.slice(0, 40) || "שחקן";
}

// ---------- wrong tries ----------
const networkKey = (ip) => `ip_${crypto.createHash("sha256").update(String(ip)).digest("hex").slice(0, 32)}`;

/**
 * Takes one try for [uid] (and their network [ip]) before looking a code or
 * a link up, in one transaction per account, so tries sent all at once are
 * counted too. Refuses with "tries" past the limit. A try that turns out
 * right is given back (giveBack).
 */
async function takeTry(db, uid, ip, now) {
  const t = o.ms(now);
  const ref = db.doc(`rate_limits/${uid}`);
  await db.runTransaction(async (tx) => {
    const fails = ((await tx.get(ref)).data() || {}).fails || [];
    const wait = o.codeWait(fails, t);
    if (wait) throw new Refused("tries", {wait});
    tx.set(ref, {fails: o.withFail(fails, t), at: new Date(t)});
  });
  if (!ip) return;
  const net = db.doc(`rate_limits/${networkKey(ip)}`);
  await db.runTransaction(async (tx) => {
    const fails = (((await tx.get(net)).data() || {}).fails || []).filter((f) => t - f < DAY);
    if (fails.length >= NETWORK_TRIES) throw new Refused("tries", {wait: Math.ceil((Math.min(...fails) + DAY - t) / 6e4)});
    tx.set(net, {fails: [...fails, t], at: new Date(t)});
  });
}

async function giveBack(db, uid, ip, now) {
  const t = o.ms(now);
  for (const id of [uid, ...(ip ? [networkKey(ip)] : [])]) {
    const ref = db.doc(`rate_limits/${id}`);
    await db.runTransaction(async (tx) => {
      const fails = ((await tx.get(ref)).data() || {}).fails || [];
      const i = fails.lastIndexOf(t);
      if (i >= 0) tx.set(ref, {fails: [...fails.slice(0, i), ...fails.slice(i + 1)], at: new Date(t)});
    });
  }
}

// ---------- finding the game ----------
/** Games with this code that haven't ended. */
async function byCode(db, code, now) {
  const snap = await db.collection("bookings").where("bookingCode", "==", String(code)).get();
  return snap.docs.filter((d) => {
    const end = o.endsAt(d.data(), now);
    return end && o.ms(now) < end.getTime();
  });
}

/**
 * The game a code or a link points at, after taking a try. A code that
 * matches two games (from before codes were kept apart) asks for the link.
 */
async function findGame(db, who, {bookingId, token, code}, now, ip) {
  if (code !== undefined && code !== null && String(code) !== "") {
    if (!o.isCode(code)) throw new Refused("bad_code");
    await takeTry(db, who.uid, ip, now);
    const found = await byCode(db, code, now);
    if (!found.length) throw new Refused("bad_code");
    if (found.length > 1) throw new Refused("ambiguous");
    await giveBack(db, who.uid, ip, now);
    return found[0].ref;
  }
  if (typeof bookingId !== "string" || !bookingId || bookingId.includes("/") || bookingId.length > 128) throw new Refused("bad_link");
  // A link without a secret (older links): nothing to try, nothing to count.
  if (!token) throw new Refused("bad_link");
  await takeTry(db, who.uid, ip, now);
  const ref = db.collection("bookings").doc(bookingId);
  const snap = await ref.get();
  if (!snap.exists) throw new Refused("gone");
  if (!o.tokenMatches(snap.data(), token)) throw new Refused("bad_link");
  await giveBack(db, who.uid, ip, now);
  return ref;
}

/** What the Join tab shows for a code: the public copy, and whether you're in. */
async function previewByCode(db, auth, {code}, now, {ip} = {}) {
  const who = caller(auth);
  if (!who.member) throw new Refused("guest");
  const ref = await findGame(db, who, {code}, now, ip);
  const b = (await ref.get()).data();
  return {id: ref.id, ...bookingSlot(b), inGame: b.userId === who.uid || o.idsOf(b).includes(who.uid),
    waitPlace: o.waitPlace(b, who.uid)};
}

/**
 * Puts the caller in a game: by [bookingId] + [token] (a link) or [code].
 * [answer]: "yes" or "maybe" to "coming?", else none. A full game refuses
 * with "full"; with [waitlist] true it puts the caller on its waiting list
 * instead (also a player in the game who said "not coming"). Returns
 * {status: "joined" | "in" | "waiting", bookingId, place?}. The organizer
 * hears a join from onBookingUpdated (the push when a player joins).
 */
async function joinGame(db, auth, data, now, {ip, FieldValue} = {}) {
  const who = caller(auth);
  if (!who.member) throw new Refused("guest");
  const ref = await findGame(db, who, data || {}, now, ip);
  const answer = ANSWERS.includes(data && data.answer) ? data.answer : null;
  const wantWait = !!(data && data.waitlist === true);
  const result = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const b = snap.exists ? snap.data() : null;
    const [user, blocked, request] = await Promise.all([
      tx.get(db.doc(`users/${who.uid}`)),
      b && b.userId ? tx.get(db.doc(`users/${b.userId}/blocks/${who.uid}`)) : null,
      tx.get(db.doc(`open_games/${ref.id}/requests/${who.uid}`)),
    ]);
    const req = request.exists ? request.data() : null;
    const opts = {now, member: who.member, blocked: !!(blocked && blocked.exists), declined: !!(req && req.status === "declined")};
    const problem = o.joinProblem(b, who.uid, opts);
    // Asked through the open game and came in with a friend's link instead.
    const cancelRequest = () => {
      if (!req || req.status !== "pending") return;
      tx.update(request.ref, {status: "cancelled", answeredAt: new Date(o.ms(now))});
      tx.set(db.doc(`users/${who.uid}/join_requests/${ref.id}`), {status: "cancelled"}, {merge: true});
    };
    if (wantWait && (problem === "full" || problem === "in")) {
      const wait = o.waitProblem(b, who.uid, opts);
      if (wait === "waiting") return {status: "waiting", b, place: o.waitPlace(b, who.uid)};
      if (wait === "in" || wait === "room") {
        if (problem === "in") return {status: "in", b};
      } else if (wait) {
        throw new Refused(wait);
      } else {
        const name = o.idsOf(b).includes(who.uid) ? String((b.roster || {})[who.uid] || playerName(user.data(), who)) : playerName(user.data(), who);
        const next = {...b, waitIds: [...(b.waitIds || []), who.uid]};
        tx.update(ref, {waitIds: FieldValue.arrayUnion(who.uid), [`waitNames.${who.uid}`]: name, full: o.noRoom(next)});
        cancelRequest();
        return {status: "waiting", b, place: o.waitPlace(next, who.uid)};
      }
    }
    if (problem === "in") return {status: "in", b};
    if (problem) throw new Refused(problem);
    const name = playerName(user.data(), who);
    const next = {...b, playerIds: [...o.idsOf(b), who.uid], attending: {...(b.attending || {}), ...(answer ? {[who.uid]: answer} : {})}};
    tx.update(ref, {
      players: FieldValue.arrayUnion(name),
      playerIds: FieldValue.arrayUnion(who.uid),
      [`roster.${who.uid}`]: name,
      ...(answer ? {[`attending.${who.uid}`]: answer} : {}),
      full: o.noRoom(next),
    });
    cancelRequest();
    return {status: "joined", b, name};
  });
  if (result.status === "joined") {
    const {b, name} = result;
    const notes = db.collection("notifications");
    const at = new Date(o.ms(now)).toISOString();
    await Promise.all([
      notes.add({userId: who.uid, title: "הצטרפת למשחק!", body: `הצטרפת ל-${b.stadiumName} ב-${b.day || ""} ${b.date} • ${b.time}`, read: false, createdAt: at}),
      b.userId && b.userId !== "manual"
        ? notes.add({userId: b.userId, title: "שחקן חדש הצטרף!", body: `${name} הצטרף למשחק שלך ב-${b.stadiumName}`, read: false, createdAt: at})
        : null,
    ]).catch(() => {});
  }
  return {status: result.status, bookingId: ref.id, ...(result.status === "waiting" ? {place: result.place} : {})};
}

/** The organizer makes a new link: the old one stops letting anyone in. */
async function newJoinLink(db, auth, {bookingId}) {
  const who = caller(auth);
  if (typeof bookingId !== "string" || !bookingId || bookingId.includes("/")) throw new Refused("gone");
  const ref = db.collection("bookings").doc(bookingId);
  const token = o.newToken();
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) throw new Refused("gone");
    if (snap.data().userId !== who.uid) throw new Refused("not_organizer");
    tx.update(ref, {joinToken: token});
  });
  return {token};
}

/**
 * On every booking write (index.js): a booking without a token gets one
 * (made by an older app, or before tokens), and a new booking whose code
 * another game still ahead has gets a code of its own. Returns the update
 * it made, or null.
 */
async function keepJoinSecrets(db, id, before, after, now) {
  if (!after) return null;
  const update = {};
  if (!after.joinToken || String(after.joinToken).length < 20) update.joinToken = o.newToken();
  if (!before && o.isCode(after.bookingCode)) {
    const others = (await byCode(db, after.bookingCode, now)).filter((d) => d.id !== id);
    if (others.length) {
      // The codes of games still ahead with codes near this one are enough
      // to stay apart; a clash after that is caught by the next write.
      const taken = new Set([after.bookingCode]);
      let code = o.newCode(taken);
      for (let i = 0; i < 5 && code && (await byCode(db, code, now)).length; i++) {
        taken.add(code);
        code = o.newCode(taken);
      }
      if (code) update.bookingCode = code;
    }
  }
  if (!Object.keys(update).length) return null;
  await db.collection("bookings").doc(id).update(update);
  return update;
}

module.exports = {Refused, caller, playerName, takeTry, giveBack, previewByCode, joinGame, newJoinLink, keepJoinSecrets, NETWORK_TRIES};
