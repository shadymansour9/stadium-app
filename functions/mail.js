// Pure helpers for the daily court report and the game reminders: dates in
// Israel time, booking amounts, the Excel file and the email HTML. No Firebase
// calls here, so test/preview.js can render them from sample data.
const ExcelJS = require("exceljs");
const {notWithCourt, isOwnGame, isTypedPlace, NOT_BOOKED, NOT_CONNECTED_NOTE} = require("./place");

const APP_URL = "https://stadium-d5b5f.web.app";
const DAY_NAMES = ["ראשון", "שני", "שלישי", "רביעי", "חמישי", "שישי", "שבת"];

/** Today in Israel, moved by [offset] days: {key: "d/M", dayName, date: Date (UTC noon)}. */
function israelDay(offset = 0, now = new Date()) {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Asia/Jerusalem", year: "numeric", month: "numeric", day: "numeric",
  }).formatToParts(now);
  const get = (t) => Number(parts.find((p) => p.type === t).value);
  const d = new Date(Date.UTC(get("year"), get("month") - 1, get("day") + offset, 12));
  return {
    key: `${d.getUTCDate()}/${d.getUTCMonth() + 1}`,
    dayName: DAY_NAMES[d.getUTCDay()],
    date: d,
  };
}

/**
 * The day of a "d/M" key, like israelDay(). Dates carry no year, so (as in the
 * app) one more than 180 days in the past means next year.
 */
function dayOfKey(key, now = new Date()) {
  const [d, m] = String(key || "").split("/").map(Number);
  if (!d || !m) return null;
  const today = israelDay(0, now).date;
  let date = new Date(Date.UTC(today.getUTCFullYear(), m - 1, d, 12));
  if (today - date > 180 * 864e5) date = new Date(Date.UTC(today.getUTCFullYear() + 1, m - 1, d, 12));
  return {key: `${d}/${m}`, dayName: DAY_NAMES[date.getUTCDay()], date};
}

/** Whether a game ("d/M" + "HH:MM - HH:MM") hasn't started yet, Israel time. */
function isUpcoming(dateKey, time, now = new Date()) {
  const day = dayOfKey(dateKey, now);
  if (!day) return false;
  const today = israelDay(0, now).date;
  if (day.date > today) return true;
  if (day.date < today) return false;
  const m = minutesUntil(time, now);
  return m !== null && m > 0;
}

/** Same as bookingAmount() in the app: first number in "₪200/2hr". */
function bookingAmount(b) {
  if (typeof b.priceAmount === "number") return b.priceAmount;
  const n = parseInt(String(b.price || "0").split("/")[0].replace(/[^0-9]/g, ""), 10);
  return Number.isFinite(n) ? n : 0;
}

const startOf = (b) => String(b.time || "").split("-")[0].trim();
const byTime = (a, b) => startOf(a).localeCompare(startOf(b));
const isPaid = (b) => b.paymentStatus === "paid";
const payLabel = (b) => (b.paymentStatus === "paid" ? "שולם" : b.paymentStatus === "unpaid" ? "לא שולם" : "");

function summary(list) {
  return {
    count: list.length,
    income: list.reduce((s, b) => s + bookingAmount(b), 0),
    paid: list.filter(isPaid).reduce((s, b) => s + bookingAmount(b), 0),
    unpaid: list.filter((b) => b.paymentStatus === "unpaid").length,
  };
}

// Times like "18:00 - 20:00" must stay left-to-right inside Hebrew text.
const ltr = (s) => `<span dir="ltr" style="unicode-bidi:isolate">${esc(s)}</span>`;
const sportEmoji = (b) => (/^(tennis|padel)$/i.test(String(b.sport || "")) ? "🎾" : "⚽");

/**
 * {address, mapsUrl} of a booking's court for emails. None for a place the
 * player typed: searching the map for "the court by the school" would send
 * people somewhere else.
 */
