// Open games on the server: a group missing players opens its game, others
// ask with a short message, the organizer says yes or no, and a yes puts
// the player in the game (only the server adds players; see joins.js).
// The decisions are in open_logic.js; tested on the emulator in
// open_games.test.js. [push]: (uids, msg) => Promise, from index.js.
//
//   bookings/{id}.openGame          {on, missing, note, at, closedBy, keepRequests}
//                                   (keepRequests: closed because the game filled up;
//                                   the requests sent wait, a yes puts them on the
//                                   waiting list, waitlist.js)
//   bookings/{id}.openJoined        {uid: true} came in through the open game
//   bookings/{id}.removedIds        taken out by the organizer
//   bookings/{id}.missed            {uid: true} "didn't come", after the game
//   open_games/{id}                 the public card (onBookingOpen keeps it):
//                                   status open, full (out of Discover, requests
//                                   kept) or closed
//   open_games/{id}/requests/{uid}  the request, seen by its player and the organizer
//   users/{uid}/join_requests/{id}  the player's own list
//   users/{uid}.openNoShows, openSuspendedUntil, openBanUntil, openBanReason
const o = require("./open_logic");
const {placeIdOf, isTypedPlace} = require("./place");
const {startsAt} = require("./notify");
const {Refused, caller, playerName} = require("./joins");

const OWNER_EMAIL = "mansourshady69@gmail.com"; // same as kOwnerEmail in the app and isOwner() in the rules
/** The organizer marks "didn't come" from the start of the game until a week after. */
const MARK_FOR = 7 * 864e5;

const stamp = (now) => new Date(o.ms(now));
const goodId = (id) => typeof id === "string" && id.length > 0 && id.length <= 128 && !id.includes("/");
const bookingRef = (db, id) => {
  if (!goodId(id)) throw new Refused("gone");
  return db.collection("bookings").doc(id);
};
const requestRef = (db, id, uid) => db.doc(`open_games/${id}/requests/${uid}`);
const mineRef = (db, uid, id) => db.doc(`users/${uid}/join_requests/${id}`);
/** A game's card and its requests stay this long after the game. */
const KEEP_AFTER = 14 * 864e5;

/**
 * A game's card with every request on it (messages, shared phones). With
 * [mine] the players' own copies go too; without, they keep "המשחק נסגר".
 */
async function dropCard(db, id, {mine = false} = {}) {
  if (mine) {
    const asked = await db.collection(`open_games/${id}/requests`).get();
    await Promise.all(asked.docs.map((d) => mineRef(db, d.id, id).delete()));
  }
  await db.recursiveDelete(db.doc(`open_games/${id}`));
}

/** The court's city (as the app keys it: venueCityKey), venue name and sport. */
async function courtInfo(db, stadiumId) {
  if (!goodId(stadiumId)) return {city: "", venueName: "", sport: ""};
  const court = (await db.collection("stadiums").doc(stadiumId).get()).data() || {};
  const venue = goodId(court.venueId) ? (await db.collection("venues").doc(court.venueId).get()).data() || {} : {};
  // Same key as venueCityKey() in the app (a venue without one shows as Nazareth there).
  const city = goodId(court.venueId) ? venue.regionEn || venue.region || "Nazareth" : "";
  return {city, venueName: venue.name || "", sport: court.type || ""};
}

/** A bell note (the app's notifications list), as the app writes them. */
const note = (db, uid, title, body, now) => db.collection("notifications")
  .add({userId: uid, title, body, read: false, createdAt: stamp(now).toISOString()}).catch(() => {});

// ---------- the organizer opens and closes ----------

/**
 * [on]: open (or change how many and the note) / close. Returns the
 * booking's openGame. The card follows from onBookingOpen.
 */
async function setOpenGame(db, auth, {bookingId, on, missing, note: text}, now) {
  const who = caller(auth);
  const ref = bookingRef(db, bookingId);
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) throw new Refused("gone");
    const b = snap.data();
    if (b.userId !== who.uid) throw new Refused("not_organizer");
    if (on !== true) {
      if (!b.openGame) return null;
      const off = {...b.openGame, on: false, closedBy: "organizer", closedAt: stamp(now)};
      tx.update(ref, {openGame: off});
      return off;
    }
    const problem = o.openProblem(b, who.uid, now);
    if (problem) throw new Refused(problem);
    const settings = o.openSettings(b, {missing, note: text});
    if (!settings) throw new Refused("settings");
    const open = {on: true, ...settings, at: stamp(now)};
    tx.update(ref, {openGame: open});
    return open;
  });
}

