// Venues that aren't connected: nobody books there (or asks for a fixed
// slot, or waits for a time), and players organize their own games instead.
// Run from the project root:
//   firebase emulators:exec --only firestore --project demo-stadium "npm --prefix rules-test test"
const fs = require("fs");
const path = require("path");
const {
  initializeTestEnvironment, assertFails, assertSucceeds,
} = require("@firebase/rules-unit-testing");
const {FieldValue} = require("firebase/compat/app").default.firestore;

const OWNER = "mansourshady69@gmail.com";
const TOKEN = "Abcdefghijklmnopqrstuv";
const ID = "abcdefghij0123456789"; // as Firestore makes them

describe("venues that aren't connected", () => {
  let env;
  const member = (uid) => env.authenticatedContext(uid, {
    email: `${uid}@test.com`, email_verified: true, firebase: {sign_in_provider: "password"},
  }).firestore();
  const google = (email, uid = email) => env.authenticatedContext(uid, {
    email, email_verified: true, firebase: {sign_in_provider: "google.com"},
  }).firestore();
  const guest = () => env.authenticatedContext("guest1", {firebase: {sign_in_provider: "anonymous"}}).firestore();

  const booking = (stadiumId, more = {}) => ({
    userId: "dana", userName: "Dana Levi", phone: "0501234567", stadiumId, stadiumName: "Court",
    date: "5/12", time: "18:00 - 20:00", price: "₪300/2h", maxPlayers: 14, bookingCode: "4821", joinToken: TOKEN,
    players: ["Dana Levi"], playerIds: ["dana"], roster: {dana: "Dana Levi"}, createdAt: "2026-12-01T10:00:00", ...more,
  });
  const ownGame = (more = {}) => {
    const g = {...booking(""), ownGame: true, placeId: "off1", ...more};
    delete g.price;
    delete g.phone;
    for (const k of Object.keys(g)) if (g[k] === undefined) delete g[k];
    return g;
  };

  before(async () => {
    env = await initializeTestEnvironment({
      projectId: process.env.RULES_PROJECT || "demo-stadium",
      firestore: {rules: fs.readFileSync(path.join(__dirname, "..", "firestore.rules"), "utf8")},
    });
  });
  after(async () => env && env.cleanup());
  beforeEach(async () => {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      const data = {
        "venues/on": {name: "On", connected: true}, "stadiums/on1": {name: "On 1", venueId: "on", pricePerHour: 150},
        "venues/off": {name: "Off", connected: false}, "stadiums/off1": {name: "Off 1", venueId: "off", pricePerHour: 150},
        // As every live venue is today: no field at all.
        "venues/old": {name: "Old"}, "stadiums/old1": {name: "Old 1", venueId: "old", pricePerHour: 150},
        "stadiums/gone1": {name: "Gone", venueId: "off", active: false},
        "court_admins/admin1@test.com": {stadiumIds: ["off1", "on1"], venueIds: ["off", "on"]},
        "bookings/legacy": booking("old1", {playerIds: ["dana", "avi"], players: ["Dana Levi", "Avi"], roster: {dana: "Dana Levi", avi: "Avi"}}),
        "bookings/own": ownGame({playerIds: ["dana", "avi"], players: ["Dana Levi", "Avi"], roster: {dana: "Dana Levi", avi: "Avi"}}),
      };
      for (const [p, v] of Object.entries(data)) await db.doc(p).set(v);
    });
  });

  it("a player books only where the venue is connected", async () => {
    const db = member("dana");
    await assertSucceeds(db.doc("bookings/on1_5-12_18:00").set(booking("on1")));
    await assertFails(db.doc("bookings/off1_5-12_18:00").set(booking("off1")));
    await assertFails(db.doc("bookings/old1_5-12_18:00").set(booking("old1")));
  });

  it("no way around it: no court, an unknown court, another court in placeId", async () => {
    const db = member("dana");
    await assertFails(db.doc("bookings/x1").set(booking("")));
    await assertFails(db.doc("bookings/x2").set(booking("nope")));
    await assertFails(db.doc("bookings/x3").set(booking("off1", {placeId: "on1"})));
    await assertFails(db.doc(`bookings/${ID}`).set(booking("off1", {ownGame: true, placeId: "off1"})));
  });

  it("the venue's admin and the owner still add bookings by hand", async () => {
    const manual = (id) => booking(id, {userId: "manual", playerIds: [], isManual: true, joinToken: undefined});
    const clean = (o) => JSON.parse(JSON.stringify(o));
    await assertSucceeds(google("admin1@test.com", "admin1").doc("bookings/m1").set(clean(manual("off1"))));
    await assertSucceeds(google(OWNER, "owner").doc("bookings/m2").set(clean(manual("old1"))));
  });

  it("no fixed weekly request and no waiting for a time there", async () => {
    const db = member("dana");
    const req = (stadiumId) => ({stadiumId, userId: "dana", status: "pending", dayOfWeek: 1, time: "18:00 - 20:00"});
    await assertSucceeds(db.collection("fixed_requests").add(req("on1")));
    await assertFails(db.collection("fixed_requests").add(req("off1")));
    await assertFails(db.collection("fixed_requests").add(req("old1")));
    const wait = (stadiumId) => ({stadiumId, userId: "dana", date: "5/12", time: "18:00 - 20:00"});
    await assertSucceeds(db.doc("waitlist/dana_on1").set(wait("on1")));
    await assertFails(db.doc("waitlist/dana_off1").set(wait("off1")));
    await assertFails(db.doc("waitlist/dana_old1").set(wait("old1")));
  });

  it("a player organizes their own game at a court that isn't connected", async () => {
    await assertSucceeds(member("dana").doc(`bookings/${ID}`).set(ownGame()));
    await assertSucceeds(member("dana").doc("bookings/bbcdefghij0123456789").set(ownGame({placeId: "old1"})));
    await assertFails(guest().doc("bookings/cbcdefghij0123456789").set(ownGame({userId: "guest1", playerIds: ["guest1"]})));
    await assertFails(member("avi").doc("bookings/dbcdefghij0123456789").set(ownGame()));
  });

  it("also after three no-shows: that's between them and a court that takes bookings", async () => {
    await env.withSecurityRulesDisabled((ctx) => ctx.firestore().doc("users/dana").set({noShows: 3}));
    await assertFails(member("dana").doc("bookings/on1_5-12_18:00").set(booking("on1")));
    await assertSucceeds(member("dana").doc(`bookings/${ID}`).set(ownGame()));
  });

  it("an own game is never at a connected, removed or unknown court, and has no price", async () => {
    const db = member("dana");
    const at = (data, id = ID) => db.doc(`bookings/${id}`).set(data);
    await assertFails(at(ownGame({placeId: "on1"})));
    await assertFails(at(ownGame({placeId: "gone1"})));
    await assertFails(at(ownGame({placeId: "nope"})));
    await assertFails(at(ownGame({placeId: undefined})));
    await assertFails(at(ownGame({placeId: 7})));
    await assertFails(at(ownGame({placeCity: "Haifa"}))); // the court has its own
    await assertFails(at({...ownGame(), price: "₪300"}));
    await assertFails(at({...ownGame(), priceAmount: 300}));
    await assertFails(at({...ownGame(), payMethod: "cash"}));
    await assertFails(at(ownGame({maxPlayers: 31})));
    await assertFails(at(ownGame({maxPlayers: undefined})));
    // Nobody else in it from the start, nor an id that is a court's time slot.
    await assertFails(at(ownGame({playerIds: ["dana", "avi"]})));
    await assertFails(at(ownGame(), "on1_5-12_18:00"));
  });

  it("a player types the place: one line of 2 to 60 characters, maybe a city", async () => {
    const db = member("dana");
    let n = 0;
    const at = (more) => db.doc(`bookings/${String(n++).padStart(20, "t")}`).set(ownGame({placeId: "", ...more}));
    await assertSucceeds(at({stadiumName: "המגרש ליד בית הספר"}));
    await assertSucceeds(at({stadiumName: "גן", placeCity: "Haifa"}));
    await assertSucceeds(at({stadiumName: "א".repeat(60)}));
    for (const stadiumName of [undefined, "", "א", "  ", " גן", "גן ", "שורה\nשורה", "א".repeat(61), 12, ["x"]]) await assertFails(at({stadiumName}));
    for (const placeCity of ["", 5, "x".repeat(41)]) await assertFails(at({stadiumName: "גן", placeCity}));
    // The rest as at a court.
    await assertFails(at({stadiumName: "גן", priceAmount: 300}));
    await assertFails(at({stadiumName: "גן", maxPlayers: 31}));
    await assertFails(at({stadiumName: "גן", stadiumId: "off1"}));
    await assertFails(at({stadiumName: "גן", userId: "avi"}));
    await assertFails(db.doc("bookings/on1_5-12_18:00").set(ownGame({placeId: "", stadiumName: "גן"})));
    await assertFails(guest().doc(`bookings/${ID}`).set(ownGame({placeId: "", stadiumName: "גן", userId: "guest1", playerIds: ["guest1"]})));
    // Not a way to book a court without one.
    await assertFails(db.doc("bookings/x9").set({...booking(""), placeCity: "Haifa"}));
    await assertFails(db.doc("bookings/on1_6-12_18:00").set({...booking("on1"), placeCity: "Haifa"}));
  });

  it("the typed place stays as it was made; the room works as usual", async () => {
    const typed = ownGame({placeId: "", stadiumName: "גן", placeCity: "Haifa", playerIds: ["dana", "avi"],
      players: ["Dana Levi", "Avi"], roster: {dana: "Dana Levi", avi: "Avi"}});
    await env.withSecurityRulesDisabled((ctx) => ctx.firestore().doc(`bookings/${ID}`).set(typed));
    const mine = member("dana").doc(`bookings/${ID}`);
    for (const change of [{stadiumName: "x".repeat(500)}, {stadiumName: "גן אחר"}, {placeCity: "Eilat"}, {placeId: "on1"}, {placeCity: FieldValue.delete()}]) {
      await assertFails(mine.update(change));
    }
    await assertSucceeds(member("avi").doc(`bookings/${ID}`).update({"attending.avi": "yes"}));
    await assertSucceeds(mine.update({teams: {dana: "A", avi: "B"}, teamSize: 5, drawnAt: FieldValue.serverTimestamp()}));
    await assertFails(member("rami").doc(`bookings/${ID}`).get());
    await assertFails(google("admin1@test.com", "admin1").doc(`bookings/${ID}`).get());
    await assertSucceeds(mine.delete());
  });

  it("the public copies: a court's taken times are listed, players' own games open only by id", async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await ctx.firestore().doc("booking_slots/s1").set({stadiumId: "on1", date: "5/12", time: "18:00 - 20:00"});
      await ctx.firestore().doc("booking_slots/own").set({stadiumId: "", ownGame: true, stadiumName: "גן", date: "5/12"});
    });
    for (const db of [member("rami"), guest()]) {
      const slots = db.collection("booking_slots");
      await assertSucceeds(slots.where("stadiumId", "==", "on1").get());
      await assertSucceeds(slots.where("stadiumId", "==", "on1").where("date", "==", "5/12").get());
      await assertSucceeds(slots.where("stadiumId", "==", "on1").where("date", "==", "5/12").where("time", "==", "18:00 - 20:00").get());
      await assertSucceeds(slots.doc("own").get());
      await assertSucceeds(slots.doc("nope").get());
      await assertFails(slots.get());
      await assertFails(slots.where("stadiumId", "==", "").get());
      await assertFails(slots.where("ownGame", "==", true).get());
      await assertFails(slots.where("date", "==", "5/12").get());
    }
    await assertSucceeds(google(OWNER, "owner").collection("booking_slots").get());
  });

  it("the court's admin never sees the game; its players do", async () => {
    await assertFails(google("admin1@test.com", "admin1").doc("bookings/own").get());
    await assertFails(member("rami").doc("bookings/own").get());
    await assertSucceeds(member("avi").doc("bookings/own").get());
    await assertSucceeds(member("dana").doc("bookings/own").get());
  });

  it("a game can't be moved onto a court", async () => {
    const own = member("dana").doc("bookings/own");
    await assertFails(own.update({stadiumId: "on1"}));
    await assertFails(own.update({stadiumId: "off1"}));
    await assertFails(own.update({placeId: "on1"}));
    await assertFails(own.update({ownGame: false}));
    await assertFails(own.update({ownGame: FieldValue.delete()}));
    await assertFails(google("admin1@test.com", "admin1").doc("bookings/legacy").update({stadiumId: "off1"}));
  });

  it("the match room works in both: answers, teams, leaving, cancelling", async () => {
    for (const id of ["own", "legacy"]) {
      await assertSucceeds(member("avi").doc(`bookings/${id}`).update({"attending.avi": "yes"}));
      await assertSucceeds(member("dana").doc(`bookings/${id}`).update({teams: {dana: "A", avi: "B"}, teamSize: 5, drawnAt: FieldValue.serverTimestamp()}));
      await assertSucceeds(member("avi").doc(`bookings/${id}/votes/avi`).set({for: "dana", at: "2026-12-05"}));
      await assertSucceeds(member("avi").doc(`bookings/${id}`).update({
        players: FieldValue.arrayRemove("Avi"), playerIds: FieldValue.arrayRemove("avi"),
        "roster.avi": FieldValue.delete(), "attending.avi": FieldValue.delete(),
      }));
      await assertSucceeds(member("dana").doc(`bookings/${id}`).delete());
    }
  });

  it("only the app's owner connects a venue or marks photos as their own", async () => {
    const admin = google("admin1@test.com", "admin1");
    await assertFails(admin.doc("venues/off").update({connected: true}));
    await assertFails(admin.doc("venues/off").update({connected: true, hasTraining: true}));
    await assertSucceeds(admin.doc("venues/off").update({hasTraining: true}));
    await assertFails(admin.doc("stadiums/off1").update({ownPhotos: true}));
    await assertFails(admin.doc("stadiums/off1").update({venueId: "on"}));
    await assertFails(member("dana").doc("venues/off").update({connected: true}));
    await assertSucceeds(google(OWNER, "owner").doc("venues/off").set({connected: true}, {merge: true}));
    await assertSucceeds(google(OWNER, "owner").doc("stadiums/off1").set({ownPhotos: true}, {merge: true}));
  });
});