function courtPlace(court, booking) {
  if (isTypedPlace(booking)) return {address: "", mapsUrl: ""};
  const {stadiumName} = booking;
  const c = court || {};
  const address = String(c.address || c.location || "").trim();
  const query = [stadiumName || c.name || "", c.address || c.location || ""].filter(Boolean).join(" ");
  const mapsUrl = c.mapsLink || (query ? `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(query)}` : "");
  return {address, mapsUrl};
}

/** Under a game nobody booked with the court: says so, in so many words. */
const notBookedHtml = `<p style="margin:14px 0;padding:10px 12px;background:#fff7e6;border-radius:8px"><b>${NOT_BOOKED}.</b> ${NOT_CONNECTED_NOTE}</p>`;

const navButton = (url) => (url
  ? `<p style="margin:14px 0"><a href="${esc(url)}" style="display:inline-block;border:1px solid #1a73e8;color:#1a73e8;padding:8px 16px;border-radius:10px;text-decoration:none;font-weight:700">📍 ניווט למגרש</a></p>`
  : "");

const esc = (s) => String(s == null ? "" : s)
  .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

/** Excel with one sheet per day, right-to-left. Returns a Buffer. */
async function reportWorkbook(days) {
  const wb = new ExcelJS.Workbook();
  wb.creator = "Stadium IL";
  for (const {title, list} of days) {
    const ws = wb.addWorksheet(title.replace(/[\\/?*[\]:]/g, "-").slice(0, 31), {
      views: [{rightToLeft: true, state: "frozen", ySplit: 1}],
    });
    ws.columns = [
      {header: "שעה", key: "time", width: 15},
      {header: "מגרש", key: "court", width: 22},
      {header: "שם", key: "name", width: 20},
      {header: "טלפון", key: "phone", width: 14},
      {header: "קוד הזמנה", key: "code", width: 11},
      {header: "שחקנים", key: "players", width: 9},
      {header: "מחיר (₪)", key: "amount", width: 10},
      {header: "תשלום", key: "pay", width: 10},
    ];
    ws.getRow(1).font = {bold: true};
    for (const b of [...list].sort(byTime)) {
      ws.addRow({
        time: b.time || "", court: b.stadiumName || "", name: b.userName || "",
        phone: b.phone || "", code: b.bookingCode || "",
        players: (b.players || []).length, amount: bookingAmount(b), pay: payLabel(b),
      });
    }
    const s = summary(list);
    ws.addRow({});
    ws.addRow({time: "סה\"כ", players: s.count, amount: s.income}).font = {bold: true};
  }
  return Buffer.from(await wb.xlsx.writeBuffer());
}

function bookingRowsHtml(list) {
  if (!list.length) return `<p style="color:#666">אין הזמנות.</p>`;
  const rows = [...list].sort(byTime).map((b) => `
    <tr>
      <td style="padding:6px 8px;border-bottom:1px solid #eee;white-space:nowrap"><b>${ltr(b.time)}</b></td>
      <td style="padding:6px 8px;border-bottom:1px solid #eee">${esc(b.userName)}<br><span style="color:#888;font-size:12px">${esc(b.stadiumName)} · #${esc(b.bookingCode)}</span></td>
      <td style="padding:6px 8px;border-bottom:1px solid #eee;white-space:nowrap">₪${bookingAmount(b)}</td>
      <td style="padding:6px 8px;border-bottom:1px solid #eee;white-space:nowrap;color:${isPaid(b) ? "#2e7d32" : "#c62828"}">${esc(payLabel(b))}</td>
    </tr>`).join("");
  return `<table style="width:100%;border-collapse:collapse;font-size:14px">${rows}</table>`;
}

