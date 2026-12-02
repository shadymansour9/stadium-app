// Store: the server places and cancels orders (prices and stock are never
// trusted from the app).
//
// store_products/{id}: venueId, name, description, photoUrl, price, category,
//   sizes ["S","M",...] (empty = one size), trackStock, stock {size|"": n}, active
// store_orders/{id}: venueId, userId, userName, phone, note, items, status,
//   price (= total), total, paymentStatus, amountPaid, placedAt ...
//   The app creates an order as status "placing" with items
//   [{productId, size, qty}]; placeOrder() checks the venue, the products,
//   the sizes and the stock in one transaction, prices each line from the
//   product and moves it to "new" (stock taken) or "rejected" (reason).
//   Cancelling a "new"/"ready" order gives the stock back (restock()).

const MAX_QTY = 10;
const MAX_LINES = 20;

/** The stock map key of a size ("_" for a product without sizes). */
const stockKey = (size) => String(size || "") || "_";

/** Pure check + pricing for an order against the products (by id). */
function priceOrder(order, products) {
  const items = Array.isArray(order.items) ? order.items : [];
  if (!items.length || items.length > MAX_LINES) return {error: "empty"};
  const need = {};
  const lines = [];
  for (const it of items) {
    const p = products[it.productId];
    const qty = Number(it.qty);
    const size = String(it.size || "");
    if (!p || p.venueId !== order.venueId || p.active === false) return {error: "unavailable", productId: it.productId};
    if (!Number.isInteger(qty) || qty < 1 || qty > MAX_QTY) return {error: "quantity", productId: it.productId};
    const sizes = Array.isArray(p.sizes) ? p.sizes : [];
    if (sizes.length ? !sizes.includes(size) : size !== "") return {error: "size", productId: it.productId};
    const key = `${it.productId}|${size}`;
    need[key] = (need[key] || 0) + qty;
    if (p.trackStock === true && need[key] > Number((p.stock || {})[stockKey(size)] || 0)) {
      return {error: "stock", productId: it.productId, size};
    }
    const price = Number(p.price || 0);
    lines.push({productId: it.productId, name: p.name || "", size, qty, price, photoUrl: p.photoUrl || ""});
  }
  const total = lines.reduce((s, l) => s + l.price * l.qty, 0);
  return {lines, total, need};
}

/** [fs]: {FieldValue, FieldPath} of firebase-admin. */
async function placeOrder(db, orderId, {FieldValue, FieldPath}) {
  return db.runTransaction(async (tx) => {
    const ref = db.collection("store_orders").doc(orderId);
    const snap = await tx.get(ref);
    const order = snap.exists ? snap.data() : null;
    if (!order || order.status !== "placing") return null;
    const ids = [...new Set((order.items || []).map((i) => i.productId).filter((x) => typeof x === "string" && x))];
    const products = {};
    for (const id of ids) {
      const p = await tx.get(db.collection("store_products").doc(id));
      if (p.exists) products[id] = p.data();
    }
    const r = priceOrder(order, products);
    if (r.error) {
      tx.update(ref, {status: "rejected", reason: r.error, rejectedProduct: r.productId || "", rejectedSize: r.size || ""});
      return "rejected";
    }
    for (const [key, qty] of Object.entries(r.need)) {
      const [id, size] = key.split("|");
      if (products[id].trackStock === true) {
        tx.update(db.collection("store_products").doc(id), new FieldPath("stock", stockKey(size)), FieldValue.increment(-qty));
      }
    }
    tx.update(ref, {
      status: "new", items: r.lines, total: r.total, price: r.total,
      paymentStatus: r.total > 0 ? "unpaid" : "paid", amountPaid: 0, placedAt: FieldValue.serverTimestamp(),
    });
    return "new";
  });
}

/** A cancelled order's stock goes back, once. */
async function restock(db, orderId, {FieldValue, FieldPath}) {
  return db.runTransaction(async (tx) => {
    const ref = db.collection("store_orders").doc(orderId);
    const snap = await tx.get(ref);
    const order = snap.exists ? snap.data() : null;
    if (!order || order.status !== "cancelled" || order.restocked === true) return false;
    const products = {};
    for (const it of order.items || []) {
      if (!(it.productId in products)) {
        const p = await tx.get(db.collection("store_products").doc(it.productId));
        products[it.productId] = p.exists ? p.data() : null;
      }
    }
    for (const it of order.items || []) {
      const p = products[it.productId];
      if (p && p.trackStock === true) {
        tx.update(db.collection("store_products").doc(it.productId), new FieldPath("stock", stockKey(it.size)), FieldValue.increment(Number(it.qty) || 0));
      }
    }
    tx.update(ref, {restocked: true});
    return true;
  });
}

module.exports = {priceOrder, placeOrder, restock, stockKey, MAX_QTY};
