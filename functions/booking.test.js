// A new booking: who hears about it and what they get, and the iPhone sound
// on every push. No emulator needed: node functions/booking.test.js
const assert = require("assert");
const {announced, bookerPush, bookingCreated} = require("./booking");
const {multicastMessage} = require("./push");
const {confirmEmail} = require("./mail");
const {notWithCourt, placeIdOf, isTypedPlace} = require("./place");
const {bookingSlot} = require("./slots");

// Tuesday 22 December 2026, noon in Israel (the 23rd is a Wednesday).
const NOW = new Date(Date.UTC(2026, 11, 22, 10));
const booking = (more = {}) => ({
  userId: "u1", userName: "יוסי כהן", phone: "0500000010", stadiumId: "arena_1", stadiumName: "מגרש מרכזי",
  date: "23/12", time: "20:00 - 21:30", ...more,
});

/** Runs bookingCreated with recording senders; [fail] names steps that throw. */
async function created(b, fail = []) {
  const calls = [];
  const step = (name, args) => {
    calls.push([name, ...args]);
    if (fail.includes(name)) throw new Error(`${name} is down`);
  };
  const announcedIt = await bookingCreated(b, "bk1", {
    email: async (...a) => step("email", a),
    push: async (...a) => step("push", a),
    pushCourtAdmins: async (...a) => step("pushCourtAdmins", a),
    failed: (name) => calls.push(["failed", name]),
  }, NOW);
  return {announcedIt, calls};
}

const tests = [];
const test = (name, fn) => tests.push([name, fn]);

test("the booker gets a push: day name, date, time and court", async () => {
  const {announcedIt, calls} = await created(booking());
  assert.strictEqual(announcedIt, true);
  const push = calls.find((c) => c[0] === "push");
  assert.deepStrictEqual(push[1], ["u1"]);
  assert.deepStrictEqual(push[2], {
    title: "✅ ההזמנה נקבעה", body: "יום רביעי 23/12 20:00 - 21:30 · מגרש מרכזי", tag: "booked-bk1",
    link: "https://stadium-d5b5f.web.app/?join=bk1",
  });
});

test("besides the email, and the court admins still get theirs", async () => {
  const {calls} = await created(booking());
  assert.deepStrictEqual(calls.map((c) => c[0]), ["email", "push", "pushCourtAdmins"]);
  const [, b, day] = calls[0];
  assert.strictEqual(b.userId, "u1");
  assert.strictEqual(day.dayName, "רביעי");
  const [, stadiumId, msg] = calls[2];
  assert.strictEqual(stadiumId, "arena_1");
  assert.deepStrictEqual(msg, {
    title: "📅 הזמנה חדשה · יום רביעי 23/12 20:00 - 21:30", body: "יוסי כהן · 0500000010 · מגרש מרכזי", tag: "new-bk1",
  });
});

test("demo and manual bookings get nothing, like the email", async () => {
  for (const b of [
    booking({isDemo: true}), booking({isManual: true}), booking({userId: "manual"}), booking({userId: ""}),
    booking({userId: undefined}), null, undefined,
  ]) {
    const {announcedIt, calls} = await created(b);
    assert.strictEqual(announcedIt, false, JSON.stringify(b));
    assert.deepStrictEqual(calls, [], JSON.stringify(b));
    assert.strictEqual(announced(b), false);
  }
  // Only a real true counts.
  assert.strictEqual(announced(booking({isDemo: false, isManual: false})), true);
});

test("a failed email doesn't stop the pushes, nor a failed push the admins'", async () => {
  let {calls} = await created(booking(), ["email"]);
  assert.deepStrictEqual(calls.map((c) => c[0]), ["email", "failed", "push", "pushCourtAdmins"]);
  ({calls} = await created(booking(), ["push"]));
  assert.deepStrictEqual(calls.map((c) => c[0]), ["email", "push", "failed", "pushCourtAdmins"]);
});

test("a date that can't be read: the push goes out without a day name", async () => {
  assert.deepStrictEqual(bookerPush(booking({date: "?"}), "bk2", null),
    {title: "✅ ההזמנה נקבעה", body: "? 20:00 - 21:30 · מגרש מרכזי", tag: "booked-bk2", link: "https://stadium-d5b5f.web.app/?join=bk2"});
});

