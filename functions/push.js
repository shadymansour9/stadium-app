// Push notifications (Firebase Cloud Messaging). The app saves each device's
// token on users/{uid}.fcmTokens (web: Chrome on Android/computers, iPhone
// when the site is added to the home screen; and the Android app).
const admin = require("firebase-admin");
const logger = require("firebase-functions/logger");
const {APP_URL} = require("./mail");

/** {uid: [tokens]} from users docs (fcmTokens, and the older single fcmToken). */
async function tokensOf(uids) {
  const out = {};
  const db = admin.firestore();
  const list = [...new Set(uids)].filter((u) => typeof u === "string" && u && u !== "manual");
  const docs = await Promise.all(list.map((uid) => db.collection("users").doc(uid).get()));
  docs.forEach((d, i) => {
    if (!d.exists) return;
    const data = d.data();
    const t = new Set([...(data.fcmTokens || []), ...(data.fcmToken ? [data.fcmToken] : [])]);
    if (t.size) out[list[i]] = [...t];
  });
  return out;
}

/**
 * The message for [tokens]. iPhone (apns) plays the default sound; Android
 * and the web use their own settings. [tag]: a newer push with the same tag
 * replaces the older one (apns-collapse-id on iPhone). [link]: the STADIUM
 * link a tap opens (data.link in the app, the page on the web).
 */
function multicastMessage(tokens, {title, body, tag, link}) {
  const collapse = tag && Buffer.byteLength(tag) <= 64 ? {headers: {"apns-collapse-id": tag}} : {};
  return {
    tokens,
    notification: {title, body},
    ...(link ? {data: {link}} : {}),
    webpush: {
      fcmOptions: {link: link || APP_URL},
      notification: {icon: `${APP_URL}/icons/Icon-192.png`, badge: `${APP_URL}/icons/Icon-192.png`, ...(tag ? {tag} : {})},
    },
    android: {priority: "high", notification: {...(tag ? {tag} : {})}},
    apns: {...collapse, payload: {aps: {sound: "default"}}},
  };
}

/**
 * Sends one notification to every device of [uids]. Tokens that no longer
 * work are removed from the user's profile. Never throws.
 */
async function sendPush(uids, {title, body, tag, link}) {
  try {
    const byUser = await tokensOf(uids);
    const pairs = Object.entries(byUser).flatMap(([uid, ts]) => ts.map((t) => [uid, t]));
    if (!pairs.length) return 0;
    let sent = 0;
    for (let i = 0; i < pairs.length; i += 500) {
      const chunk = pairs.slice(i, i + 500);
      const res = await admin.messaging().sendEachForMulticast(multicastMessage(chunk.map(([, t]) => t), {title, body, tag, link}));
      sent += res.successCount;
      const dead = [];
      res.responses.forEach((r, j) => {
        const code = r.error && r.error.code;
        if (code === "messaging/registration-token-not-registered" || code === "messaging/invalid-registration-token") {
          dead.push(chunk[j]);
        }
      });
      await Promise.all(dead.map(([uid, t]) => admin.firestore().collection("users").doc(uid)
        .set({fcmTokens: admin.firestore.FieldValue.arrayRemove(t)}, {merge: true}).catch(() => {})));
    }
    return sent;
  } catch (e) {
    logger.error("push failed", {error: String(e)});
    return 0;
  }
}

/** Uids of accounts with these emails (court admins are listed by email). */
async function uidsByEmails(emails) {
  const list = [...new Set(emails)].filter(Boolean);
  const uids = [];
  for (let i = 0; i < list.length; i += 100) {
    const res = await admin.auth().getUsers(list.slice(i, i + 100).map((email) => ({email})));
    res.users.forEach((u) => uids.push(u.uid));
  }
  return uids;
}

module.exports = {sendPush, uidsByEmails, multicastMessage};