function shell(inner) {
  return `<!doctype html><html dir="rtl" lang="he"><body style="margin:0;background:#f4f5f7;font-family:Arial,Helvetica,sans-serif;color:#1a1d21">
  <div style="max-width:560px;margin:0 auto;padding:20px">
    <div style="background:#1a1d21;padding:12px 18px;border-radius:12px 12px 0 0">
      <table style="border-collapse:collapse"><tr>
        <td style="padding:0"><img src="${APP_URL}/icons/Icon-192.png" width="36" height="36" alt="" style="display:block;border-radius:9px"></td>
        <td style="padding:0 10px;color:#d4e57a;font-weight:900;font-size:18px;font-family:Arial,Helvetica,sans-serif">STADIUM IL</td>
      </tr></table>
    </div>
    <div style="background:#fff;padding:18px;border-radius:0 0 12px 12px;direction:rtl;text-align:right">${inner}</div>
    <p style="color:#999;font-size:11px;text-align:center;margin-top:12px">נשלח אוטומטית מ-Stadium IL · <a href="${APP_URL}" style="color:#999">${APP_URL.replace("https://", "")}</a></p>
  </div></body></html>`;
}

/** Daily report for one court admin. */
function reportEmail({courtNames, yesterday, today, yList, tList, fixedToday = [], extraHtml = ""}) {
  const fixedHtml = fixedToday.length ? `
    <h3 style="margin:20px 0 8px">שעות קבועות היום</h3>
    <table style="width:100%;border-collapse:collapse;font-size:14px">${[...fixedToday]
      .sort((a, b) => fixedTime(a).localeCompare(fixedTime(b))).map((f) => `
      <tr>
        <td style="padding:6px 8px;border-bottom:1px solid #eee;white-space:nowrap"><b>${ltr(fixedTime(f))}</b></td>
        <td style="padding:6px 8px;border-bottom:1px solid #eee">${esc(f.reason || "")}<br><span style="color:#888;font-size:12px">${esc(f.stadiumName || "")} · ${f.kind === "school" ? "בית ספר" : f.kind === "other" ? "אחר" : "קבוצה"}</span></td>
      </tr>`).join("")}</table>` : "";
  const y = summary(yList);
  const t = summary(tList);
  const stat = (label, value) => `<td style="padding:10px;background:#f4f5f7;border-radius:8px;text-align:center"><div style="font-size:20px;font-weight:900">${value}</div><div style="color:#666;font-size:12px">${label}</div></td>`;
  const html = shell(`
    <h2 style="margin:0 0 4px">בוקר טוב! הדוח היומי שלך</h2>
    <p style="margin:0 0 16px;color:#666">${esc(courtNames.join(", "))}</p>
    <h3 style="margin:0 0 8px">אתמול · יום ${yesterday.dayName} ${yesterday.key}</h3>
    <table style="width:100%;border-spacing:6px"><tr>
      ${stat("הזמנות", y.count)}${stat("הכנסה", "₪" + y.income)}${stat("לא שולמו", y.unpaid)}
    </tr></table>
    ${bookingRowsHtml(yList)}
    <h3 style="margin:20px 0 8px">היום · יום ${today.dayName} ${today.key} (${t.count} הזמנות)</h3>
    ${bookingRowsHtml(tList)}
    ${fixedHtml}
    ${extraHtml}
    <p style="margin-top:18px">הקובץ המלא של ההזמנות מצורף כ-Excel.</p>
    <p style="text-align:center;margin-top:18px"><a href="${APP_URL}" style="background:#d4e57a;color:#1a1d21;padding:10px 22px;border-radius:10px;text-decoration:none;font-weight:900">לניהול המגרש</a></p>
    <p style="color:#999;font-size:11px;margin-top:16px">לא רוצה לקבל את הדוח? כתוב לנו ונפסיק לשלוח.</p>`);
  const subject = `דוח יומי · ${courtNames.join(", ")} · ${yesterday.key}: ${y.count} הזמנות, ₪${y.income}`;
  return {subject, html};
}

/**
 * Reminder before a game. [when] is "tomorrow" (sent at 20:00 the evening
 * before) or "today" (a booking made the same day, a few hours before).
 * A weekly fixed slot is passed as a booking-like object with fixed: true.
 */
