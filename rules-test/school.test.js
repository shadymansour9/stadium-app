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
    projectId: "demo-stadium",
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

describe("paid modules (licensing)", () => {
  const lic = (license) => seed({"venues/v1": {name: "V1", hasTraining: true, license}});
  const DAY = 24 * 3600 * 1000;

  beforeEach(async () => {
    await register(parent(0), {uid: "parent0", regId: "r0", childId: "k0"});
  });

  it("only the owner sets a venue's license, plan and price", async () => {
    await assertFails(admin("admin1@test.com").doc("venues/v1").update({"license.modules.crm": true}));
    await assertFails(admin("admin1@test.com").doc("venue_licenses/v1").get());
    await assertFails(admin("admin1@test.com").doc("venue_licenses/v1").set({monthlyPrice: 0}));
    await assertSucceeds(admin(OWNER).doc("venue_licenses/v1").set({plan: "Pro", monthlyPrice: 99}));
    await assertSucceeds(admin(OWNER).doc("venues/v1").update({"license.modules.crm": true}));
  });

  it("module off: the venue admin, the coach and parents are locked out", async () => {
    await lic({modules: {kids_school: false}, status: "active"});
    await assertFails(admin("admin1@test.com").doc("school_registrations/r0").get());
    await assertFails(admin("admin1@test.com").doc("school_groups/g9").set({venueId: "v1", capacity: 5, seatCount: 0}));
    await assertFails(admin("coach1@test.com").doc("school_registrations/r0").get());
    await assertFails(registerOnce(parent(1), {uid: "parent1", regId: "r1", childId: "k1"}));
    // The parent still sees their own sign-up; the owner sees everything.
    await assertSucceeds(parent(0).doc("school_registrations/r0").get());
    await assertSucceeds(admin(OWNER).doc("school_registrations/r0").get());
  });

  it("trial over or suspended: read-only for the venue admin", async () => {
    for (const license of [
      {modules: {kids_school: true}, status: "trial", trialEnds: new Date(Date.now() - DAY)},
      {modules: {kids_school: true}, status: "suspended"},
    ]) {
      await lic(license);
      await assertSucceeds(admin("admin1@test.com").doc("school_registrations/r0").get());
      await assertFails(admin("admin1@test.com").doc("school_registrations/r0").update({status: "approved"}));
      await assertFails(admin("admin1@test.com").doc("school_groups/g9").set({venueId: "v1", capacity: 5, seatCount: 0}));
    }
  });

  it("a trial that is still running works fully", async () => {
    await lic({modules: {kids_school: true}, status: "trial", trialEnds: new Date(Date.now() + DAY)});
    await assertSucceeds(admin("admin1@test.com").doc("school_groups/g9").set({venueId: "v1", capacity: 5, seatCount: 0}));
    await assertSucceeds(registerOnce(parent(1), {uid: "parent1", regId: "r1", childId: "k1"}));
  });

  it("no license at all = everything paid is off", async () => {
    await seed({"venues/v1": {name: "V1", hasTraining: true}});
    await assertFails(admin("admin1@test.com").doc("school_registrations/r0").get());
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
  });

  it("anyone signed in sees the public slot (no phone); only the owner writes it", async () => {
    const guest = env.authenticatedContext("guest1", {firebase: {sign_in_provider: "anonymous"}}).firestore();
    await assertSucceeds(guest.collection("booking_slots").where("stadiumId", "==", "s1").where("date", "==", "5/12").get());
    await assertSucceeds(parent(1).collection("booking_slots").where("bookingCode", "==", "1234").get());
    await assertFails(parent(1).doc("booking_slots/b1").set({stadiumId: "s1"}));
    await assertFails(admin("admin1@test.com").doc("booking_slots/b9").set({stadiumId: "s1"}));
  });

  it("joining without reading the booking first; the cap still holds", async () => {
    const {FieldValue} = require("firebase/compat/app").default.firestore;
    const join = (n) => parent(n).doc("bookings/b1").update({
      players: FieldValue.arrayUnion(`Player ${n}`),
      playerIds: FieldValue.arrayUnion(`parent${n}`),
    });
    await assertSucceeds(join(1));
    await assertSucceeds(parent(1).doc("bookings/b1").get());
    await assertFails(join(2));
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

  it("CRM not bought: locked; suspended: read-only", async () => {
    await seed({"venues/v1": {name: "V1", license: {modules: {crm: false}, status: "active"}}});
    await assertFails(admin("admin1@test.com").doc("venue_customers/v1__u1").get());
    await seed({"venues/v1": {name: "V1", license: crmLicense("suspended")}});
    await assertSucceeds(admin("admin1@test.com").doc("venue_customers/v1__u1").get());
    await assertFails(admin("admin1@test.com").doc("venue_customers/v1__u1").update({notes: "x"}));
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
