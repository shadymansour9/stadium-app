// Open games and server-only joins: security rules, against the Firestore
// emulator. Run from the project root:
//   firebase emulators:exec --only firestore --project demo-stadium "npm --prefix rules-test test"
//
// Who is in a game changes only through the server (functions/joins.js and
// functions/open_games.js). These tests check that no app can get around
// it: not with a booking id from booking_slots, not as the organizer, not
// as the court's admin or the owner. Everything an older app still does
// (answer, leave, delete the account) keeps working.
const fs = require("fs");
const path = require("path");
const {
  initializeTestEnvironment, assertFails, assertSucceeds,
} = require("@firebase/rules-unit-testing");
const {FieldValue} = require("firebase/compat/app").default.firestore;

const OWNER = "mansourshady69@gmail.com";
const TOKEN = "Abcdefghijklmnopqrstuv"; // 22 characters, as the app makes them

describe("open games and server-only joins", () => {
  let env;
  const member = (uid) => env.authenticatedContext(uid, {
    email: `${uid}@test.com`, email_verified: true, firebase: {sign_in_provider: "password"},
  }).firestore();
  const google = (email, uid = email) => env.authenticatedContext(uid, {
    email, email_verified: true, firebase: {sign_in_provider: "google.com"},
  }).firestore();
  const guest = () => env.authenticatedContext("guest1", {firebase: {sign_in_provider: "anonymous"}}).firestore();
  const owner = () => google(OWNER, "owner");
  const courtAdmin = () => google("admin1@test.com", "admin1");

  async function seed(data) {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      for (const [p, v] of Object.entries(data)) await db.doc(p).set(v);
    });
  }

  // dana booked; avi and moshe are in; rami knows the id from booking_slots.
  const game = {
    userId: "dana", userName: "Dana Levi", phone: "0501234567", stadiumId: "s1", stadiumName: "Court 1",
    date: "5/12", time: "18:00 - 20:00", maxPlayers: 14, bookingCode: "4821", joinToken: TOKEN,
    playerIds: ["dana", "avi", "moshe"], players: ["Dana", "Avi", "Moshe"],
    roster: {dana: "Dana", avi: "Avi", moshe: "Moshe"}, attending: {avi: "yes"},
  };
  const uncapped = {...game, maxPlayers: undefined};
  delete uncapped.maxPlayers;

  before(async () => {
    env = await initializeTestEnvironment({
      projectId: process.env.RULES_PROJECT || "demo-stadium",
      firestore: {rules: fs.readFileSync(path.join(__dirname, "..", "firestore.rules"), "utf8")},
    });
  });
  after(async () => env && env.cleanup());

  beforeEach(async () => {
    await env.clearFirestore();
    await seed({
      "venues/v1": {name: "Venue 1", connected: true},
      "stadiums/s1": {name: "Court 1", venueId: "v1"},
      "court_admins/admin1@test.com": {stadiumIds: ["s1"], venueIds: ["v1"]},
      "bookings/g1": game,
      "bookings/g2": uncapped,
      "booking_slots/g1": {stadiumId: "s1", date: "5/12", time: "18:00 - 20:00", players: ["Dana", "Avi", "Moshe"],
        playerIds: ["dana", "avi", "moshe"], userId: "dana", maxPlayers: 14},
    });
  });

  // The write every app version sends to join (lib/services/join_game.dart).
  const joinWrite = (uid, name) => ({
    players: FieldValue.arrayUnion(name), playerIds: FieldValue.arrayUnion(uid), [`roster.${uid}`]: name,
  });

  describe("joining: only the server puts a player in a game", () => {
    it("the booking id alone is not enough, with or without a player limit", async () => {
      await assertSucceeds(member("rami").doc("booking_slots/g1").get());
      await assertFails(member("rami").doc("bookings/g1").update(joinWrite("rami", "Rami")));
      await assertFails(member("rami").doc("bookings/g2").update(joinWrite("rami", "Rami")));
      await assertFails(member("rami").doc("bookings/g1").update({...joinWrite("rami", "Rami"), "attending.rami": "yes"}));
      await assertFails(member("rami").doc("bookings/g1").update({playerIds: FieldValue.arrayUnion("rami")}));
      await assertFails(member("rami").doc("bookings/g1").set({...game, playerIds: [...game.playerIds, "rami"]}));
    });

    it("the organizer can't add anyone, nor can the court's admin or the owner", async () => {
      await assertFails(member("dana").doc("bookings/g1").update(joinWrite("rami", "Rami")));
      await assertFails(member("dana").doc("bookings/g1").update({playerIds: FieldValue.arrayUnion("rami")}));
      await assertFails(courtAdmin().doc("bookings/g1").update(joinWrite("rami", "Rami")));
      await assertFails(owner().doc("bookings/g1").update(joinWrite("rami", "Rami")));
    });

    it("a player in the game can't bring a friend in, or swap themselves for one", async () => {
      await assertFails(member("avi").doc("bookings/g1").update(joinWrite("rami", "Rami")));
      await assertFails(member("avi").doc("bookings/g1").update({
        playerIds: ["dana", "moshe", "rami"], players: ["Dana", "Moshe", "Rami"],
      }));
      // A name added without an id is also a new player in the list.
      await assertFails(member("avi").doc("bookings/g1").update({players: FieldValue.arrayUnion("Rami")}));
    });

    it("guests can't join either", async () => {
      await assertFails(guest().doc("bookings/g1").update(joinWrite("guest1", "Guest")));
    });
  });

  describe("what older apps still do keeps working", () => {
    it("a player answers coming / maybe / not coming", async () => {
      for (const v of ["yes", "maybe", "no"]) await assertSucceeds(member("moshe").doc("bookings/g1").update({"attending.moshe": v}));
      await assertSucceeds(member("dana").doc("bookings/g1").update({"attending.dana": "yes"}));
    });

    it("a player leaves (the Join tab, My bookings, deleting the account)", async () => {
      const leave = (uid, name) => member(uid).doc("bookings/g1").update({
        players: FieldValue.arrayRemove(name), playerIds: FieldValue.arrayRemove(uid),
        [`roster.${uid}`]: FieldValue.delete(), [`attending.${uid}`]: FieldValue.delete(),
      });
      await assertSucceeds(leave("avi", "Avi"));
      await assertSucceeds(leave("moshe", "Moshe"));
      await assertFails(member("avi").doc("bookings/g1").get()); // out of the game
    });

    it("a player can't take someone else out", async () => {
      await assertFails(member("avi").doc("bookings/g1").update({
        players: FieldValue.arrayRemove("Moshe"), playerIds: FieldValue.arrayRemove("moshe"),
      }));
      await assertFails(member("dana").doc("bookings/g1").update({playerIds: FieldValue.arrayRemove("moshe")}));
    });

    it("the organizer still draws teams and the court still marks payment", async () => {
      await assertSucceeds(member("dana").doc("bookings/g1").update({teams: {dana: "A", avi: "B"}, teamSize: 5}));
      await assertSucceeds(courtAdmin().doc("bookings/g1").update({paymentStatus: "paid"}));
    });

    it("an older app's booking (no token) is still made, and a court's walk-in booking too", async () => {
      const mine = {userId: "rami", userName: "Rami", stadiumId: "s1", date: "6/12", time: "18:00 - 20:00",
        maxPlayers: 14, bookingCode: "1111", players: ["Rami"], playerIds: ["rami"], roster: {rami: "Rami"}};
      await assertSucceeds(member("rami").doc("bookings/n1").set(mine));
      await assertSucceeds(member("rami").doc("bookings/n2").set({...mine, joinToken: TOKEN}));
      await assertSucceeds(courtAdmin().doc("bookings/n3").set({userId: "manual", userName: "Walk in", stadiumId: "s1",
        date: "6/12", time: "20:00 - 22:00", maxPlayers: 14, players: ["Walk in"], isManual: true}));
    });
  });

  describe("a new booking", () => {
    const mine = {userId: "rami", userName: "Rami", stadiumId: "s1", date: "6/12", time: "18:00 - 20:00",
      maxPlayers: 14, players: ["Rami"], playerIds: ["rami"], roster: {rami: "Rami"}};

    it("starts with only its booker, under their own name", async () => {
      await assertFails(member("rami").doc("bookings/n1").set({...mine, playerIds: ["rami", "avi"], players: ["Rami", "Avi"]}));
      await assertFails(member("rami").doc("bookings/n1").set({...mine, playerIds: ["avi"]}));
      await assertFails(member("rami").doc("bookings/n1").set({...mine, userId: "avi"}));
    });

    it("may carry a real token, not a short or odd one", async () => {
      for (const bad of ["short", 12345, "x".repeat(65)]) await assertFails(member("rami").doc("bookings/n1").set({...mine, joinToken: bad}));
    });

    it("can't start open, with people let in, taken out or marked", async () => {
      for (const [k, v] of [["openGame", {on: true, missing: 3}], ["openJoined", {avi: true}], ["removedIds", ["avi"]],
        ["missed", {avi: true}], ["openNudgeSent", true]]) {
        await assertFails(member("rami").doc("bookings/n1").set({...mine, [k]: v}));
      }
    });
  });

  describe("the server's fields on a booking", () => {
    const fields = [["joinToken", "Z".repeat(22)], ["openGame", {on: true, missing: 3, note: ""}], ["openJoined", {rami: true}],
      ["removedIds", ["moshe"]], ["missed", {avi: true}], ["openNudgeSent", true],
      // The waiting list: who waits, their names, who asked through the open game, who moved up, full, the night's pushes.
      ["waitIds", ["rami"]], ["waitNames", {rami: "Rami"}], ["waitOpen", {rami: true}], ["movedUp", {avi: {pushed: true}}],
      ["full", false], ["waitPushDue", false]];

    it("nobody writes them from an app: the organizer, a player, the court's admin, the owner", async () => {
      for (const [k, v] of fields) {
        await assertFails(member("dana").doc("bookings/g1").update({[k]: v}));
        await assertFails(member("avi").doc("bookings/g1").update({[k]: v}));
        await assertFails(courtAdmin().doc("bookings/g1").update({[k]: v}));
        await assertFails(owner().doc("bookings/g1").update({[k]: v}));
      }
    });

    it("nor deletes them", async () => {
      await seed({"bookings/g3": {...game, openGame: {on: true, missing: 2, note: "Goalie"}, removedIds: ["x"], missed: {avi: true}}});
      for (const k of ["joinToken", "openGame", "removedIds", "missed"]) {
        await assertFails(member("dana").doc("bookings/g3").update({[k]: FieldValue.delete()}));
      }
    });
  });

  describe("the waiting list of a full game", () => {
    // Six of six: dana organizes, ziv said "not coming" and kim took the
    // spot (seven names, the limit is six); rami waits; full.
    const fullGame = {
      ...game, maxPlayers: 6, playerIds: ["dana", "avi", "moshe", "tal", "noa", "ziv", "kim"],
      players: ["Dana", "Avi", "Moshe", "Tal", "Noa", "Ziv", "Kim"],
      roster: {dana: "Dana", avi: "Avi", moshe: "Moshe", tal: "Tal", noa: "Noa", ziv: "Ziv", kim: "Kim"},
      attending: {dana: "yes", avi: "yes", moshe: "maybe", ziv: "no", kim: "yes"},
      waitIds: ["rami"], waitNames: {rami: "Rami"}, full: true,
    };
    beforeEach(async () => seed({"bookings/w1": fullGame}));

    it("who waits sees the game (the room shows their place) and finds it in My bookings; nobody else", async () => {
      await assertSucceeds(member("rami").doc("bookings/w1").get());
      await assertSucceeds(member("rami").collection("bookings").where("waitIds", "array-contains", "rami").get());
      await assertFails(member("lior").doc("bookings/w1").get());
      await assertFails(member("lior").collection("bookings").where("waitIds", "array-contains", "rami").get());
    });

    it("who waits can't write the game, nor put themselves in it", async () => {
      await assertFails(member("rami").doc("bookings/w1").update({"attending.rami": "yes"}));
      await assertFails(member("rami").doc("bookings/w1").update(joinWrite("rami", "Rami")));
      await assertFails(member("rami").doc("bookings/w1").update({waitIds: FieldValue.arrayRemove("rami")}));
    });

    it('"not coming" gave the spot away: while full, no way back by the answer (nor by clearing it)', async () => {
      for (const v of ["yes", "maybe"]) await assertFails(member("ziv").doc("bookings/w1").update({"attending.ziv": v}));
      await assertFails(member("ziv").doc("bookings/w1").update({"attending.ziv": FieldValue.delete()}));
      await assertSucceeds(member("ziv").doc("bookings/w1").update({"attending.ziv": "no"}));
      // The organizer too.
      await seed({"bookings/w2": {...fullGame, attending: {...fullGame.attending, dana: "no"}}});
      await assertFails(member("dana").doc("bookings/w2").update({"attending.dana": "yes"}));
      // Not full any more: the answer is enough.
      await seed({"bookings/w3": {...fullGame, full: false}});
      await assertSucceeds(member("ziv").doc("bookings/w3").update({"attending.ziv": "yes"}));
    });

    it("with more names than the limit, players still answer, leave and draw (older apps too)", async () => {
      await assertSucceeds(member("moshe").doc("bookings/w1").update({"attending.moshe": "yes"}));
      await assertSucceeds(member("kim").doc("bookings/w1").update({"attending.kim": "no"}));
      await assertSucceeds(member("ziv").doc("bookings/w1").update({
        players: FieldValue.arrayRemove("Ziv"), playerIds: FieldValue.arrayRemove("ziv"),
        "roster.ziv": FieldValue.delete(), "attending.ziv": FieldValue.delete(),
      }));
      await assertSucceeds(member("dana").doc("bookings/w1").update({teams: {dana: "A", avi: "B"}, teamSize: 5}));
      // Still nobody new.
      await assertFails(member("dana").doc("bookings/w1").update(joinWrite("lior", "Lior")));
      await assertFails(member("dana").doc("bookings/w1").update({maxPlayers: 8}));
    });
  });

  describe("open game cards and requests", () => {
    const card = {stadiumName: "Court 1", city: "Haifa", sport: "football", date: "5/12", time: "18:00 - 20:00",
      missing: 3, note: "Goalie", organizerId: "dana", organizerName: "Dana", status: "open"};
    const request = {uid: "rami", name: "Rami", message: "Goalie, I play every week", sharePhone: false, status: "pending"};
    beforeEach(async () => {
      await seed({
        "open_games/g1": card,
        "open_games/g1/requests/rami": request,
        "open_games/g1/requests/noa": {...request, uid: "noa", name: "Noa", sharePhone: true, phone: "0529999999"},
        "users/rami/join_requests/g1": {status: "pending", stadiumName: "Court 1"},
      });
    });

    it("anyone signed in sees the cards, guests too; no app writes them", async () => {
      await assertSucceeds(guest().doc("open_games/g1").get());
      await assertSucceeds(member("rami").collection("open_games").where("status", "==", "open").get());
      for (const db of [member("rami"), member("dana"), owner()]) {
        await assertFails(db.doc("open_games/g1").update({missing: 1}));
        await assertFails(db.doc("open_games/g9").set(card));
      }
    });

    it("a request: its player and the organizer see it, nobody else", async () => {
      await assertSucceeds(member("rami").doc("open_games/g1/requests/rami").get());
      await assertSucceeds(member("dana").doc("open_games/g1/requests/noa").get());
      await assertSucceeds(member("dana").collection("open_games/g1/requests").get());
      await assertSucceeds(member("dana").collection("open_games/g1/requests").where("status", "==", "pending").get());
      await assertFails(member("rami").doc("open_games/g1/requests/noa").get());
      await assertFails(member("rami").collection("open_games/g1/requests").get());
      await assertFails(member("avi").doc("open_games/g1/requests/noa").get());
      await assertFails(courtAdmin().doc("open_games/g1/requests/noa").get());
      await assertFails(guest().doc("open_games/g1/requests/rami").get());
    });

    it("requests are sent and answered only through the server", async () => {
      await assertFails(member("tal").doc("open_games/g1/requests/tal").set({...request, uid: "tal"}));
      await assertFails(member("rami").doc("open_games/g1/requests/rami").update({status: "cancelled"}));
      await assertFails(member("dana").doc("open_games/g1/requests/rami").update({status: "approved"}));
      await assertFails(member("dana").doc("open_games/g1/requests/rami").delete());
    });

    it("your own list of requests: only you read it, only the server writes it", async () => {
      await assertSucceeds(member("rami").doc("users/rami/join_requests/g1").get());
      await assertSucceeds(member("rami").collection("users/rami/join_requests").get());
      await assertFails(member("dana").doc("users/rami/join_requests/g1").get());
      await assertFails(member("rami").doc("users/rami/join_requests/g1").update({status: "approved"}));
      await assertFails(member("rami").doc("users/rami/join_requests/g2").set({status: "pending"}));
    });
  });

  describe("blocking", () => {
    it("you block and unblock a player; only you see your list", async () => {
      const block = member("dana").doc("users/dana/blocks/rami");
      await assertSucceeds(block.set({name: "Rami", at: FieldValue.serverTimestamp()}));
      await assertSucceeds(block.get());
      await assertSucceeds(member("dana").collection("users/dana/blocks").get());
      await assertFails(member("rami").doc("users/dana/blocks/rami").get());
      await assertFails(member("rami").collection("users/dana/blocks").get());
      await assertSucceeds(block.delete());
    });

    it("not for someone else's list, not yourself, not as a guest, only a name and the time", async () => {
      const at = FieldValue.serverTimestamp();
      await assertFails(member("rami").doc("users/dana/blocks/avi").set({name: "Avi", at}));
      await assertFails(member("dana").doc("users/dana/blocks/dana").set({name: "Dana", at}));
      await assertFails(guest().doc("users/guest1/blocks/rami").set({name: "Rami", at}));
      await assertFails(member("dana").doc("users/dana/blocks/rami").set({name: "Rami", at, reason: "x"}));
      await assertFails(member("dana").doc("users/dana/blocks/rami").set({name: "Rami", at: "yesterday"}));
      await assertFails(member("dana").doc("users/dana/blocks/rami").set({name: "R".repeat(41), at}));
    });
  });

  describe("reports", () => {
    const report = () => ({reporterId: "dana", reporterName: "Dana", targetUid: "rami", targetName: "Rami",
      reason: "abuse", text: "Rude in the chat", where: "request", bookingId: "g1", status: "open",
      createdAt: FieldValue.serverTimestamp()});

    it("a player reports another; only the owner sees reports", async () => {
      await assertSucceeds(member("dana").collection("reports").add(report()));
      await assertSucceeds(member("dana").collection("reports").add({...report(), reason: "no_show", text: "", where: "player"}));
      await assertSucceeds(owner().collection("reports").get());
      await assertFails(member("dana").collection("reports").get());
      await assertFails(courtAdmin().collection("reports").get());
    });

    it("refused: for someone else, about yourself, made-up reasons, 'other' with no words, long text, extra fields", async () => {
      await assertFails(member("avi").collection("reports").add(report()));
      await assertFails(member("rami").collection("reports").add({...report(), reporterId: "rami"}));
      await assertFails(member("dana").collection("reports").add({...report(), reason: "ugly"}));
      await assertFails(member("dana").collection("reports").add({...report(), reason: "other", text: ""}));
      await assertFails(member("dana").collection("reports").add({...report(), text: "x".repeat(501)}));
      await assertFails(member("dana").collection("reports").add({...report(), phone: "050"}));
      await assertFails(member("dana").collection("reports").add({...report(), status: "handled"}));
      await assertFails(member("dana").collection("reports").add({...report(), where: "home"}));
      await assertFails(member("dana").collection("reports").add({...report(), createdAt: "now"}));
      await assertFails(guest().collection("reports").add({...report(), reporterId: "guest1"}));
    });

    it("the owner marks a report handled, and changes nothing else", async () => {
      await seed({"reports/r1": {...report(), createdAt: new Date()}});
      await assertSucceeds(owner().doc("reports/r1").update({status: "handled", handledAt: FieldValue.serverTimestamp()}));
      await assertFails(owner().doc("reports/r1").update({text: "changed"}));
      await assertFails(owner().doc("reports/r1").update({status: "deleted"}));
      await assertFails(member("dana").doc("reports/r1").update({status: "handled"}));
    });
  });

  describe("the server's counters", () => {
    it("nobody reads or writes the code tries", async () => {
      await assertFails(member("rami").doc("rate_limits/rami").get());
      await assertFails(member("rami").doc("rate_limits/rami").set({fails: []}));
      await assertFails(owner().doc("rate_limits/rami").get());
    });

    it("a player can't clear their no-shows or ban, or start with them", async () => {
      await seed({"users/rami": {name: "Rami", openNoShows: [new Date()], openSuspendedUntil: new Date(), openBanUntil: new Date(),
        openBanReason: "no_shows", noShows: 1}});
      for (const k of ["openNoShows", "openSuspendedUntil", "openBanUntil", "openBanReason", "noShows"]) {
        await assertFails(member("rami").doc("users/rami").update({[k]: FieldValue.delete()}));
      }
      await assertSucceeds(member("rami").doc("users/rami").update({city: "Haifa"}));
      for (const [k, v] of [["openNoShows", []], ["openSuspendedUntil", null], ["openBanUntil", null], ["openBanReason", ""], ["noShows", 0]]) {
        await assertFails(member("tal").doc("users/tal").set({name: "Tal", [k]: v}));
      }
      await assertSucceeds(member("tal").doc("users/tal").set({name: "Tal", city: "Acre"}));
    });
  });
});
