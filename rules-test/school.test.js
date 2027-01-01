// Kids school: security rules + the registration transaction, against the
// Firestore emulator. Run from the project root:
//   firebase emulators:exec --only firestore --project demo-stadium "npm --prefix rules-test test"
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const {
  initializeTestEnvironment, assertFails, assertSucceeds,
} = require("@firebase/rules-unit-testing");

const OWNER = "mansourshady69@gmail.com";
let env;

const parent = (n) => env.authenticatedContext(`parent${n}`, {
  email: `parent${n}@test.com`, email_verified: true, firebase: {sign_in_provider: "password"},
}).firestore();
const admin = (email, uid = email) => env.authenticatedContext(uid, {
  email, email_verified: true, firebase: {sign_in_provider: "password"},
}).firestore();

async function seed(data) {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    for (const [p, v] of Object.entries(data)) await db.doc(p).set(v);
  });
}

/**
 * The app's registration: a transaction (seat while there is room, else the
 * waitlist), tried again when a parallel registration made our read stale.
 * Firestore may report that race as permission-denied (the rules saw the
 * newer seat count) rather than as a transaction conflict, so the app retries
 * on both. Capacity holds either way; the retry only spares the parent an error.
 */
async function register(db, args, tries = 8) {
  for (let i = 0; ; i++) {
    try {
      return await registerOnce(db, args);
    } catch (e) {
      const retry = /permission|aborted|contention|precondition/i.test(String(e.code || e.message));
      if (!retry || i >= tries - 1) throw e;
      await new Promise((r) => setTimeout(r, 20 + Math.random() * 80));
    }
  }
}

async function registerOnce(db, {uid, regId, childId, groupId = "g1", planId = "p1", price = 200, sessions = 0}) {
  return db.runTransaction(async (tx) => {
    const gRef = db.doc(`school_groups/${groupId}`);
    const g = (await tx.get(gRef)).data();
    const regRef = db.doc(`school_registrations/${regId}`);
    const base = {
      venueId: "v1", groupId, childId, planId, price, sessionsLeft: sessions,
      parentUserId: uid, paymentStatus: "unpaid", amountPaid: 0,
    };
    if ((g.seatCount || 0) < g.capacity) {
      tx.set(regRef, {...base, status: "pending", holdsSeat: true});
      tx.update(gRef, {seatCount: (g.seatCount || 0) + 1, lastSeatReg: regId});
      return "seat";
    }
    tx.set(regRef, {...base, status: "waitlisted", holdsSeat: false});
    return "waitlist";
  });
}

before(async () => {
  env = await initializeTestEnvironment({
    projectId: process.env.RULES_PROJECT || "demo-stadium",
    firestore: {rules: fs.readFileSync(path.join(__dirname, "..", "firestore.rules"), "utf8")},
  });
});
after(async () => env && env.cleanup());

beforeEach(async () => {
  await env.clearFirestore();
  const docs = {
    "venues/v1": {name: "V1", hasTraining: true, license: {modules: {kids_school: true}, status: "active"}},
    "venues/v2": {name: "V2", license: {modules: {kids_school: true}, status: "active"}},
    "court_admins/admin1@test.com": {stadiumIds: ["s1"], venueIds: ["v1"]},
    "court_admins/admin2@test.com": {stadiumIds: ["s2"], venueIds: ["v2"]},
    "school_plans/p1": {venueId: "v1", type: "monthly", price: 200, sessions: 0},
    "school_plans/p10": {venueId: "v1", type: "punch", price: 500, sessions: 10},
    "school_coaches/c1": {venueId: "v1", name: "Coach One", email: "coach1@test.com", active: true},
    "school_coaches/c2": {venueId: "v1", name: "Coach Two", email: "coach2@test.com", active: true},
    "school_groups/g1": {venueId: "v1", coachId: "c1", capacity: 5, seatCount: 0},
    "school_groups/g2": {venueId: "v1", coachId: "c2", capacity: 5, seatCount: 0},
  };
  for (let i = 0; i < 20; i++) docs[`children/k${i}`] = {parentUserId: `parent${i}`, name: `Kid ${i}`, birthDate: "2016-01-01"};
  await seed(docs);
});

describe("capacity", () => {
  it("20 parents at once into a group of 5: exactly 5 seats, 15 on the waitlist", async () => {
    const results = await Promise.all([...Array(20).keys()].map((i) =>
      register(parent(i), {uid: `parent${i}`, regId: `r${i}`, childId: `k${i}`})));
    assert.strictEqual(results.filter((r) => r === "seat").length, 5);
    assert.strictEqual(results.filter((r) => r === "waitlist").length, 15);
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      assert.strictEqual((await db.doc("school_groups/g1").get()).data().seatCount, 5);
      const regs = await db.collection("school_registrations").where("holdsSeat", "==", true).get();
      assert.strictEqual(regs.size, 5);
    });
  });

  it("a parent cannot raise the seat count without a new registration of theirs", async () => {
    await assertFails(parent(0).doc("school_groups/g1").update({seatCount: 1, lastSeatReg: "nope"}));
  });

  it("a parent cannot take a seat past capacity even by writing directly", async () => {
    await seed({"school_groups/g1": {venueId: "v1", coachId: "c1", capacity: 1, seatCount: 1}});
    const db = parent(0);
    const batch = db.batch();
    batch.set(db.doc("school_registrations/rx"), {
      venueId: "v1", groupId: "g1", childId: "k0", planId: "p1", price: 200, sessionsLeft: 0,
      parentUserId: "parent0", paymentStatus: "unpaid", amountPaid: 0, status: "pending", holdsSeat: true,
    });
    batch.update(db.doc("school_groups/g1"), {seatCount: 2, lastSeatReg: "rx"});
    await assertFails(batch.commit());
  });

  it("a pending registration must take its seat in the same write", async () => {
    await assertFails(parent(0).doc("school_registrations/r0").set({
      venueId: "v1", groupId: "g1", childId: "k0", planId: "p1", price: 200, sessionsLeft: 0,
      parentUserId: "parent0", paymentStatus: "unpaid", amountPaid: 0, status: "pending", holdsSeat: true,
    }));
  });
});

describe("registration integrity", () => {
  it("price and punch sessions must match the plan", async () => {
    await assertFails(registerOnce(parent(0), {uid: "parent0", regId: "r0", childId: "k0", price: 1}));
    await assertFails(registerOnce(parent(0), {uid: "parent0", regId: "r0", childId: "k0", planId: "p10", price: 500, sessions: 99}));
    await assertSucceeds(register(parent(0), {uid: "parent0", regId: "r0", childId: "k0", planId: "p10", price: 500, sessions: 10}));
  });

  it("not into an inactive group or with an inactive plan", async () => {
    await seed({
      "school_groups/g1": {venueId: "v1", coachId: "c1", capacity: 5, seatCount: 0, active: false},
      "school_plans/p2": {venueId: "v1", type: "monthly", price: 150, sessions: 0, active: false},
    });
    await assertFails(registerOnce(parent(0), {uid: "parent0", regId: "r0", childId: "k0"}));
    await assertFails(registerOnce(parent(0), {uid: "parent0", regId: "r1", childId: "k0", groupId: "g2", planId: "p2", price: 150}));
    await assertSucceeds(registerOnce(parent(0), {uid: "parent0", regId: "r2", childId: "k0", groupId: "g2"}));
  });

  it("only for your own child", async () => {
    await assertFails(registerOnce(parent(0), {uid: "parent0", regId: "r0", childId: "k1"}));
  });

  it("a parent cannot mark their registration paid", async () => {
    const db = parent(0);
    await assertFails(db.doc("school_registrations/r0").set({
      venueId: "v1", groupId: "g1", childId: "k0", planId: "p1", price: 200, sessionsLeft: 0,
      parentUserId: "parent0", paymentStatus: "paid", amountPaid: 200, status: "waitlisted", holdsSeat: false,
    }));
    await register(db, {uid: "parent0", regId: "r1", childId: "k0"});
    await assertFails(db.doc("school_registrations/r1").update({paymentStatus: "paid"}));
    await assertFails(db.doc("school_registrations/r1/payments/x").set({amount: 200}));
  });

  it("a parent can cancel and give the seat back", async () => {
    const db = parent(0);
    await register(db, {uid: "parent0", regId: "r0", childId: "k0"});
    await assertSucceeds(db.runTransaction(async (tx) => {
      const g = (await tx.get(db.doc("school_groups/g1"))).data();
      tx.update(db.doc("school_registrations/r0"), {status: "cancelled", holdsSeat: false, cancelledAt: "now"});
      tx.update(db.doc("school_groups/g1"), {seatCount: g.seatCount - 1, lastSeatReg: "r0"});
    }));
  });
});