test("iPhone plays the default sound; Android and the web stay as they were", () => {
  const m = multicastMessage(["t1", "t2"], {title: "T", body: "B", tag: "booked-bk1"});
  assert.deepStrictEqual(m.tokens, ["t1", "t2"]);
  assert.deepStrictEqual(m.notification, {title: "T", body: "B"});
  assert.deepStrictEqual(m.apns, {headers: {"apns-collapse-id": "booked-bk1"}, payload: {aps: {sound: "default"}}});
  assert.deepStrictEqual(m.android, {priority: "high", notification: {tag: "booked-bk1"}});
  assert.strictEqual(m.webpush.notification.tag, "booked-bk1");
  assert.match(m.webpush.fcmOptions.link, /^https:/);
  assert.match(m.webpush.notification.icon, /\/icons\/Icon-192\.png$/);
  // No tag: none on Android or the web either, and the sound stays.
  const plain = multicastMessage(["t"], {title: "T", body: "B"});
  assert.deepStrictEqual(plain.android.notification, {});
  assert.strictEqual("tag" in plain.webpush.notification, false);
  assert.deepStrictEqual(plain.apns.payload.aps, {sound: "default"});
  assert.strictEqual("headers" in plain.apns, false);
  assert.strictEqual("data" in plain, false, "no link: nothing to open");
});

test("a tap opens the push's link: data.link in the app, the page on the web", () => {
  const m = multicastMessage(["t"], {title: "T", body: "B", tag: "lineup-bk1", link: "https://stadium-d5b5f.web.app/?join=bk1"});
  assert.deepStrictEqual(m.data, {link: "https://stadium-d5b5f.web.app/?join=bk1"});
  assert.strictEqual(m.webpush.fcmOptions.link, "https://stadium-d5b5f.web.app/?join=bk1");
  // A tag too long for iPhone's collapse id (64 bytes) is left off there only.
  const long = multicastMessage(["t"], {title: "T", body: "B", tag: "x".repeat(65)});
  assert.strictEqual("headers" in long.apns, false);
  assert.strictEqual(long.android.notification.tag, "x".repeat(65));
});

test("a player's own game: they hear it's ready and that no court was booked; no court admin does", async () => {
  const {calls} = await created(booking({ownGame: true, placeId: "arena_1", stadiumId: "", phone: undefined}));
  assert.deepStrictEqual(calls.map((c) => c[0]), ["email", "push"]);
  assert.strictEqual(calls[1][2].title, "⚽ המשחק נוצר");
  assert.ok(calls[1][2].body.endsWith("לא הוזמן מול המגרש"));
  const mail = confirmEmail({name: "יוסי", booking: booking({ownGame: true, placeId: "arena_1", stadiumId: ""}), day: {dayName: "רביעי", key: "23/12"}, court: null});
  assert.ok(mail.html.includes("לא הוזמן מול המגרש") && mail.html.includes("את המגרש סוגרים מול המגרש עצמו"));
});

test("a typed place: its name in the mail, no map to send people to", () => {
  const at = (more) => confirmEmail({name: "יוסי", booking: booking({ownGame: true, stadiumId: "", ...more}), day: {dayName: "רביעי", key: "23/12"}, court: undefined});
  const typed = at({placeId: "", stadiumName: "הגן <b>ליד</b> הבית", placeCity: "Haifa"});
  assert.ok(typed.html.includes("הגן &lt;b&gt;ליד&lt;/b&gt; הבית") && typed.html.includes("לא הוזמן מול המגרש"));
  assert.ok(!typed.html.includes("google.com/maps"));
  assert.ok(at({placeId: "arena_1"}).html.includes("google.com/maps"));
  assert.deepStrictEqual([isTypedPlace({ownGame: true, placeId: ""}), isTypedPlace({ownGame: true, placeId: "a"}), isTypedPlace({stadiumId: ""})], [true, false, false]);
  assert.strictEqual(bookingSlot({ownGame: true, placeCity: "Haifa"}).placeCity, "Haifa");
  assert.ok(!("placeCity" in bookingSlot({stadiumId: "a"})));
});

test("not with the court: own games and venues that aren't connected; an unknown court says nothing", () => {
  assert.strictEqual(notWithCourt({ownGame: true}, undefined), true);
  assert.strictEqual(notWithCourt({stadiumId: "a"}, {connected: false}), true);
  assert.strictEqual(notWithCourt({stadiumId: "a"}, {connected: true}), false);
  assert.strictEqual(notWithCourt({stadiumId: "a"}, undefined), false);
  assert.strictEqual(placeIdOf({stadiumId: "", placeId: "p"}), "p");
});

(async () => {
  let failed = 0;
  for (const [name, fn] of tests) {
    try {
      await fn();
      console.log("  ✔", name);
    } catch (e) {
      failed++;
      console.log("  ✘", name, "\n", e);
    }
  }
  console.log(failed ? `${failed} failed` : `${tests.length} passed`);
  process.exit(failed ? 1 : 0);
})();