function reminderEmail({name, booking, day, court, when = "tomorrow"}) {
  const place = courtPlace(court, booking);
  const address = esc(place.address);
  const maps = navButton(place.mapsUrl);
  const fixed = booking.fixed === true;
  const word = when === "today" ? "היום" : "מחר";
  const headline = fixed ? `${word} יש לך את השעה הקבועה שלך` : `${word} יש לך משחק`;
  const notBooked = notWithCourt(booking, court);
  const notComing = notBooked
    ? (fixed ? "לא משחקים הפעם? ב\"המשחקים שלי\" אפשר לדלג על התאריך."
      : "לא מגיעים? עדכנו באפליקציה, כדי שמישהו אחר יוכל להיכנס במקומכם.")
    : fixed
    ? "לא מגיעים הפעם? ב\"המשחקים שלי\" לוחצים \"לא מגיעים? לפנות תאריך\", כדי שאחרים יוכלו לתפוס את השעה."
    : "לא מגיעים? בטלו או צאו מהמשחק באפליקציה, כדי שאחרים יוכלו לתפוס את השעה.";
  const row = (label, value) => `<tr><td style="color:#666;padding-left:12px">${label}</td><td>${value}</td></tr>`;
  const html = shell(`
    <h2 style="margin:0 0 8px">${name ? `היי ${esc(name)}, ` : ""}${headline} ${sportEmoji(booking)}</h2>
    <table style="font-size:15px;border-spacing:0 6px">
      ${row("מתי", `<b>יום ${day.dayName} ${day.key} · ${ltr(booking.time)}</b>`)}
      ${row("איפה", `<b>${esc(booking.stadiumName)}</b>${address ? `<br>${address}` : ""}`)}
      ${booking.bookingCode ? row(isOwnGame(booking) ? "קוד הצטרפות" : "קוד הזמנה", `<b>#${esc(booking.bookingCode)}</b>`) : ""}
      ${(booking.players || []).length ? row("שחקנים", (booking.players || []).length) : ""}
      ${fixed ? row("סוג", "שעה קבועה כל שבוע") : ""}
    </table>
    ${notBooked ? notBookedHtml : ""}
    ${maps}
    <p style="color:#666">${notComing}</p>
    <p style="text-align:center;margin-top:18px"><a href="${APP_URL}" style="background:#d4e57a;color:#1a1d21;padding:10px 22px;border-radius:10px;text-decoration:none;font-weight:900">למשחקים שלי</a></p>`);
  return {subject: `תזכורת: ${word} ${booking.time} · ${booking.stadiumName}`, html};
}

/** Right after booking: the booking is set (or the player's own game is ready). */
function confirmEmail({name, booking, day, court}) {
  const place = courtPlace(court, booking);
  const address = esc(place.address);
  const maps = navButton(place.mapsUrl);
  const row = (label, value) => `<tr><td style="color:#666;padding-left:12px">${label}</td><td>${value}</td></tr>`;
  const own = isOwnGame(booking);
  const done = own ? "המשחק נוצר" : "ההזמנה נקבעה";
  const html = shell(`
    <h2 style="margin:0 0 8px">${name ? `${esc(name)}, ` : ""}${done} ${own ? "⚽" : "✅"}</h2>
    <table style="font-size:15px;border-spacing:0 6px">
      ${row("מתי", `<b>יום ${day.dayName} ${day.key} · ${ltr(booking.time)}</b>`)}
      ${row("איפה", `<b>${esc(booking.stadiumName)}</b>${address ? `<br>${address}` : ""}`)}
      ${booking.bookingCode ? row(own ? "קוד הצטרפות" : "קוד הזמנה", `<b>#${esc(booking.bookingCode)}</b>`) : ""}
      ${booking.price ? row("מחיר", ltr(booking.price)) : ""}
    </table>
    ${own ? notBookedHtml : ""}
    ${maps}
    <p style="color:#666">נשלח לך תזכורת לפני המשחק. שלחו לחברים את הקישור מהאפליקציה כדי שיצטרפו. לא מגיעים? בטלו באפליקציה.</p>
    <p style="text-align:center;margin-top:18px"><a href="${APP_URL}" style="background:#d4e57a;color:#1a1d21;padding:10px 22px;border-radius:10px;text-decoration:none;font-weight:900">למשחקים שלי</a></p>`);
  return {subject: `${done}: יום ${day.dayName} ${day.key} ${booking.time} · ${booking.stadiumName}`, html};
}

/** "yyyy-MM-dd" of a day from israelDay(). */
const isoDate = (day) => day.date.toISOString().slice(0, 10);

/**
 * Whether a weekly fixed slot (recurring_blocks doc) takes place on [day]:
 * right weekday, still active, not past its "until" date, and not freed
 * for that date. Same rules as the app's fixed-slot helpers.
 */
function fixedOn(block, day) {
  if (block.active === false) return false;
  const days = Array.isArray(block.days) && block.days.length ? block.days : [block.dayOfWeek];
  if (!days.map(Number).includes(day.date.getUTCDay())) return false;
  if (block.until && isoDate(day) > block.until) return false;
  if ((block.skipDates || []).includes(day.key)) return false;
  return true;
}

/** Time label of a fixed slot ("16:00 - 20:00"). */
const fixedTime = (block) => (block.startTime && block.endTime ? `${block.startTime} - ${block.endTime}` : block.time || "");

/** Minutes from now (Israel) until a booking's start time today. */
function minutesUntil(time, now = new Date()) {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Asia/Jerusalem", hour: "numeric", minute: "numeric", hourCycle: "h23",
  }).formatToParts(now);
  const nowMin = Number(parts.find((p) => p.type === "hour").value) * 60 + Number(parts.find((p) => p.type === "minute").value);
  const [h, m] = String(time || "").split("-")[0].trim().split(":").map(Number);
  if (!Number.isFinite(h)) return null;
  return h * 60 + (m || 0) - nowMin;
}

/**
 * A cancelled game. [to] is "player" (booker or someone who joined) or
 * "admin" (the court's admin: the time is free again). [fixed] is a weekly
 * fixed slot freed for one date instead of a deleted booking. [court]: as
 * courtsById() gives it, to know a game that wasn't booked with the court.
 */
function cancelEmail({to, name, booking, day, court}) {
  const fixed = booking.fixed === true;
  const when = `יום ${day.dayName} ${day.key} · ${ltr(booking.time)}`;
  const row = (label, value) => `<tr><td style="color:#666;padding-left:12px">${label}</td><td>${value}</td></tr>`;
  let headline;
  let text;
  let subject;
  if (to === "admin") {
    headline = fixed ? "שעה קבועה התפנתה" : "הזמנה בוטלה, השעה התפנתה";
    text = fixed
      ? `${esc(booking.reason || "הקבוצה")} לא מגיעים בתאריך הזה. השעה פתוחה להזמנה רק הפעם, ובשבוע הבא היא חוזרת להיות קבועה.`
      : "השעה פתוחה שוב להזמנה באפליקציה.";
    subject = `${fixed ? "שעה קבועה התפנתה" : "הזמנה בוטלה"}: ${day.key} ${booking.time} · ${booking.stadiumName}`;
  } else {
    headline = `${name ? `היי ${esc(name)}, ` : ""}המשחק בוטל`;
    text = notWithCourt(booking, court)
      ? "אם לא ביטלתם בעצמכם ויש שאלה, אפשר לפנות למארגן המשחק. אם סגרתם מגרש, בטלו אותו גם מול המגרש עצמו."
      : "אם לא ביטלתם בעצמכם ויש שאלה, אפשר לפנות למגרש. רוצים לשחק בכל זאת? אפשר להזמין שעה אחרת באפליקציה.";
    subject = `המשחק בוטל: ${day.key} ${booking.time} · ${booking.stadiumName}`;
  }
  const html = shell(`
    <h2 style="margin:0 0 8px">${headline}</h2>
    <table style="font-size:15px;border-spacing:0 6px">
      ${row("מתי", `<b>${when}</b>`)}
      ${row("איפה", `<b>${esc(booking.stadiumName)}</b>`)}
      ${to === "admin" && booking.userName ? row("הזמין/ה", `${esc(booking.userName)}${booking.phone ? ` · ${ltr(booking.phone)}` : ""}`) : ""}
      ${booking.bookingCode ? row(isOwnGame(booking) ? "קוד הצטרפות" : "קוד הזמנה", `#${esc(booking.bookingCode)}`) : ""}
    </table>
    <p style="color:#666">${text}</p>
    <p style="text-align:center;margin-top:18px"><a href="${APP_URL}" style="background:#d4e57a;color:#1a1d21;padding:10px 22px;border-radius:10px;text-decoration:none;font-weight:900">${to === "admin" ? "לניהול המגרש" : notWithCourt(booking, court) ? "לאפליקציה" : "להזמנה חדשה"}</a></p>`);
  return {subject, html};
}

/** Minutes range of "HH:MM - HH:MM" (end 00:00 = midnight). */
function timeRange(label) {
  const [a, b] = String(label || "").split("-").map((t) => t.trim());
  const toMin = (t) => {
    const [h, m] = String(t || "").split(":").map(Number);
    return Number.isFinite(h) ? h * 60 + (m || 0) : null;
  };
  const start = toMin(a);
  let end = toMin(b);
  if (start === null) return null;
  if (end === null || end <= start) end = end === 0 || end === null ? 1440 : end + 1440;
  return [start, end];
}

/** Whether two time labels overlap. */
function timesOverlap(x, y) {
  const a = timeRange(x);
  const b = timeRange(y);
  return !!a && !!b && a[0] < b[1] && b[0] < a[1];
}

/** A time someone waited for is free now. */
function waitlistEmail({name, entry, day}) {
  const html = shell(`
    <h2 style="margin:0 0 8px">${name ? `היי ${esc(name)}, ` : ""}השעה שחיכית לה התפנתה! 🔔</h2>
    <table style="font-size:15px;border-spacing:0 6px">
      <tr><td style="color:#666;padding-left:12px">מתי</td><td><b>יום ${day.dayName} ${day.key} · ${ltr(entry.time)}</b></td></tr>
      <tr><td style="color:#666;padding-left:12px">איפה</td><td><b>${esc(entry.stadiumName)}</b></td></tr>
    </table>
    <p style="color:#666">מי שמזמין ראשון תופס, אז כדאי למהר.</p>
    <p style="text-align:center;margin-top:18px"><a href="${APP_URL}" style="background:#d4e57a;color:#1a1d21;padding:10px 22px;border-radius:10px;text-decoration:none;font-weight:900">להזמין עכשיו</a></p>`);
  return {subject: `התפנה! ${day.key} ${entry.time} · ${entry.stadiumName}`, html};
}

/** The court admin marked that the booker didn't come. */
function noShowEmail({name, booking, day, count, limit}) {
  const left = limit - count;
  const warn = left > 0
    ? `אחרי ${limit} פעמים אפשר יהיה להזמין רק דרך המגרש בטלפון (נשארו ${left}).`
    : "מעכשיו מזמינים דרך המגרש בטלפון.";
  const html = shell(`
    <h2 style="margin:0 0 8px">${name ? `היי ${esc(name)}, ` : ""}סומן שלא הגעת להזמנה</h2>
    <table style="font-size:15px;border-spacing:0 6px">
      <tr><td style="color:#666;padding-left:12px">מתי</td><td><b>יום ${day.dayName} ${day.key} · ${ltr(booking.time)}</b></td></tr>
      <tr><td style="color:#666;padding-left:12px">איפה</td><td><b>${esc(booking.stadiumName)}</b></td></tr>
    </table>
    <p>זו הפעם ה-${count}. ${warn}</p>
    <p style="color:#666">לא מגיעים? מבטלים באפליקציה מראש, כדי שאחרים יוכלו לשחק. אם זו טעות, אפשר לפנות למגרש.</p>`);
  return {subject: `סומן שלא הגעת: ${day.key} ${booking.time} · ${booking.stadiumName}`, html};
}

module.exports = {
  israelDay, dayOfKey, isUpcoming, bookingAmount, summary, reportWorkbook, reportEmail, reminderEmail,
  cancelEmail, waitlistEmail, noShowEmail, confirmEmail, timesOverlap, fixedOn, fixedTime, minutesUntil, APP_URL,
  shell, esc, ltr,
};