describe("who sees what", () => {
  beforeEach(async () => {
    await register(parent(0), {uid: "parent0", regId: "r0", childId: "k0"});
    await register(parent(1), {uid: "parent1", regId: "r1", childId: "k1", groupId: "g2"});
    await parent(0).doc("school_registrations/r0/private/medical").set({notes: "asthma"});
  });

  it("parents see only their own children and registrations", async () => {
    await assertSucceeds(parent(0).doc("children/k0").get());
    await assertFails(parent(0).doc("children/k1").get());
    await assertSucceeds(parent(0).doc("school_registrations/r0").get());
    await assertFails(parent(0).doc("school_registrations/r1").get());
    await assertFails(parent(1).doc("school_registrations/r0/private/medical").get());
  });

  it("a coach sees only their groups, and only moves the punch count", async () => {
    const coach1 = admin("coach1@test.com");
    await assertSucceeds(coach1.doc("school_registrations/r0").get());
    await assertSucceeds(coach1.doc("school_registrations/r0/private/medical").get());
    await assertFails(coach1.doc("school_registrations/r1").get());
    await assertSucceeds(coach1.doc("school_registrations/r0").update({sessionsLeft: 0}));
    await assertFails(coach1.doc("school_registrations/r0").update({paymentStatus: "paid"}));
    await assertSucceeds(coach1.doc("school_sessions/g1_2026-12-02").set({venueId: "v1", groupId: "g1", attendance: {r0: true}}));
    await assertFails(coach1.doc("school_sessions/g2_2026-12-02").set({venueId: "v1", groupId: "g2", attendance: {}}));
  });

  it("an inactive coach loses access", async () => {
    await seed({"school_coaches/c1": {venueId: "v1", name: "Coach One", email: "coach1@test.com", active: false}});
    await assertFails(admin("coach1@test.com").doc("school_registrations/r0").get());
  });

  it("venue admins only for their venue; the owner everywhere", async () => {
    await assertSucceeds(admin("admin1@test.com").doc("school_registrations/r0").get());
    await assertSucceeds(admin("admin1@test.com").doc("school_registrations/r0/payments/p").set({amount: 200, method: "cash"}));
    await assertFails(admin("admin2@test.com").doc("school_registrations/r0").get());
    await assertFails(admin("admin2@test.com").doc("school_groups/g9").set({venueId: "v1", capacity: 5, seatCount: 0}));
    await assertSucceeds(admin(OWNER).doc("school_registrations/r0").get());
  });

  it("only the venue admin records a payment; the parent sees it", async () => {
    const pay = (db) => db.runTransaction(async (tx) => {
      const rRef = db.doc("school_registrations/r0");
      const r = (await tx.get(rRef)).data();
      tx.set(rRef.collection("payments").doc("pay1"), {amount: 200, method: "cash", provider: "manual", month: "2026-12"});
      tx.update(rRef, {amountPaid: (r.amountPaid || 0) + 200, paidMonths: {"2026-12": 200}, paymentStatus: "paid"});
    });
    await assertFails(pay(admin("coach1@test.com")));
    await assertFails(pay(parent(0)));
    await assertSucceeds(pay(admin("admin1@test.com")));
    await assertSucceeds(parent(0).doc("school_registrations/r0/payments/pay1").get());
    await assertFails(parent(1).doc("school_registrations/r0/payments/pay1").get());
  });

  it("an unverified email gets nothing", async () => {
    const db = env.authenticatedContext("x", {email: "admin1@test.com", email_verified: false, firebase: {sign_in_provider: "password"}}).firestore();
    await assertFails(db.doc("school_registrations/r0").get());
  });

  it("the venue admin opens groups empty and edits them without touching seats", async () => {
    const a = admin("admin1@test.com");
    await assertSucceeds(a.doc("school_groups/g5").set({venueId: "v1", capacity: 10, seatCount: 0, days: [7, 3]}));
    await assertFails(a.doc("school_groups/g6").set({venueId: "v1", capacity: 10, seatCount: 3}));
    await assertSucceeds(a.doc("school_groups/g1").update({capacity: 8, startTime: "17:00", coachId: "c2"}));
    await assertFails(a.doc("school_groups/g1").update({venueId: "v2"}));
  });

  it("the venue admin can look up a group's waitlist", async () => {
    await assertSucceeds(admin("admin1@test.com").collection("school_registrations")
        .where("venueId", "==", "v1").where("groupId", "==", "g1").where("status", "==", "waitlisted").limit(1).get());
    await assertFails(admin("admin2@test.com").collection("school_registrations")
        .where("venueId", "==", "v1").where("groupId", "==", "g1").get());
  });

  it("the venue admin turns the school on and off, nothing else", async () => {
    await assertSucceeds(admin("admin1@test.com").doc("venues/v1").update({hasTraining: false}));
    await assertFails(admin("admin1@test.com").doc("venues/v1").update({name: "x"}));
    await assertFails(admin("admin2@test.com").doc("venues/v1").update({hasTraining: false}));
  });
});

describe("coach decisions", () => {
  // The app's decision: status + seat in one transaction.
  const decide = (db, regId, status, uid = "coach1@test.com", touchGroup = true) => db.runTransaction(async (tx) => {
    const rRef = db.doc(`school_registrations/${regId}`);
    const r = (await tx.get(rRef)).data();
    const gRef = db.doc(`school_groups/${r.groupId}`);
    const g = (await tx.get(gRef)).data();
    const now = status === "approved";
    tx.update(rRef, {status, holdsSeat: now, decidedBy: uid, decidedAt: "now"});
    if (touchGroup && now !== r.holdsSeat) tx.update(gRef, {seatCount: g.seatCount + (now ? 1 : -1), lastSeatReg: regId});
  });
  const coach = () => admin("coach1@test.com");

  beforeEach(async () => {
    await seed({"school_groups/g1": {venueId: "v1", coachId: "c1", capacity: 1, seatCount: 0}});
    await register(parent(0), {uid: "parent0", regId: "r0", childId: "k0"}); // seat
    await register(parent(1), {uid: "parent1", regId: "r1", childId: "k1"}); // waitlist
  });

  it("approves a pending sign-up", async () => {
    await assertSucceeds(decide(coach(), "r0", "approved"));
  });

  it("can't bring a child up from the waitlist while the group is full", async () => {
    await assertFails(decide(coach(), "r1", "approved"));
  });

  it("rejecting gives the seat back, then the waiting child gets it", async () => {
    await assertFails(decide(coach(), "r0", "rejected", "coach1@test.com", false));
    await assertSucceeds(decide(coach(), "r0", "rejected"));
    await assertFails(decide(coach(), "r1", "approved", "coach1@test.com", false));
    await assertSucceeds(decide(coach(), "r1", "approved"));
    await env.withSecurityRulesDisabled(async (ctx) => {
      assert.strictEqual((await ctx.firestore().doc("school_groups/g1").get()).data().seatCount, 1);
    });
  });

  it("only in their own groups, only open sign-ups, and never payments", async () => {
    await assertFails(decide(admin("coach2@test.com"), "r0", "approved", "coach2@test.com"));
    await assertFails(coach().doc("school_registrations/r0").update({status: "approved", decidedBy: "coach1@test.com", paymentStatus: "paid"}));
    await assertSucceeds(decide(coach(), "r0", "rejected"));
    await assertFails(decide(coach(), "r0", "approved"));
  });

  it("a coach lists the sign-ups of their own group only", async () => {
    await assertSucceeds(coach().collection("school_registrations").where("groupId", "==", "g1").get());
    await assertFails(coach().collection("school_registrations").where("groupId", "==", "g2").get());
    await assertFails(coach().collection("school_registrations").where("venueId", "==", "v1").get());
  });

  it("deleting an account: a finished sign-up can be wiped, an open one can't", async () => {
    const db = parent(0);
    const wipe = {parentName: "", parentPhone: "", parentEmail: "", childName: "", childBirthDate: ""};
    await assertFails(db.doc("school_registrations/r0").update(wipe));
    await assertSucceeds(db.runTransaction(async (tx) => {
      const g = (await tx.get(db.doc("school_groups/g1"))).data();
      tx.update(db.doc("school_registrations/r0"), {status: "cancelled", holdsSeat: false, cancelledAt: "now"});
      tx.update(db.doc("school_groups/g1"), {seatCount: g.seatCount - 1, lastSeatReg: "r0"});
    }));
    await assertSucceeds(db.doc("school_registrations/r0").update(wipe));
    await assertFails(db.doc("school_registrations/r0").update({...wipe, price: 0}));
    await assertFails(parent(1).doc("school_registrations/r0").update(wipe));
    await assertSucceeds(db.doc("children/k0").delete());
  });

  it("a parent's cancel must give the seat back", async () => {
    const db = parent(0);
    await assertFails(db.doc("school_registrations/r0").update({status: "cancelled", holdsSeat: false, cancelledAt: "now"}));
  });
});