/**
 * Every write of a booking (index.js): the public card follows the open
 * game; a game that is full or two hours away closes; when it closes or is
 * cancelled, requests still waiting expire (with a push).
 */
async function onBookingOpen(db, id, before, after, now, push) {
  const cardRef = db.doc(`open_games/${id}`);
  if (!after) {
    if (before && before.openGame) {
      await expirePending(db, id, before, now, push);
      await dropCard(db, id);
    }
    return;
  }
  if (!after.openGame) return;
  const reason = o.closeReason(after, now);
  if (reason) {
    // Closes now; the write comes back here and does the rest. A game that
    // filled up keeps the requests sent (a yes puts them on the waiting list).
    await db.collection("bookings").doc(id).update({openGame: {...after.openGame, on: false, closedBy: reason, closedAt: stamp(now),
      keepRequests: reason === "full" && o.roomLeft(after) <= 0}});
    return;
  }
  const info = await courtInfo(db, placeIdOf(after));
  const card = o.openCard({...after, sport: after.sport || info.sport}, {city: isTypedPlace(after) ? String(after.placeCity || "") : info.city, venueName: info.venueName, now});
  await cardRef.set({...card, updatedAt: stamp(now)});
  // Closed because the game filled up: the requests sent wait for the
  // organizer (a yes puts them on the waiting list), until two hours before.
  const keptTooLong = !o.openOn(after) && o.takesRequests(after) && !o.requestsOpen(after, now);
  if ((o.takesRequests(before) && !o.takesRequests(after)) || keptTooLong) await expirePending(db, id, after, now, push);
}

/** Requests still waiting for a game that closed: expired, each player told. */
async function expirePending(db, id, b, now, push) {
  const pending = await db.collection(`open_games/${id}/requests`).where("status", "==", "pending").get();
  if (pending.empty) return 0;
  const batch = db.batch();
  for (const d of pending.docs) {
    batch.update(d.ref, {status: "expired", answeredAt: stamp(now)});
    batch.set(mineRef(db, d.id, id), {status: "expired", answeredAt: stamp(now)}, {merge: true});
  }
  await batch.commit();
  await push(pending.docs.map((d) => d.id), o.expiredPush(b, id));
  return pending.size;
}

// ---------- asking ----------

/** The caller's games still ahead (as booker or player), for overlaps. */
async function upcomingOf(db, uid, now) {
  const [mine, joined] = await Promise.all([
    db.collection("bookings").where("userId", "==", uid).get(),
    db.collection("bookings").where("playerIds", "array-contains", uid).get(),
  ]);
  const all = {};
  for (const s of [mine, joined]) for (const d of s.docs) all[d.id] = d.data();
  const ahead = {};
  for (const [id, b] of Object.entries(all)) {
    const end = o.endsAt(b, now);
    if (end && end.getTime() > o.ms(now)) ahead[id] = b;
  }
  return {all, ahead};
}

/**
 * The caller asks to join. [photoOf]: uid -> the account's photo URL.
 * Checked again inside one transaction (the open requests, the earlier
 * request, the game), so two requests sent at once can't pass the limit.
 */
