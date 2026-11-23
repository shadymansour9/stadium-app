// Pure helpers for the daily court report and the game reminders: dates in
// Israel time, booking amounts, the Excel file and the email HTML. No Firebase
// calls here, so test/preview.js can render them from sample data.
const ExcelJS = require("exceljs");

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
const sportEmoji = (b) => (b.sport === "tennis" || b.sport === "padel" ? "🎾" : "⚽");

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
    <div style="background:#1a1d21;color:#d4e57a;padding:14px 18px;border-radius:12px 12px 0 0;font-weight:900;font-size:18px">STADIUM IL</div>
    <div style="background:#fff;padding:18px;border-radius:0 0 12px 12px;direction:rtl;text-align:right">${inner}</div>
    <p style="color:#999;font-size:11px;text-align:center;margin-top:12px">נשלח אוטומטית מ-Stadium IL · <a href="${APP_URL}" style="color:#999">${APP_URL.replace("https://", "")}</a></p>
  </div></body></html>`;
}

/** Daily report for one court admin. */
function reportEmail({courtNames, yesterday, today, yList, tList}) {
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
    <p style="margin-top:18px">הקובץ המלא מצורף כ-Excel.</p>
    <p style="text-align:center;margin-top:18px"><a href="${APP_URL}" style="background:#d4e57a;color:#1a1d21;padding:10px 22px;border-radius:10px;text-decoration:none;font-weight:900">לניהול המגרש</a></p>
    <p style="color:#999;font-size:11px;margin-top:16px">לא רוצה לקבל את הדוח? כתוב לנו ונפסיק לשלוח.</p>`);
  const subject = `דוח יומי · ${courtNames.join(", ")} · ${yesterday.key}: ${y.count} הזמנות, ₪${y.income}`;
  return {subject, html};
}

/** Reminder the evening before a game. */
function reminderEmail({name, booking, day, court}) {
  const address = court && court.address ? esc(court.address) : "";
  const maps = court && court.mapsLink ? `<a href="${esc(court.mapsLink)}" style="color:#1a73e8">ניווט למגרש</a>` : "";
  const html = shell(`
    <h2 style="margin:0 0 8px">${name ? `היי ${esc(name)}, ` : ""}מחר יש לך משחק ${sportEmoji(booking)}</h2>
    <table style="font-size:15px;border-spacing:0 6px">
      <tr><td style="color:#666;padding-left:12px">מתי</td><td><b>יום ${day.dayName} ${day.key} · ${ltr(booking.time)}</b></td></tr>
      <tr><td style="color:#666;padding-left:12px">איפה</td><td><b>${esc(booking.stadiumName)}</b>${address ? `<br>${address}` : ""}</td></tr>
      <tr><td style="color:#666;padding-left:12px">קוד הזמנה</td><td><b>#${esc(booking.bookingCode)}</b></td></tr>
      <tr><td style="color:#666;padding-left:12px">שחקנים</td><td>${(booking.players || []).length}</td></tr>
    </table>
    ${maps ? `<p>${maps}</p>` : ""}
    <p style="color:#666">לא מגיעים? בטלו או צאו מהמשחק באפליקציה, כדי שאחרים יוכלו לתפוס את השעה.</p>
    <p style="text-align:center;margin-top:18px"><a href="${APP_URL}" style="background:#d4e57a;color:#1a1d21;padding:10px 22px;border-radius:10px;text-decoration:none;font-weight:900">להזמנות שלי</a></p>`);
  return {subject: `תזכורת: מחר ${booking.time} · ${booking.stadiumName}`, html};
}

module.exports = {israelDay, bookingAmount, summary, reportWorkbook, reportEmail, reminderEmail, APP_URL};