describe("updates to parents", () => {
  const msg = (uid, groupId, text = "Training cancelled tomorrow") =>
    ({venueId: "v1", groupId, authorUid: uid, authorName: "x", text});

  it("the coach writes to their own groups, the venue admin to any", async () => {
    await assertSucceeds(admin("coach1@test.com").collection("school_messages").add(msg("coach1@test.com", "g1")));
    await assertFails(admin("coach1@test.com").collection("school_messages").add(msg("coach1@test.com", "g2")));
    await assertSucceeds(admin("admin1@test.com").collection("school_messages").add(msg("admin1@test.com", "g2")));
    await assertFails(admin("admin2@test.com").collection("school_messages").add(msg("admin2@test.com", "g2")));
    await assertFails(parent(0).collection("school_messages").add(msg("parent0", "g1")));
  });

  it("no empty or huge messages, no faked delivery, no writing as someone else", async () => {
    const c = admin("coach1@test.com");
    await assertFails(c.collection("school_messages").add(msg("coach1@test.com", "g1", "")));
    await assertFails(c.collection("school_messages").add(msg("coach1@test.com", "g1", "x".repeat(1001))));
    await assertFails(c.collection("school_messages").add({...msg("coach1@test.com", "g1"), sentTo: 99}));
    await assertFails(c.collection("school_messages").add(msg("admin1@test.com", "g1")));
  });

  it("the coach reads their own sent updates; the coach's home queries work", async () => {
    const c = admin("coach1@test.com");
    await c.collection("school_messages").add(msg("coach1@test.com", "g1"));
    await assertSucceeds(c.collection("school_messages").where("authorUid", "==", "coach1@test.com").get());
    await assertFails(c.collection("school_messages").where("venueId", "==", "v1").get());
    await assertSucceeds(c.collection("school_coaches").where("email", "==", "coach1@test.com").where("active", "==", true).get());
    await assertSucceeds(c.collection("school_groups").where("coachId", "in", ["c1"]).get());
    await assertSucceeds(c.collection("school_registrations").where("venueId", "==", "v1").where("groupId", "==", "g1").where("status", "==", "pending").get());
  });
});

describe("punch card attendance", () => {
  // The app's mark: read the day (may not exist yet) and the sign-up, then
  // write both.
  const mark = (db, regId, present, day = "g1_2026-12-02") => db.runTransaction(async (tx) => {
    const sRef = db.doc(`school_sessions/${day}`);
    const rRef = db.doc(`school_registrations/${regId}`);
    const s = await tx.get(sRef);
    const r = (await tx.get(rRef)).data();
    const charged = !!(s.exists && (s.data().charged || {})[regId]);
    const take = present && !charged && r.sessionsLeft > 0;
    const give = !present && charged;
    if (take || give) tx.update(rRef, {sessionsLeft: r.sessionsLeft + (take ? -1 : 1), sessionsUsed: (r.sessionsUsed || 0) + (take ? 1 : -1)});
    const ch = take ? true : give ? false : charged;
    if (s.exists) tx.update(sRef, {[`attendance.${regId}`]: present, [`charged.${regId}`]: ch});
    else tx.set(sRef, {venueId: "v1", groupId: "g1", date: "2026-12-02", attendance: {[regId]: present}, charged: {[regId]: ch}});
  });

  it("marking a new day, undoing, and the venue admin marking too", async () => {
    await register(parent(0), {uid: "parent0", regId: "r0", childId: "k0", planId: "p10", price: 500, sessions: 10});
    await register(parent(1), {uid: "parent1", regId: "r1", childId: "k1", planId: "p10", price: 500, sessions: 10});
    const coach = admin("coach1@test.com");
    await assertSucceeds(mark(coach, "r0", true));
    await assertSucceeds(mark(coach, "r0", false));
    await assertSucceeds(mark(admin("admin1@test.com"), "r1", true));
    await assertFails(mark(admin("admin2@test.com"), "r1", false));
    await assertFails(mark(admin("coach2@test.com"), "r1", false));
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      assert.strictEqual((await db.doc("school_registrations/r0").get()).data().sessionsLeft, 10);
      assert.strictEqual((await db.doc("school_registrations/r1").get()).data().sessionsLeft, 9);
    });
  });

  it("the summary: the venue admin lists the venue's sessions, others can't", async () => {
    await seed({"school_sessions/g1_2026-12-01": {venueId: "v1", groupId: "g1", date: "2026-12-01", attendance: {r0: true}}});
    await assertSucceeds(admin("admin1@test.com").collection("school_sessions").where("venueId", "==", "v1").get());
    await assertFails(admin("admin2@test.com").collection("school_sessions").where("venueId", "==", "v1").get());
    await assertFails(parent(0).collection("school_sessions").where("venueId", "==", "v1").get());
  });

  it("the coach marks present and the card goes down by one", async () => {
    await register(parent(0), {uid: "parent0", regId: "r0", childId: "k0", planId: "p10", price: 500, sessions: 10});
    const coach = admin("coach1@test.com");
    await assertSucceeds(coach.runTransaction(async (tx) => {
      const reg = (await tx.get(coach.doc("school_registrations/r0"))).data();
      tx.set(coach.doc("school_sessions/g1_2026-12-02"), {venueId: "v1", groupId: "g1", attendance: {r0: true}});
      tx.update(coach.doc("school_registrations/r0"), {sessionsLeft: reg.sessionsLeft - 1, sessionsUsed: 1});
    }));
    await env.withSecurityRulesDisabled(async (ctx) => {
      assert.strictEqual((await ctx.firestore().doc("school_registrations/r0").get()).data().sessionsLeft, 9);
    });
  });
});

describe("paid modules (licensing): the store", () => {
  const lic = (license) => seed({"venues/v1": {name: "V1", license}});
  const DAY = 24 * 3600 * 1000;
  const addProduct = (email) => admin(email).collection("store_products").add({venueId: "v1", name: "Shirt", price: 80});

  beforeEach(async () => {
    await seed({"store_orders/o1": {venueId: "v1", userId: "parent0", status: "new", items: [], total: 80, price: 80}});
  });

  it("only the owner sets a venue's license, plan and price", async () => {
    await assertFails(admin("admin1@test.com").doc("venues/v1").update({"license.modules.store": true}));
    await assertFails(admin("admin1@test.com").doc("venue_licenses/v1").get());
    await assertFails(admin("admin1@test.com").doc("venue_licenses/v1").set({monthlyPrice: 0}));
    await assertSucceeds(admin(OWNER).doc("venue_licenses/v1").set({plan: "Pro", monthlyPrice: 99}));
    await assertSucceeds(admin(OWNER).doc("venues/v1").update({"license.modules.store": true}));
  });

  it("store off or no license: the venue admin can't run it", async () => {
    await lic({modules: {store: false}, status: "active"});
    await assertFails(addProduct("admin1@test.com"));
    await assertFails(admin("admin1@test.com").doc("store_orders/o1").get());
    await seed({"venues/v1": {name: "V1"}});
    await assertFails(addProduct("admin1@test.com"));
    await assertSucceeds(admin(OWNER).doc("store_orders/o1").get());
  });

  it("trial over or suspended: read-only for the venue admin", async () => {
    for (const license of [
      {modules: {store: true}, status: "trial", trialEnds: new Date(Date.now() - DAY)},
      {modules: {store: true}, status: "suspended"},
    ]) {
      await lic(license);
      await assertSucceeds(admin("admin1@test.com").doc("store_orders/o1").get());
      await assertFails(admin("admin1@test.com").doc("store_orders/o1").update({status: "ready"}));
      await assertFails(addProduct("admin1@test.com"));
    }
  });

  it("a trial that is still running works fully", async () => {
    await lic({modules: {store: true}, status: "trial", trialEnds: new Date(Date.now() + DAY)});
    await assertSucceeds(addProduct("admin1@test.com"));
  });

  it("the kids school is free: no license needed", async () => {
    await seed({"venues/v1": {name: "V1", hasTraining: true}});
    await register(parent(0), {uid: "parent0", regId: "r0", childId: "k0"});
    await assertSucceeds(admin("admin1@test.com").doc("school_registrations/r0").get());
    await assertSucceeds(admin("admin1@test.com").doc("school_groups/g9").set({venueId: "v1", capacity: 5, seatCount: 0}));
    await assertSucceeds(admin("coach1@test.com").doc("school_registrations/r0").get());
  });
});