async function requestToJoin(db, auth, {bookingId, message, sharePhone}, now, {push, photoOf = async () => ""} = {}) {
  const who = caller(auth);
  if (!who.member) throw new Refused("guest");
  const ref = bookingRef(db, bookingId);
  const {all, ahead} = await upcomingOf(db, who.uid, now);
  const photo = await photoOf(who.uid).catch(() => "");
  const result = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const b = snap.exists ? snap.data() : null;
    const [user, blocked, earlier, open] = await Promise.all([
      tx.get(db.doc(`users/${who.uid}`)),
      b && b.userId ? tx.get(db.doc(`users/${b.userId}/blocks/${who.uid}`)) : null,
      tx.get(requestRef(db, bookingId, who.uid)),
      tx.get(db.collection(`users/${who.uid}/join_requests`).where("status", "==", "pending")),
    ]);
    const u = user.data() || {};
    // Games of the other open requests count as yours for overlaps.
    const asked = open.docs.filter((d) => d.id !== bookingId).map((d) => d.data());
    const problem = o.requestProblem(b, who.uid, {
      now, member: who.member, banUntil: u.openBanUntil, blocked: !!(blocked && blocked.exists),
      request: earlier.exists ? earlier.data() : null,
      openRequests: open.docs.filter((d) => d.id !== bookingId).length,
      mine: [...Object.values(ahead), ...asked], message,
    });
    if (problem) throw new Refused(problem, problem === "banned" ? {until: o.ms(u.openBanUntil)} : {});
    // The numbers on the card: finished games, and who on this list they played with.
    const finished = Object.values(all).filter((g) => {
      const end = o.endsAt(g, now);
      return end && end.getTime() <= o.ms(now);
    });
    const roster = b.roster || {};
    const list = {};
    for (const id of o.onList(b)) list[id] = roster[id] || "";
    const name = playerName(u, who);
    const request = {
      uid: who.uid, name, photoUrl: String(photo || ""), city: String(u.city || "").slice(0, 40),
      message: o.cleanMessage(message), sharePhone: sharePhone === true,
      ...(sharePhone === true && u.phone ? {phone: String(u.phone)} : {}),
      stats: o.requestStats(who.uid, finished, list),
      status: "pending", createdAt: stamp(now),
    };
    tx.set(requestRef(db, bookingId, who.uid), request);
    // Written in every request, so two sent at once run one after the other
    // and the second sees the first (the limit of 3 holds).
    tx.set(db.doc(`users/${who.uid}`), {lastRequestAt: stamp(now)}, {merge: true});
    tx.set(mineRef(db, who.uid, bookingId), {
      status: "pending", stadiumName: b.stadiumName || "", date: b.date || "", time: b.time || "",
      startAt: startsAt(b, now),
      organizerName: o.first(b.userName), createdAt: stamp(now),
    });
    return {b, name};
  });
  await push([result.b.userId], o.requestPush(result.name, result.b, bookingId));
  await note(db, result.b.userId, `${o.first(result.name)} רוצה להצטרף`, `${result.b.stadiumName} · ${result.b.date} ${result.b.time}`, now);
  return {status: "pending"};
}

/** The player takes back a request still waiting. */
async function cancelRequest(db, auth, {bookingId}, now) {
  const who = caller(auth);
  if (!goodId(bookingId)) throw new Refused("gone");
  await db.runTransaction(async (tx) => {
    const r = await tx.get(requestRef(db, bookingId, who.uid));
    if (!r.exists || r.data().status !== "pending") throw new Refused("answered");
    tx.update(r.ref, {status: "cancelled", answeredAt: stamp(now)});
    tx.set(mineRef(db, who.uid, bookingId), {status: "cancelled", answeredAt: stamp(now)}, {merge: true});
  });
  return {status: "cancelled"};
}

// ---------- the organizer answers ----------

/**
 * Yes: the player goes on the list (no answer to "coming?" yet: they're
 * asked), one fewer is missing, and the game closes when none is. A full
 * game refuses with "full"; with [waitlist] true the player goes on its
 * waiting list instead (and moves up from there, waitlist.js).
 * No: the player is told politely and can't ask for this game again.
 */
