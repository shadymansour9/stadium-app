// Store order placing against the Firestore emulator (no rules: this is the
// server's own transaction). Run from the project root:
//   firebase emulators:exec --only firestore --project demo-stadium "node functions/store.test.js"
const assert = require("assert");
const admin = require("firebase-admin");
const {priceOrder, placeOrder, restock} = require("./store");

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error("run inside firebase emulators:exec");
admin.initializeApp({projectId: "demo-stadium"});
const db = admin.firestore();
const fs = {FieldValue: admin.firestore.FieldValue, FieldPath: admin.firestore.FieldPath};

async function clear() {
  for (const c of ["store_products", "store_orders"]) {
    const snap = await db.collection(c).get();
    await Promise.all(snap.docs.map((d) => d.ref.delete()));
  }
}

const shirt = {venueId: "v1", name: "Shirt", price: 80, sizes: ["S", "M", "L"], trackStock: true, stock: {S: 0, M: 5, L: 2}, active: true};

async function run(name, fn) {
  await clear();
  await fn();
  console.log("  ✔", name);
}

(async () => {
  // Pure pricing rules.
  assert.strictEqual(priceOrder({venueId: "v1", items: [{productId: "p", size: "M", qty: 2}]}, {p: shirt}).total, 160);
  assert.strictEqual(priceOrder({venueId: "v2", items: [{productId: "p", size: "M", qty: 1}]}, {p: shirt}).error, "unavailable");
  assert.strictEqual(priceOrder({venueId: "v1", items: [{productId: "p", size: "XL", qty: 1}]}, {p: shirt}).error, "size");
  assert.strictEqual(priceOrder({venueId: "v1", items: [{productId: "p", size: "S", qty: 1}]}, {p: shirt}).error, "stock");
  assert.strictEqual(priceOrder({venueId: "v1", items: [{productId: "p", size: "L", qty: 1}, {productId: "p", size: "L", qty: 2}]}, {p: shirt}).error, "stock");
  assert.strictEqual(priceOrder({venueId: "v1", items: [{productId: "p", size: "M", qty: 0}]}, {p: shirt}).error, "quantity");
  assert.strictEqual(priceOrder({venueId: "v1", items: [{productId: "p", size: "M", qty: 1, price: 1}]}, {p: shirt}).lines[0].price, 80);
  console.log("  ✔ pricing and checks");

  await run("20 orders at once for 5 shirts: exactly 5 placed, stock 0, never below", async () => {
    await db.doc("store_products/p1").set(shirt);
    const ids = [];
    for (let i = 0; i < 20; i++) {
      const ref = db.collection("store_orders").doc();
      await ref.set({venueId: "v1", userId: `u${i}`, status: "placing", items: [{productId: "p1", size: "M", qty: 1}]});
      ids.push(ref.id);
    }
    const results = await Promise.all(ids.map((id) => placeOrder(db, id, fs)));
    assert.strictEqual(results.filter((r) => r === "new").length, 5);
    assert.strictEqual(results.filter((r) => r === "rejected").length, 15);
    const p = (await db.doc("store_products/p1").get()).data();
    assert.strictEqual(p.stock.M, 0);
    assert.strictEqual(p.stock.L, 2);
  });

  await run("a cancelled order gives its stock back once; the price comes from the product", async () => {
    await db.doc("store_products/p1").set(shirt);
    const ref = db.collection("store_orders").doc();
    await ref.set({venueId: "v1", userId: "u1", status: "placing", items: [{productId: "p1", size: "L", qty: 2, price: 1}]});
    assert.strictEqual(await placeOrder(db, ref.id, fs), "new");
    const o = (await ref.get()).data();
    assert.strictEqual(o.total, 160);
    assert.strictEqual((await db.doc("store_products/p1").get()).data().stock.L, 0);
    await ref.update({status: "cancelled"});
    assert.strictEqual(await restock(db, ref.id, fs), true);
    assert.strictEqual(await restock(db, ref.id, fs), false);
    assert.strictEqual((await db.doc("store_products/p1").get()).data().stock.L, 2);
  });

  await run("products without sizes or without stock tracking", async () => {
    await db.doc("store_products/cap").set({venueId: "v1", name: "Cap", price: 40, sizes: [], trackStock: true, stock: {_: 1}, active: true});
    await db.doc("store_products/water").set({venueId: "v1", name: "Water", price: 5, sizes: [], trackStock: false, active: true});
    const a = db.collection("store_orders").doc();
    await a.set({venueId: "v1", userId: "u1", status: "placing", items: [{productId: "cap", size: "", qty: 1}, {productId: "water", size: "", qty: 10}]});
    assert.strictEqual(await placeOrder(db, a.id, fs), "new");
    assert.strictEqual((await a.get()).data().total, 90);
    assert.strictEqual((await db.doc("store_products/cap").get()).data().stock._, 0);
    const b = db.collection("store_orders").doc();
    await b.set({venueId: "v1", userId: "u2", status: "placing", items: [{productId: "cap", size: "", qty: 1}]});
    assert.strictEqual(await placeOrder(db, b.id, fs), "rejected");
  });

  console.log("store tests passed");
  process.exit(0);
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