describe("match room (a booking's players)", () => {
  beforeEach(async () => {
    await seed({
      "bookings/m1": {userId: "parent0", userName: "Dana", playerIds: ["parent0", "parent1"], players: ["Dana", "Avi"],
        roster: {parent0: "Dana", parent1: "Avi"}, stadiumId: "s1", stadiumName: "Court 1", date: "5/12", time: "18:00 - 20:00", maxPlayers: 15},
    });
  });

  it("nobody joins by writing to the booking (the server adds players); nobody renames others", async () => {
    const p2 = parent(2);
    await assertFails(p2.doc("bookings/m1").update({
      players: require("firebase/compat/app").default.firestore.FieldValue.arrayUnion("Moshe"),
      playerIds: require("firebase/compat/app").default.firestore.FieldValue.arrayUnion("parent2"),
      "roster.parent2": "Moshe",
    }));
    await assertFails(p2.doc("bookings/m1").update({"roster.parent1": "Someone"}));
    await assertFails(parent(1).doc("bookings/m1").update({"roster.parent0": "Someone"}));
  });

  it("coming or not: only for yourself, only once you're in, yes, maybe or no", async () => {
    await assertSucceeds(parent(1).doc("bookings/m1").update({"attending.parent1": "yes"}));
    await assertSucceeds(parent(1).doc("bookings/m1").update({"attending.parent1": "no"}));
    await assertFails(parent(1).doc("bookings/m1").update({"attending.parent0": "no"}));
    await assertSucceeds(parent(1).doc("bookings/m1").update({"attending.parent1": "maybe"}));
    for (const bad of ["later", "", true, 1]) await assertFails(parent(1).doc("bookings/m1").update({"attending.parent1": bad}));
    await assertFails(parent(3).doc("bookings/m1").update({"attending.parent3": "yes"}));
  });

  it("teams: the booker splits them, a player can't", async () => {
    await assertSucceeds(parent(0).doc("bookings/m1").update({teams: {parent0: "A", parent1: "B"}}));
    await assertFails(parent(1).doc("bookings/m1").update({teams: {parent1: "A"}}));
  });

  it("a draw (drawnAt, the lineup push): the booker saves and clears it, a player can't", async () => {
    const {FieldValue} = require("firebase/compat/app").default.firestore;
    const draw = {teams: {parent0: "A", parent1: "B"}, teamSize: 5, drawnAt: FieldValue.serverTimestamp()};
    await assertSucceeds(parent(0).doc("bookings/m1").update(draw));
    await assertFails(parent(1).doc("bookings/m1").update({drawnAt: FieldValue.serverTimestamp()}));
    await assertFails(parent(3).doc("bookings/m1").update({drawnAt: FieldValue.serverTimestamp()}));
    await assertSucceeds(parent(0).doc("bookings/m1").update({teams: FieldValue.delete(), drawnAt: FieldValue.delete()}));
  });

  it("the booker answers only for themselves", async () => {
    await assertSucceeds(parent(0).doc("bookings/m1").update({"attending.parent0": "maybe"}));
    await assertFails(parent(0).doc("bookings/m1").update({"attending.parent1": "yes"}));
  });

  it("team size: 5, 6 or 7, only by the booker or the court's admin", async () => {
    for (const n of [5, 6, 7]) await assertSucceeds(parent(0).doc("bookings/m1").update({teamSize: n}));
    for (const bad of [4, 8, "6", null, 5.5]) await assertFails(parent(0).doc("bookings/m1").update({teamSize: bad}));
    await assertFails(parent(1).doc("bookings/m1").update({teamSize: 6}));
    await assertFails(parent(3).doc("bookings/m1").update({teamSize: 6}));
    await assertSucceeds(admin("admin1@test.com").doc("bookings/m1").update({teamSize: 6}));
    await assertFails(admin("admin2@test.com").doc("bookings/m1").update({teamSize: 5}));
  });

  it("teams: A, B and the bench C, nothing else; clearing works", async () => {
    const m1 = parent(0).doc("bookings/m1");
    await assertSucceeds(m1.update({teamSize: 5, teams: {parent0: "A", parent1: "C"}}));
    await assertSucceeds(m1.update({"teams.parent1": "B"}));
    await assertFails(m1.update({"teams.parent1": "D"}));
    await assertFails(m1.update({teams: "A"}));
    await assertFails(m1.update({teams: Object.fromEntries(Array.from({length: 31}, (_, i) => [`p${i}`, "A"]))}));
    await assertSucceeds(m1.update({teams: require("firebase/compat/app").default.firestore.FieldValue.delete()}));
  });

  it("an older booking with odd team data can still be answered, left and paid", async () => {
    const {FieldValue} = require("firebase/compat/app").default.firestore;
    await seed({"bookings/m2": {userId: "parent0", playerIds: ["parent0", "parent1"], players: ["Dana", "Avi"],
      roster: {parent0: "Dana", parent1: "Avi"}, teams: {parent0: "A", gone: "X"}, stadiumId: "s1", date: "5/12", time: "18:00 - 20:00", maxPlayers: 15}});
    await assertSucceeds(parent(1).doc("bookings/m2").update({"attending.parent1": "yes"}));
    await assertSucceeds(parent(1).doc("bookings/m2").update({players: FieldValue.arrayRemove("Avi"), playerIds: FieldValue.arrayRemove("parent1"),
      "roster.parent1": FieldValue.delete(), "attending.parent1": FieldValue.delete()}));
    await assertSucceeds(admin("admin1@test.com").doc("bookings/m2").update({paymentStatus: "paid"}));
  });

  it("a new booking can't start with made-up teams", async () => {
    await seed({"venues/v1": {name: "V1", connected: true}, "stadiums/s1": {name: "S1", venueId: "v1"}});
    const booking = {userId: "parent0", playerIds: ["parent0"], players: ["Dana"], stadiumId: "s1", date: "6/12", time: "18:00 - 20:00", maxPlayers: 15};
    await assertSucceeds(parent(0).doc("bookings/n1").set(booking));
    await assertFails(parent(0).doc("bookings/n2").set({...booking, teamSize: 9}));
    await assertFails(parent(0).doc("bookings/n3").set({...booking, teams: {parent0: "Z"}}));
  });

  it("MVP: one vote each, not for yourself, only players vote and get votes", async () => {
    const vote = (n, forUid) => parent(n).doc(`bookings/m1/votes/parent${n}`).set({for: forUid, at: "now"});
    await assertFails(vote(1, "parent1"));
    await assertFails(vote(1, "parent7"));
    await assertFails(vote(3, "parent0"));
    await assertSucceeds(vote(1, "parent0"));
    await assertFails(vote(1, "parent0")); // already voted (no changing)
    await assertFails(parent(0).doc("bookings/m1/votes/parent1").set({for: "parent0", at: "now"}));
    await assertSucceeds(parent(0).collection("bookings/m1/votes").get());
    await assertFails(parent(3).collection("bookings/m1/votes").get());
  });
});