async function answerRequest(db, auth, {bookingId, uid, approve, waitlist}, now, {push, FieldValue} = {}) {
  const who = caller(auth);
  if (!goodId(uid)) throw new Refused("gone");
  const ref = bookingRef(db, bookingId);
  const result = await db.runTransaction(async (tx) => {
    const [snap, r] = await Promise.all([tx.get(ref), tx.get(requestRef(db, bookingId, uid))]);
    if (!snap.exists) throw new Refused("gone");
    const b = snap.data();
    if (b.userId !== who.uid) throw new Refused("not_organizer");
    if (!r.exists || r.data().status !== "pending") throw new Refused("answered");
    const req = r.data();
    if (approve !== true) {
      tx.update(r.ref, {status: "declined", answeredAt: stamp(now)});
      tx.set(mineRef(db, uid, bookingId), {status: "declined", answeredAt: stamp(now)}, {merge: true});
      return {b, approved: false};
    }
    if (!o.requestsOpen(b, now)) throw new Refused("closed");
    const problem = o.joinProblem(b, uid, {now});
    if (problem === "full" && waitlist === true) {
      const wait = o.waitProblem(b, uid, {now});
      if (wait && wait !== "waiting") throw new Refused(wait === "room" ? "full" : wait);
      const next = wait ? b : {...b, waitIds: [...(b.waitIds || []), uid]};
      if (!wait) {
        tx.update(ref, {waitIds: FieldValue.arrayUnion(uid), [`waitNames.${uid}`]: String(req.name || "שחקן").slice(0, 40),
          [`waitOpen.${uid}`]: true, full: o.noRoom(next)});
      }
      tx.update(r.ref, {status: "approved", waiting: true, answeredAt: stamp(now)});
      tx.set(mineRef(db, uid, bookingId), {status: "approved", waiting: true, answeredAt: stamp(now)}, {merge: true});
      return {b, approved: true, place: o.waitPlace(next, uid)};
    }
    if (problem && problem !== "in") throw new Refused(problem);
    if (problem === "in") {
      // Already came in another way (a friend's link): nothing to add.
      tx.update(r.ref, {status: "approved", answeredAt: stamp(now)});
      tx.set(mineRef(db, uid, bookingId), {status: "approved", answeredAt: stamp(now)}, {merge: true});
      return {b, approved: true};
    }
    const left = (Number(b.openGame.missing) || 0) - 1;
    const full = o.roomLeft(b) - 1 <= 0;
    // Answering a request kept after the game filled up: it stays closed.
    const done = o.openOn(b) && (left <= 0 || full);
    const name = String(req.name || "שחקן").slice(0, 40);
    const next = {...b, playerIds: [...o.idsOf(b), uid]};
    tx.update(ref, {
      players: FieldValue.arrayUnion(name), playerIds: FieldValue.arrayUnion(uid), [`roster.${uid}`]: name,
      [`openJoined.${uid}`]: true,
      openGame: {...b.openGame, missing: Math.max(0, left), ...(done ? {on: false, closedBy: "full", closedAt: stamp(now), keepRequests: full} : {})},
      full: o.noRoom(next),
    });
    tx.update(r.ref, {status: "approved", answeredAt: stamp(now)});
    tx.set(mineRef(db, uid, bookingId), {status: "approved", answeredAt: stamp(now)}, {merge: true});
    return {b, approved: true};
  });
  if (result.approved && result.place) {
    await push([uid], o.waitApprovedPush(result.b, bookingId, result.place));
    await note(db, uid, `אושרת · בהמתנה, מקום ${result.place}`,
      `${result.b.stadiumName} · ${result.b.date} ${result.b.time}. המשחק מלא: כשמתפנה מקום תיכנס אוטומטית.`, now);
    return {status: "waiting", place: result.place};
  }
  if (result.approved) {
    await push([uid], o.approvedPush(result.b, bookingId));
    await note(db, uid, "אושרת למשחק", `${result.b.stadiumName} · ${result.b.date} ${result.b.time}. ענה "מגיע" בחדר המשחק.`, now);
  } else {
    await push([uid], o.declinedPush(result.b, bookingId));
  }
  return {status: result.approved ? "approved" : "declined"};
}

/**
 * The organizer takes a player out of the game, or off its waiting list.
 * They can't come back in through a link or a request (removedIds).
 */