describe("match room: play with a friend", () => {
  const {FieldValue} = require("firebase/compat/app").default.firestore;
  const now = () => FieldValue.serverTimestamp();
  // parent0 organizes; parent0-2 coming, parent4 maybe, parent5 no answer; parent3 isn't in the game.
  const game = {userId: "parent0", userName: "Dana", stadiumId: "s1", stadiumName: "Court 1", date: "5/12", time: "18:00 - 20:00", maxPlayers: 15,
    playerIds: ["parent0", "parent1", "parent2", "parent4", "parent5"], players: ["Dana", "Avi", "Moshe", "Rami", "Tal"],
    roster: {parent0: "Dana", parent1: "Avi", parent2: "Moshe", parent4: "Rami", parent5: "Tal"},
    attending: {parent0: "yes", parent1: "yes", parent2: "yes", parent4: "maybe"}};
  const pickOf = (n, owner = n) => parent(n).doc(`bookings/f1/picks/parent${owner}`);
  const request = (more = {}) => ({drawRequest: {id: "r1", teamSize: 5, racket: false, at: now(), ...more}});
  beforeEach(async () => seed({"bookings/f1": game}));

  it("a player coming picks a friend coming; they change it and clear it", async () => {
    await assertSucceeds(pickOf(1).set({with: "parent2", at: now()}));
    await assertSucceeds(pickOf(1).set({with: "parent0", at: now()}));
    await assertSucceeds(pickOf(0).set({with: "parent1", at: now()}));
    await assertSucceeds(pickOf(1).delete());
  });

  it("only your own pick, only in a game you're in, only a friend in the game who is coming", async () => {
    await assertFails(pickOf(1, 2).set({with: "parent1", at: now()})); // someone else's
    await assertFails(pickOf(3).set({with: "parent1", at: now()})); // not in the game
    await assertFails(pickOf(4).set({with: "parent1", at: now()})); // said maybe
    await assertFails(pickOf(5).set({with: "parent1", at: now()})); // no answer yet
    await assertFails(pickOf(1).set({with: "parent1", at: now()})); // themselves
    await assertFails(pickOf(1).set({with: "parent3", at: now()})); // not in the game
    await assertFails(pickOf(1).set({with: "parent4", at: now()})); // a maybe
    await assertFails(pickOf(1).set({with: 2, at: now()}));
    await assertFails(pickOf(1).set({with: "parent2"})); // no time
    await assertFails(pickOf(1).set({with: "parent2", at: "yesterday"})); // not the server's time
    await assertFails(pickOf(1).set({with: "parent2", at: now(), note: "x"}));
    const guest = env.authenticatedContext("parent1", {firebase: {sign_in_provider: "anonymous"}}).firestore();
    await assertFails(guest.doc("bookings/f1/picks/parent1").set({with: "parent2", at: now()}));
  });

  it("nobody else sees who picked whom: not the organizer, not the friend, no list", async () => {
    await seed({"bookings/f1/picks/parent1": {with: "parent2", at: "x"}});
    await assertSucceeds(pickOf(1).get());
    await assertFails(parent(0).doc("bookings/f1/picks/parent1").get());
    await assertFails(parent(2).doc("bookings/f1/picks/parent1").get());
    await assertFails(parent(3).doc("bookings/f1/picks/parent1").get());
    await assertFails(parent(0).collection("bookings/f1/picks").get());
    await assertFails(parent(1).collection("bookings/f1/picks").get());
    await assertFails(admin("admin1@test.com").doc("bookings/f1/picks/parent1").get());
    // Nor change or delete it.
    await assertFails(parent(0).doc("bookings/f1/picks/parent1").delete());
    await assertFails(parent(2).doc("bookings/f1/picks/parent1").set({with: "parent0", at: now()}));
  });

  it("until the draw, and not once the organizer turned picking off", async () => {
    await seed({"bookings/f1": {...game, teams: {parent0: "A", parent1: "B", parent2: "A"}, teamSize: 5}});
    await assertFails(pickOf(1).set({with: "parent2", at: now()}));
    await seed({"bookings/f1": {...game, pairsOff: true}});
    await assertFails(pickOf(1).set({with: "parent2", at: now()}));
    // Clearing your pick always works.
    await seed({"bookings/f1/picks/parent1": {with: "parent2", at: "x"}});
    await assertSucceeds(pickOf(1).delete());
  });

  it("the draw request: the organizer asks and takes it back; a player or the court admin can't ask", async () => {
    const f1 = (n) => parent(n).doc("bookings/f1");
    await assertSucceeds(f1(0).update(request()));
    await assertSucceeds(f1(0).update(request({id: "r2", teamSize: 7, racket: true})));
    await assertSucceeds(f1(0).update({drawRequest: FieldValue.delete()}));
    await assertFails(f1(1).update(request()));
    await assertFails(f1(3).update(request()));
    await assertFails(admin("admin1@test.com").doc("bookings/f1").update(request()));
    for (const bad of [{teamSize: 9}, {teamSize: "5"}, {racket: "no"}, {id: ""}, {id: "x".repeat(41)}, {at: "now"}, {extra: 1}]) {
      await assertFails(f1(0).update(request(bad)));
    }
    await assertFails(f1(0).update({drawRequest: {id: "r3", teamSize: 5, at: now()}})); // no racket
    await assertFails(f1(0).update({drawRequest: "now"}));
  });

  it("picking on or off: the organizer's switch", async () => {
    const f1 = (n) => parent(n).doc("bookings/f1");
    await assertSucceeds(f1(0).update({pairsOff: true}));
    await assertSucceeds(f1(0).update({pairsOff: false}));
    await assertFails(f1(0).update({pairsOff: "yes"}));
    await assertFails(f1(1).update({pairsOff: true}));
    await assertSucceeds(admin("admin1@test.com").doc("bookings/f1").update({pairsOff: true}));
  });

  it("the pair count is the server's: nobody writes it", async () => {
    await assertFails(parent(0).doc("bookings/f1").update({pairCount: 3}));
    await assertFails(parent(1).doc("bookings/f1").update({pairCount: 3}));
    await assertFails(admin("admin1@test.com").doc("bookings/f1").update({pairCount: 3}));
    await assertFails(admin(OWNER).doc("bookings/f1").update({pairCount: 3}));
  });

  it("older apps keep working in a game with picks: the phone's draw, answers, leaving (joining goes through the server)", async () => {
    await seed({
      "bookings/f1": {...game, pairCount: 1, pairsOff: false},
      "bookings/f1/picks/parent1": {with: "parent2", at: "x"},
      "bookings/f1/picks/parent2": {with: "parent1", at: "x"},
    });
    // The phone's draw as the app in the stores saves it: teams and team size, no drawnAt or request.
    await assertSucceeds(parent(0).doc("bookings/f1").update({teams: {parent0: "A", parent1: "B", parent2: "A"}, teamSize: 5}));
    await assertSucceeds(parent(0).doc("bookings/f1").update({teams: FieldValue.delete()}));
    await assertSucceeds(parent(0).doc("bookings/f1").update({teams: {parent0: "A", parent1: "B"}, teamSize: 5, drawnAt: now()}));
    await assertSucceeds(parent(2).doc("bookings/f1").update({"attending.parent2": "no"}));
    await assertFails(parent(6).doc("bookings/f1").update({players: FieldValue.arrayUnion("Noa"), playerIds: FieldValue.arrayUnion("parent6"), "roster.parent6": "Noa"}));
    await assertSucceeds(parent(1).doc("bookings/f1").update({players: FieldValue.arrayRemove("Avi"), playerIds: FieldValue.arrayRemove("parent1"),
      "roster.parent1": FieldValue.delete(), "attending.parent1": FieldValue.delete()}));
    await assertSucceeds(admin("admin1@test.com").doc("bookings/f1").update({paymentStatus: "paid"}));
  });
});

describe("bookings privacy", () => {
  beforeEach(async () => {
    await seed({
      "bookings/b1": {userId: "parent0", userName: "Dana Levi", phone: "0501234567", playerIds: ["parent0"], players: ["Dana Levi"],
        stadiumId: "s1", stadiumName: "Court 1", date: "5/12", time: "18:00 - 19:00", maxPlayers: 2, bookingCode: "1234"},
      "booking_slots/b1": {stadiumId: "s1", date: "5/12", time: "18:00 - 19:00", bookingCode: "1234", players: ["Dana"], playerIds: ["parent0"], maxPlayers: 2},
    });
  });

  it("only the booker, the players, the court's admin and the owner see a booking", async () => {
    await assertSucceeds(parent(0).doc("bookings/b1").get());
    await assertFails(parent(1).doc("bookings/b1").get());
    await assertSucceeds(admin("admin1@test.com").doc("bookings/b1").get());
    await assertFails(admin("admin2@test.com").doc("bookings/b1").get());
    await assertSucceeds(admin(OWNER).doc("bookings/b1").get());
    const guest = env.authenticatedContext("guest1", {firebase: {sign_in_provider: "anonymous"}}).firestore();
    await assertFails(guest.doc("bookings/b1").get());
  });

  it("checking that a time is still free works (a booking that doesn't exist)", async () => {
    await assertSucceeds(parent(1).doc("bookings/s1_6-12_18:00").get());
  });

  it("lists: your own and the games you're in; the court admin by court; nobody else", async () => {
    const p1 = parent(1);
    await assertSucceeds(p1.collection("bookings").where("userId", "==", "parent1").get());
    await assertSucceeds(p1.collection("bookings").where("playerIds", "array-contains", "parent1").get());
    await assertFails(p1.collection("bookings").where("stadiumId", "==", "s1").get());
    await assertFails(p1.collection("bookings").where("players", "array-contains", "Dana Levi").get());
    await assertSucceeds(admin("admin1@test.com").collection("bookings").where("stadiumId", "==", "s1").get());
    await assertFails(admin("admin2@test.com").collection("bookings").where("stadiumId", "==", "s1").get());
    // By name the rules can't tell whose court it is: the app lists by stadiumId.
    await assertFails(admin("admin1@test.com").collection("bookings").where("stadiumName", "==", "Court 1").get());
    await assertSucceeds(admin(OWNER).collection("bookings").where("stadiumName", "==", "Court 1").get());
  });

  it("anyone signed in sees the public slot (no phone); only the owner writes it, never with the code or token", async () => {
    const guest = env.authenticatedContext("guest1", {firebase: {sign_in_provider: "anonymous"}}).firestore();
    await assertSucceeds(guest.collection("booking_slots").where("stadiumId", "==", "s1").where("date", "==", "5/12").get());
    await assertFails(parent(1).doc("booking_slots/b1").set({stadiumId: "s1"}));
    await assertFails(admin("admin1@test.com").doc("booking_slots/b9").set({stadiumId: "s1"}));
    await assertSucceeds(admin(OWNER).doc("booking_slots/b9").set({stadiumId: "s1", date: "5/12", time: "18:00 - 19:00"}));
    // The owner's older app still copies the code: refused, the server keeps the slots.
    await assertFails(admin(OWNER).doc("booking_slots/b9").set({stadiumId: "s1", bookingCode: "1234"}));
    await assertFails(admin(OWNER).doc("booking_slots/b9").set({stadiumId: "s1", joinToken: "x".repeat(22)}));
  });

  it("knowing a booking's id (public in booking_slots) is not enough to join", async () => {
    const {FieldValue} = require("firebase/compat/app").default.firestore;
    const join = (n) => parent(n).doc("bookings/b1").update({
      players: FieldValue.arrayUnion(`Player ${n}`),
      playerIds: FieldValue.arrayUnion(`parent${n}`),
    });
    await assertFails(join(1));
    await assertFails(parent(1).doc("bookings/b1").get());
  });
});