async function removePlayer(db, auth, {bookingId, uid}, now, {push, FieldValue} = {}) {
  const who = caller(auth);
  if (!goodId(uid)) throw new Refused("gone");
  const ref = bookingRef(db, bookingId);
  const b = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) throw new Refused("gone");
    const g = snap.data();
    if (g.userId !== who.uid) throw new Refused("not_organizer");
    if (uid === who.uid) throw new Refused("not_organizer");
    const ids = o.idsOf(g);
    const at = ids.indexOf(uid);
    const waiting = (g.waitIds || []).includes(uid);
    const offWaitlist = waiting ? {waitIds: FieldValue.arrayRemove(uid), [`waitNames.${uid}`]: FieldValue.delete(),
      [`waitOpen.${uid}`]: FieldValue.delete()} : {};
    if (at < 0 && waiting) {
      tx.update(ref, {...offWaitlist, removedIds: FieldValue.arrayUnion(uid),
        full: o.noRoom({...g, waitIds: (g.waitIds || []).filter((u) => u !== uid)})});
      return g;
    }
    if (at < 0) throw new Refused("not_in");
    // One name off the list: theirs from the roster, else the one at their place.
    const players = [...(g.players || [])];
    const name = (g.roster || {})[uid];
    const i = name !== undefined && players.includes(name) ? players.indexOf(name) : (at < players.length ? at : -1);
    if (i >= 0) players.splice(i, 1);
    tx.update(ref, {
      players, playerIds: ids.filter((id) => id !== uid),
      [`roster.${uid}`]: FieldValue.delete(), [`attending.${uid}`]: FieldValue.delete(), [`teams.${uid}`]: FieldValue.delete(),
      [`movedUp.${uid}`]: FieldValue.delete(), ...offWaitlist,
      removedIds: FieldValue.arrayUnion(uid),
    });
    return g;
  });
  await push([uid], o.removedPush(b, bookingId));
  return {status: "removed"};
}

/** Recounts a player's ban from their marks and the owner's suspension. */
function banFields(u, now) {
  const {until, reason} = o.banOf(u, now);
  return until ? {openBanUntil: new Date(until), openBanReason: reason} : {openBanUntil: null, openBanReason: null};
}

/**
 * After the game the organizer marks someone "didn't come" (or takes it
 * back). It lowers their attendance; for a player who came in through the
 * open game it also counts toward the ban (two in 30 days: 14 days).
 * Never the court's 3-no-show block (users.noShows).
 */
async function markNoShow(db, auth, {bookingId, uid, missed}, now, {push, FieldValue} = {}) {
  const who = caller(auth);
  if (!goodId(uid)) throw new Refused("gone");
  const ref = bookingRef(db, bookingId);
  const userRef = db.doc(`users/${uid}`);
  const result = await db.runTransaction(async (tx) => {
    const [snap, user] = await Promise.all([tx.get(ref), tx.get(userRef)]);
    if (!snap.exists) throw new Refused("gone");
    const b = snap.data();
    if (b.userId !== who.uid || uid === who.uid) throw new Refused("not_organizer");
    if (!o.idsOf(b).includes(uid)) throw new Refused("not_in");
    const start = startsAt(b, now);
    if (!start || o.ms(now) < start.getTime()) throw new Refused("not_started");
    if (o.ms(now) > start.getTime() + MARK_FOR) throw new Refused("mark_late");
    const on = missed === true;
    if (((b.missed || {})[uid] === true) === on) return {changed: false, b};
    tx.update(ref, {[`missed.${uid}`]: on ? true : FieldValue.delete()});
    if ((b.openJoined || {})[uid] === true) {
      const u = user.data() || {};
      const marks = (u.openNoShows || []).filter((m) => m.bookingId !== bookingId);
      if (on) marks.push({bookingId, gameAt: start, markedAt: stamp(now)});
      tx.set(userRef, {openNoShows: marks, ...banFields({...u, openNoShows: marks}, now)}, {merge: true});
    }
    return {changed: true, b, on};
  });
  if (result.changed && result.on) await push([uid], o.noShowPush(result.b, bookingId));
  return {missed: missed === true};
}

// ---------- reports ----------

/** A new report: the owner hears about it. [ownerUids]: () => uids. */
async function onReport(report, push, ownerUids) {
  const uids = await ownerUids(OWNER_EMAIL).catch(() => []);
  if (uids.length) await push(uids, o.reportPush(report));
}

/**
 * The owner handles a report; [suspend]: no requests to open games for 30
 * days (requests still waiting are cancelled).
 */