describe("courts: who edits a court's details", () => {
  beforeEach(async () => {
    await seed({
      "stadiums/s1": {name: "Court 1", venueId: "v1", type: "padel", pricePerHour: 300, openTime: "08:00", closeTime: "23:00"},
      "stadiums/s2": {name: "Court 2", venueId: "v2", type: "padel"},
    });
  });

  it("the owner renames a court and changes its details", async () => {
    await assertSucceeds(admin(OWNER).doc("stadiums/s1").update({name: "Court One", pricePerHour: 350, address: "1 Main St"}));
  });

  it("the court's admin changes its details, not another court's", async () => {
    // An unchanged name is no change, so sending it along is fine.
    await assertSucceeds(admin("admin1@test.com").doc("stadiums/s1").update({name: "Court 1", pricePerHour: 350, openTime: "09:00"}));
    await assertFails(admin("admin2@test.com").doc("stadiums/s1").update({pricePerHour: 350}));
    await assertFails(parent(0).doc("stadiums/s1").update({pricePerHour: 1}));
  });

  it("the court's admin can't rename it (only the owner, for now)", async () => {
    await assertFails(admin("admin1@test.com").doc("stadiums/s1").update({name: "Court One"}));
    await assertFails(admin("admin1@test.com").doc("stadiums/s1").update({name: "Court One", pricePerHour: 350}));
  });
});

describe("CRM: customer cards", () => {
  const card = {venueId: "v1", key: "u1", name: "Dana", phone: "0501234567", bookings: 3, debt: 100};
  const crmLicense = (status = "active") => ({modules: {crm: true, kids_school: true}, status});
  beforeEach(async () => {
    await seed({
      "venues/v1": {name: "V1", license: crmLicense()},
      "venue_customers/v1__u1": card,
      "venue_customers/v2__u1": {...card, venueId: "v2"},
    });
  });

  it("only the venue's own admins see its customers", async () => {
    await assertSucceeds(admin("admin1@test.com").doc("venue_customers/v1__u1").get());
    await assertSucceeds(admin("admin1@test.com").collection("venue_customers").where("venueId", "==", "v1").get());
    await assertFails(admin("admin2@test.com").doc("venue_customers/v1__u1").get());
    await assertFails(admin("admin2@test.com").collection("venue_customers").where("venueId", "==", "v1").get());
    await assertFails(admin("admin1@test.com").doc("venue_customers/v2__u1").get());
    await assertFails(parent(0).doc("venue_customers/v1__u1").get());
    await assertFails(admin("coach1@test.com").doc("venue_customers/v1__u1").get());
    await assertSucceeds(admin(OWNER).doc("venue_customers/v2__u1").get());
  });

  it("admins write notes and tags only, never the numbers", async () => {
    const a = admin("admin1@test.com");
    await assertSucceeds(a.doc("venue_customers/v1__u1").update({notes: "Always late", tags: ["VIP"]}));
    await assertFails(a.doc("venue_customers/v1__u1").update({debt: 0}));
    await assertFails(a.doc("venue_customers/v1__u9").set({venueId: "v1", key: "u9"}));
    await assertFails(a.doc("venue_customers/v1__u1").delete());
  });

  it("the CRM is free: works without any license", async () => {
    await seed({"venues/v1": {name: "V1"}});
    await assertSucceeds(admin("admin1@test.com").doc("venue_customers/v1__u1").get());
    await assertSucceeds(admin("admin1@test.com").doc("venue_customers/v1__u1").update({notes: "x"}));
  });
});

describe("store", () => {
  const storeLicense = (status = "active", store = true) => ({modules: {store, kids_school: true}, status});
  const ask = (n, venueId = "v1", extra = {}) => parent(n).collection("store_orders").add({
    venueId, userId: `parent${n}`, userName: "P", phone: "050", note: "", status: "placing",
    items: [{productId: "p1", size: "M", qty: 1}], ...extra,
  });
  beforeEach(async () => {
    await seed({
      "venues/v1": {name: "V1", license: storeLicense()},
      "store_products/p1": {venueId: "v1", name: "Shirt", price: 80, sizes: ["M"], trackStock: true, stock: {M: 5}, active: true},
      "store_orders/o1": {venueId: "v1", userId: "parent0", status: "new", items: [], total: 80, price: 80, paymentStatus: "unpaid", amountPaid: 0},
      "store_orders/o2": {venueId: "v2", userId: "parent0", status: "new", items: [], total: 80, price: 80},
    });
  });

  it("only the venue's admins manage its products, only while the store is live", async () => {
    await assertSucceeds(parent(5).doc("store_products/p1").get());
    await assertSucceeds(admin("admin1@test.com").collection("store_products").add({venueId: "v1", name: "Tank", price: 60}));
    await assertFails(admin("admin2@test.com").collection("store_products").add({venueId: "v1", name: "Tank", price: 60}));
    await assertFails(admin("admin1@test.com").doc("store_products/p1").update({price: -1}));
    await assertFails(parent(0).doc("store_products/p1").update({stock: {M: 99}}));
    await seed({"venues/v1": {name: "V1", license: storeLicense("suspended")}});
    await assertFails(admin("admin1@test.com").doc("store_products/p1").update({price: 70}));
  });

  it("a customer only asks for an order; the price and status are the server's", async () => {
    await assertSucceeds(ask(1));
    await assertFails(ask(1, "v1", {status: "new"}));
    await assertFails(ask(1, "v1", {total: 1}));
    await assertFails(parent(1).collection("store_orders").add({venueId: "v1", userId: "parent2", status: "placing", items: [{productId: "p1", size: "M", qty: 1}]}));
    await assertFails(ask(1, "v1", {items: []}));
  });

  it("no orders where the store is off, not bought or suspended", async () => {
    await seed({"venues/v1": {name: "V1", license: storeLicense("active", false)}});
    await assertFails(ask(1));
    await seed({"venues/v1": {name: "V1", license: storeLicense("suspended")}});
    await assertFails(ask(1));
  });

  it("customers see their own orders; venues only theirs; customers can only cancel a new order", async () => {
    await assertSucceeds(parent(0).doc("store_orders/o1").get());
    await assertFails(parent(1).doc("store_orders/o1").get());
    await assertSucceeds(admin("admin1@test.com").doc("store_orders/o1").get());
    await assertFails(admin("admin1@test.com").doc("store_orders/o2").get());
    await assertFails(admin("admin2@test.com").collection("store_orders").where("venueId", "==", "v1").get());
    await assertFails(parent(0).doc("store_orders/o1").update({status: "picked_up"}));
    await assertFails(parent(0).doc("store_orders/o1").update({paymentStatus: "paid"}));
    await assertSucceeds(parent(0).doc("store_orders/o1").update({status: "cancelled", cancelledAt: "now"}));
  });

  it("the venue admin moves the order along and records payment, never the price", async () => {
    const a = admin("admin1@test.com");
    await assertSucceeds(a.doc("store_orders/o1").update({status: "ready", readyAt: "now"}));
    await assertSucceeds(a.doc("store_orders/o1").update({amountPaid: 80, paymentStatus: "paid"}));
    await assertSucceeds(a.doc("store_orders/o1/payments/x").set({amount: 80, method: "cash"}));
    await assertFails(a.doc("store_orders/o1").update({total: 1}));
    await assertSucceeds(a.doc("store_orders/o1").update({status: "cancelled"}));
    await assertFails(a.doc("store_orders/o1").update({status: "new"}));
    await assertFails(parent(0).doc("store_orders/o1/payments/y").set({amount: 80}));
  });
});

describe("player games (courts without an owner)", () => {
  const HOUR = 3600 * 1000;
  const ORG = "parent99";
  const guestDb = (uid = "guest1") => env.authenticatedContext(uid, {firebase: {sign_in_provider: "anonymous"}}).firestore();
  const game = (extra = {}) => ({
    organizerId: ORG, status: "open", startAt: new Date(Date.now() + 72 * HOUR), durationMin: 120,
    maxPlayers: 14, waitMax: 4, confirmedCount: 0, waitCount: 0, communityVenueId: "cv1", venueName: "Court X", ...extra,
  });

  /** The app's join: a seat while there is room, else the waitlist, else full. */
  async function joinGameOnce(db, {uid, gameId = "pg1", code = "ABC234", name = "P", guest = false, phone = "0501234567"}) {
    return db.runTransaction(async (tx) => {
      const gRef = db.doc(`games/${gameId}`);
      const g = (await tx.get(gRef)).data();
      let status;
      if (g.confirmedCount < g.maxPlayers) status = "confirmed";
      else if (g.waitCount < g.waitMax) status = "waitlisted";
      else return "full";
      // A player who cancelled before is updated (their marks stay).
      const pRef = db.doc(`games/${gameId}/players/${uid}`);
      const before = await tx.get(pRef);
      const contact = {fullName: name, code};
      if (phone) contact.phone = phone;
      tx.set(db.doc(`games/${gameId}/contacts/${uid}`), contact);
      if (before.exists) tx.update(pRef, {name, status, joinedAt: "again", guest});
      else tx.set(pRef, {name, status, joinedAt: "now", guest});
      tx.update(gRef, status === "confirmed"
        ? {confirmedCount: g.confirmedCount + 1, lastSeat: uid}
        : {waitCount: g.waitCount + 1, lastSeat: uid});
      return status;
    });
  }
  async function joinGame(db, args, tries = 30) {
    for (let i = 0; ; i++) {
      try {
        return await joinGameOnce(db, args);
      } catch (e) {
        if (!/permission|aborted|contention|precondition/i.test(String(e.code || e.message)) || i >= tries - 1) throw e;
        // Like the app: back off longer each time, with jitter.
        await new Promise((r) => setTimeout(r, Math.min(1000, 25 * 2 ** i) * (0.5 + Math.random())));
      }
    }
  }
  const leave = (db, uid, gameId = "pg1") => db.runTransaction(async (tx) => {
    const gRef = db.doc(`games/${gameId}`);
    const g = (await tx.get(gRef)).data();
    const pRef = db.doc(`games/${gameId}/players/${uid}`);
    const p = (await tx.get(pRef)).data();
    tx.update(pRef, {status: "cancelled", cancelledAt: "now"});
    tx.update(gRef, p.status === "confirmed" ? {confirmedCount: g.confirmedCount - 1, lastSeat: uid} : {waitCount: g.waitCount - 1, lastSeat: uid});
  });

  beforeEach(async () => {
    await seed({
      "community_venues/cv1": {name: "Court X", createdBy: "owner", claimed: false},
      "games/pg1": game(),
      "games/pg1/private/meta": {code: "ABC234"},
      "game_codes/ABC234": {gameId: "pg1"},
    });
  });

  it("20 players at once into a game of 14 with 4 waitlist places: 14 in, 4 waiting, 2 told it's full", async () => {
    const results = await Promise.all([...Array(20).keys()].map((i) => joinGame(parent(i), {uid: `parent${i}`, name: `P${i}`})));
    assert.strictEqual(results.filter((r) => r === "confirmed").length, 14);
    assert.strictEqual(results.filter((r) => r === "waitlisted").length, 4);
    assert.strictEqual(results.filter((r) => r === "full").length, 2);
    await env.withSecurityRulesDisabled(async (ctx) => {
      const g = (await ctx.firestore().doc("games/pg1").get()).data();
      assert.deepStrictEqual([g.confirmedCount, g.waitCount], [14, 4]);
      const players = await ctx.firestore().collection("games/pg1/players").get();
      assert.strictEqual(players.docs.filter((d) => d.data().status === "confirmed").length, 14);
    });
  }).timeout(120000); // the newer emulator queues the 20 transactions

  it("a guest joins only with the code from the link (and a phone)", async () => {
    await assertFails(joinGameOnce(guestDb(), {uid: "guest1", code: "WRONG1", guest: true}));
    await assertFails(joinGameOnce(guestDb(), {uid: "guest1", guest: true, phone: ""}));
    await assertFails(joinGameOnce(guestDb(), {uid: "guest1", guest: false}));
    await assertSucceeds(joinGameOnce(guestDb(), {uid: "guest1", guest: true}));
    await assertFails(guestDb().collection("community_venues").add({name: "Mine", createdBy: "guest1"}));
  });

  it("open to everyone: an account joins without the code; a guest still needs it", async () => {
    await seed({"games/pg1": game({public: true})});
    await assertSucceeds(joinGameOnce(parent(0), {uid: "parent0", code: ""}));
    await assertFails(joinGameOnce(guestDb(), {uid: "guest1", code: "", guest: true}));
    await assertSucceeds(joinGameOnce(guestDb(), {uid: "guest1", guest: true}));
  });

  it("not before registration opens, not after the start, not when cancelled", async () => {
    for (const extra of [{opensAt: new Date(Date.now() + HOUR)}, {startAt: new Date(Date.now() - HOUR)}, {status: "cancelled"}]) {
      await seed({"games/pg1": game(extra)});
      await assertFails(joinGameOnce(parent(0), {uid: "parent0"}));
    }
    await seed({"games/pg1": game({opensAt: new Date(Date.now() - HOUR)})});
    await assertSucceeds(joinGameOnce(parent(0), {uid: "parent0"}));
  });

  it("leaving gives the seat back; nobody just changes the counters", async () => {
    await joinGame(parent(0), {uid: "parent0"});
    await assertFails(parent(1).doc("games/pg1").update({confirmedCount: 0, lastSeat: "parent0"}));
    await assertFails(parent(1).doc("games/pg1").update({confirmedCount: 5}));
    await assertFails(parent(0).doc("games/pg1/players/parent0").update({status: "cancelled", cancelledAt: "now"}));
    await assertSucceeds(leave(parent(0), "parent0"));
    // Coming back after cancelling (the player doc exists, so it's an update);
    // a mark from before stays, and can't be turned into "paid" on the way.
    await seed({"games/pg1/players/parent0": {name: "P", status: "cancelled", joinedAt: "now", guest: false, paid: "claimed", cancelledAt: "x"}});
    const p0 = parent(0);
    await assertFails(p0.runTransaction(async (tx) => {
      const g = (await tx.get(p0.doc("games/pg1"))).data();
      tx.update(p0.doc("games/pg1/players/parent0"), {status: "confirmed", joinedAt: "again", paid: "paid"});
      tx.update(p0.doc("games/pg1"), {confirmedCount: g.confirmedCount + 1, lastSeat: "parent0"});
    }));
    await assertSucceeds(joinGameOnce(parent(0), {uid: "parent0"}));
    await env.withSecurityRulesDisabled(async (ctx) => {
      assert.strictEqual((await ctx.firestore().doc("games/pg1").get()).data().confirmedCount, 1);
    });
  });

  it("teams: only the organizer sets them", async () => {
    await joinGame(parent(0), {uid: "parent0"});
    await assertFails(parent(0).doc("games/pg1/players/parent0").update({team: "A"}));
    await assertSucceeds(parent(99).doc("games/pg1/players/parent0").update({team: "B"}));
  });

  it("the organizer can take a player out (the seat goes back); other players can't", async () => {
    await joinGame(parent(0), {uid: "parent0"});
    const takeOut = (db) => db.runTransaction(async (tx) => {
      const g = (await tx.get(db.doc("games/pg1"))).data();
      tx.update(db.doc("games/pg1/players/parent0"), {status: "cancelled", cancelledAt: "now", removedBy: "organizer"});
      tx.update(db.doc("games/pg1"), {confirmedCount: g.confirmedCount - 1, lastSeat: "parent0"});
    });
    await assertFails(takeOut(parent(1)));
    await assertSucceeds(takeOut(parent(99)));
  });

  it("only the organizer edits the game and marks payments; a player only says 'I paid'", async () => {
    await joinGame(parent(0), {uid: "parent0"});
    await assertFails(parent(1).doc("games/pg1").update({venueName: "Mine"}));
    await assertSucceeds(parent(99).doc("games/pg1").update({venueName: "Court Y"}));
    await assertFails(parent(99).doc("games/pg1").update({confirmedCount: 9}));
    await assertFails(parent(99).doc("games/pg1").update({maxPlayers: 0}));
    await assertFails(parent(99).doc("games/pg1").update({counted: true}));
    await assertFails(parent(99).doc("games/pg1").update({nextGameId: "x"}));
    await assertSucceeds(parent(0).doc("games/pg1/players/parent0").update({paid: "claimed", paidMethod: "bit"}));
    await assertFails(parent(0).doc("games/pg1/players/parent0").update({paid: "paid"}));
    await assertFails(parent(1).doc("games/pg1/players/parent0").update({paid: "no"}));
    await assertSucceeds(parent(99).doc("games/pg1/players/parent0").update({paid: "paid", team: "A"}));
    await assertFails(parent(0).doc("games/pg1/players/parent0").update({paid: "no"}));
  });

  it("my games: only my own list, and only the server writes it", async () => {
    await seed({"users/parent0/my_games/pg1": {gameId: "pg1", code: "ABC234"}});
    await assertSucceeds(parent(0).collection("users/parent0/my_games").get());
    await assertFails(parent(1).collection("users/parent0/my_games").get());
    await assertFails(parent(0).doc("users/parent0/my_games/pg9").set({gameId: "pg9"}));
  });

  it("phones and the join code stay private", async () => {
    await joinGame(parent(0), {uid: "parent0"});
    await assertSucceeds(parent(1).doc("games/pg1/players/parent0").get());
    await assertFails(parent(1).doc("games/pg1/contacts/parent0").get());
    await assertSucceeds(parent(0).doc("games/pg1/contacts/parent0").get());
    await assertSucceeds(parent(99).doc("games/pg1/contacts/parent0").get());
    await assertFails(parent(1).doc("games/pg1/private/meta").get());
    await assertSucceeds(parent(1).doc("game_codes/ABC234").get());
    await assertFails(parent(1).collection("game_codes").get());
  });

  it("organizing: an account, a time ahead, and a secret code", async () => {
    const organize = (db, uid, extra = {}) => {
      const batch = db.batch();
      batch.set(db.doc("games/pg9"), {...game({organizerId: uid}), ...extra});
      batch.set(db.doc("games/pg9/private/meta"), {code: "XYZ789"});
      batch.set(db.doc("game_codes/XYZ789"), {gameId: "pg9"});
      return batch.commit();
    };
    await assertFails(organize(guestDb(), "guest1"));
    await assertFails(organize(parent(5), "parent6"));
    await assertFails(organize(parent(5), "parent5", {startAt: new Date(Date.now() - HOUR)}));
    await assertFails(organize(parent(5), "parent5", {confirmedCount: 3}));
    await assertSucceeds(organize(parent(5), "parent5"));
  });

  it("a join code already in use can't be taken by another game", async () => {
    const db = parent(5);
    const batch = db.batch();
    batch.set(db.doc("games/pg10"), game({organizerId: "parent5"}));
    batch.set(db.doc("games/pg10/private/meta"), {code: "ABC234"});
    batch.set(db.doc("game_codes/ABC234"), {gameId: "pg10"});
    await assertFails(batch.commit());
  });

  it("the organizer (who took the court) is in from the start, even before registration opens", async () => {
    const organizeIn = (db, uid, gameId, extra = {}) => {
      const batch = db.batch();
      batch.set(db.doc(`games/${gameId}`), {...game({organizerId: uid, opensAt: new Date(Date.now() + 24 * HOUR)}),
        confirmedCount: 1, lastSeat: uid, ...extra});
      batch.set(db.doc(`games/${gameId}/private/meta`), {code: `C${gameId}XX`});
      batch.set(db.doc(`games/${gameId}/players/${uid}`), {name: "Org", status: "confirmed", joinedAt: "now", guest: false});
      batch.set(db.doc(`games/${gameId}/contacts/${uid}`), {fullName: "Org One"});
      return batch.commit();
    };
    await assertSucceeds(organizeIn(parent(5), "parent5", "pg7"));
    await assertFails(organizeIn(parent(6), "parent6", "pg8", {confirmedCount: 2}));
    // Others still wait for the opening time.
    await assertFails(joinGameOnce(parent(1), {uid: "parent1", gameId: "pg7", code: "Cpg7XX"}));
    // A player can't slip in as "organizer" of someone else's game.
    await assertFails(parent(2).doc("games/pg7/players/parent2").set({name: "X", status: "confirmed", joinedAt: "now", guest: false}));
  });

  it("MVP: one vote, only players who played, only after the game", async () => {
    await seed({
      "games/pg2": game({startAt: new Date(Date.now() - 3 * HOUR), durationMin: 60}),
      "games/pg2/players/parent0": {name: "A", status: "confirmed"},
      "games/pg2/players/parent1": {name: "B", status: "confirmed"},
      "games/pg2/players/parent2": {name: "C", status: "waitlisted"},
      "games/pg1/players/parent0": {name: "A", status: "confirmed"},
      "games/pg1/players/parent1": {name: "B", status: "confirmed"},
    });
    await assertFails(parent(0).doc("games/pg1/votes/parent0").set({target: "parent1", at: "now"}));
    await assertFails(parent(2).doc("games/pg2/votes/parent2").set({target: "parent1", at: "now"}));
    await assertFails(parent(1).doc("games/pg2/votes/parent1").set({target: "parent2", at: "now"}));
    await assertFails(parent(1).doc("games/pg2/votes/parent1").set({target: "parent1", at: "now"}));
    await assertSucceeds(parent(0).doc("games/pg2/votes/parent0").set({target: "parent1", at: "now"}));
    await assertFails(parent(0).doc("games/pg2/votes/parent0").set({target: "parent0", at: "again"}));
    await assertFails(parent(1).doc("games/pg2/votes/parent0").set({target: "parent1", at: "now"}));
  });

  it("courts: only the owner adds and edits them; players send a request", async () => {
    await assertFails(parent(0).collection("community_venues").add({name: "Moans Dabour", city: "Nazareth", createdBy: "parent0", claimed: false}));
    await assertSucceeds(admin(OWNER).collection("community_venues").add({name: "Moans Dabour", city: "Nazareth", createdBy: OWNER, claimed: false}));
    // A request: an account, pending, only the expected fields.
    await assertSucceeds(parent(0).doc("court_requests/q1").set({name: "Court Y", city: "Nazareth", mapsLink: "", requestedBy: "parent0", requestedByName: "P", status: "pending"}));
    await assertFails(parent(0).doc("court_requests/q2").set({name: "Court Y", requestedBy: "parent0", status: "approved"}));
    await assertFails(parent(0).doc("court_requests/q3").set({name: "Court Y", requestedBy: "parent1", status: "pending"}));
    await assertFails(guestDb().collection("court_requests").add({name: "Court Y", requestedBy: "guest1", status: "pending"}));
    await assertSucceeds(parent(0).doc("court_requests/q1").get());
    await assertFails(parent(1).doc("court_requests/q1").get());
    await assertFails(parent(0).doc("court_requests/q1").update({status: "approved"}));
    await assertSucceeds(admin(OWNER).doc("court_requests/q1").update({status: "approved", courtId: "cv1"}));
    // Merging: the owner only.
    await seed({"community_venues/cv2": {name: "Old name", createdBy: "parent0", claimed: false}});
    await assertFails(parent(0).doc("community_venues/cv2").update({name: "New name"}));
    await assertFails(admin("admin1@test.com").doc("community_venues/cv2").update({mergedInto: "cv1"}));
    await assertSucceeds(admin(OWNER).doc("community_venues/cv2").update({mergedInto: "cv1"}));
    // Linking a court to a registered venue: the owner only.
    await assertFails(admin("admin1@test.com").doc("community_venues/cv1").update({claimed: true, linkedVenueId: "v1"}));
    await assertSucceeds(admin(OWNER).doc("community_venues/cv1").update({claimed: true, linkedVenueId: "v1", linkedVenueName: "V1"}));
    await assertSucceeds(admin("admin1@test.com").collection("community_venues").where("linkedVenueId", "==", "v1").get());
  });
});