async function handleReport(db, auth, {reportId, suspend}, now, {push} = {}) {
  const who = caller(auth);
  if (who.email !== OWNER_EMAIL || !who.emailVerified) throw new Refused("not_owner");
  if (!goodId(reportId)) throw new Refused("gone");
  const ref = db.doc(`reports/${reportId}`);
  const result = await db.runTransaction(async (tx) => {
    const r = await tx.get(ref);
    if (!r.exists) throw new Refused("gone");
    const target = r.data().targetUid;
    const update = {status: "handled", handledAt: stamp(now)};
    if (suspend !== true) {
      tx.update(ref, update);
      return {target, until: null};
    }
    const userRef = db.doc(`users/${target}`);
    const u = (await tx.get(userRef)).data() || {};
    const until = new Date(o.ms(now) + o.SUSPEND);
    tx.set(userRef, {openSuspendedUntil: until, ...banFields({...u, openSuspendedUntil: until}, now)}, {merge: true});
    tx.update(ref, {...update, action: "suspend", suspendedUntil: until});
    return {target, until};
  });
  if (result.until) {
    const waiting = await db.collection(`users/${result.target}/join_requests`).where("status", "==", "pending").get();
    for (const d of waiting.docs) {
      await requestRef(db, d.id, result.target).set({status: "cancelled", answeredAt: stamp(now)}, {merge: true});
      await d.ref.set({status: "cancelled", answeredAt: stamp(now)}, {merge: true});
    }
    await push([result.target], o.suspendedPush(result.until));
  }
  return {status: "handled", suspended: !!result.until};
}

// ---------- every 15 minutes ----------

/**
 * Open games two hours from their start close (onBookingOpen does the
 * rest), and organizers missing players tomorrow hear it once.
 * [bookingsOn]: (["d/M"]) => bookings with ids; [tomorrow]: "d/M".
 */
async function openGamesTick(db, now, {push, bookingsOn, tomorrow}) {
  const due = await db.collection("open_games").where("status", "in", ["open", "full"])
    .where("startAt", "<=", new Date(o.ms(now) + o.CLOSES_BEFORE)).get();
  let closed = 0;
  for (const d of due.docs) {
    const ref = db.collection("bookings").doc(d.id);
    const snap = await ref.get();
    if (!snap.exists) {
      await dropCard(db, d.id);
      continue;
    }
    const b = snap.data();
    if (!o.openOn(b)) {
      // Filled up earlier: the requests it kept expire now.
      if (d.data().status === "full") await expirePending(db, d.id, b, now, push);
      await d.ref.set({status: "closed"}, {merge: true});
      continue;
    }
    await ref.update({openGame: {...b.openGame, on: false, closedBy: "time", closedAt: stamp(now)}});
    closed++;
  }
  // Two weeks after a game, nothing of its open game is kept.
  const old = await db.collection("open_games").where("status", "==", "closed")
    .where("startAt", "<=", new Date(o.ms(now) - KEEP_AFTER)).get();
  for (const d of old.docs) await dropCard(db, d.id, {mine: true});
  let nudged = 0;
  for (const b of await bookingsOn([tomorrow])) {
    if (!o.nudgeDue(b, now)) continue;
    await db.collection("bookings").doc(b.id).update({openNudgeSent: true});
    await push([b.userId], o.nudgePush(b, b.id));
    nudged++;
  }
  return {closed, nudged, dropped: old.size};
}

/**
 * Before an account is deleted (the app calls it first): the requests it
 * sent (messages, shared phones) and its own list, the players it blocked,
 * its wrong-code count, and its name on reports. The reports themselves
 * stay with the app's owner.
 */
async function forgetOpenGames(db, auth) {
  const {uid} = caller(auth);
  const asked = await db.collection(`users/${uid}/join_requests`).get();
  await Promise.all(asked.docs.map((d) => requestRef(db, d.id, uid).delete()));
  await db.recursiveDelete(db.collection(`users/${uid}/join_requests`));
  await db.recursiveDelete(db.collection(`users/${uid}/blocks`));
  await db.doc(`rate_limits/${uid}`).delete();
  const [sent, about] = await Promise.all([
    db.collection("reports").where("reporterId", "==", uid).get(),
    db.collection("reports").where("targetUid", "==", uid).get(),
  ]);
  await Promise.all([
    ...sent.docs.map((d) => d.ref.update({reporterName: ""})),
    ...about.docs.map((d) => d.ref.update({targetName: ""})),
  ]);
  return {requests: asked.size};
}

module.exports = {
  OWNER_EMAIL, MARK_FOR, courtInfo, setOpenGame, onBookingOpen, expirePending, requestToJoin, cancelRequest,
  answerRequest, removePlayer, markNoShow, onReport, handleReport, openGamesTick, banFields, forgetOpenGames, KEEP_AFTER,
};
