// Kids school: what to tell whom when a sign-up changes, and the emails.
// Pure functions (no Firebase) so they can be checked with plain node.
const {APP_URL, shell, esc, ltr} = require("./mail");

const DAY = {1: "ב׳", 2: "ג׳", 3: "ד׳", 4: "ה׳", 5: "ו׳", 6: "ש׳", 7: "א׳"};
const WEEK = [7, 1, 2, 3, 4, 5, 6];

function groupTitle(g) {
  if (!g) return "הקבוצה";
  const name = String(g.name || "").trim();
  if (name) return name;
  const a = g.birthYearFrom, b = g.birthYearTo;
  if (!a && !b) return "קבוצה";
  return `שנתון ${a && b && a !== b ? `${Math.min(a, b)}–${Math.max(a, b)}` : (a || b)}`;
}

function groupWhen(g) {
  if (!g) return "";
  const days = WEEK.filter((d) => (g.days || []).includes(d)).map((d) => DAY[d]).join(", ");
  const time = g.startTime && g.endTime ? `${g.startTime}–${g.endTime}` : "";
  return [days, time].filter(Boolean).join(" · ");
}

const holds = (s) => s === "pending" || s === "approved";

/**
 * What happened between two versions of a registration:
 *   approved | promoted (from the waitlist) | rejected | removed (by the school)
 *   | cancelled (by the parent) | moved | null.
 * And whether a seat in the old group opened up.
 */
function regChange(before, after) {
  const moved = before.groupId !== after.groupId;
  // Parents can't touch decidedAt (rules), so a new one means the school did it.
  const byStaff = !!after.decidedAt && !sameTime(after.decidedAt, before.decidedAt);
  let kind = null;
  if (moved) kind = "moved";
  else if (before.status !== after.status) {
    if (after.status === "approved") kind = before.status === "waitlisted" ? "promoted" : "approved";
    else if (after.status === "rejected") kind = "rejected";
    else if (after.status === "cancelled") kind = byStaff ? "removed" : "cancelled";
  }
  const seatFreed = before.holdsSeat === true && (after.holdsSeat !== true || moved);
  return {kind, seatFreed};
}

function sameTime(a, b) {
  if (a === b) return true;
  if (!a || !b) return false;
  const ms = (t) => (typeof t.toMillis === "function" ? t.toMillis() : String(t));
  return ms(a) === ms(b);
}

const row = (label, value) => value
  ? `<tr><td style="color:#666;padding-left:12px;vertical-align:top">${label}</td><td>${value}</td></tr>` : "";

function button(label) {
  return `<p style="text-align:center;margin-top:18px"><a href="${APP_URL}" style="background:#d4e57a;color:#1a1d21;padding:10px 22px;border-radius:10px;text-decoration:none;font-weight:900">${label}</a></p>`;
}

/** Email + push text for the parent. [kind]: created-pending, created-waitlisted, or a regChange kind. */
function parentMessage(kind, {name, reg, group, venueName, courtName, coachName}) {
  const child = esc(reg.childName || "");
  const title = groupTitle(group);
  const details = `<table style="font-size:15px;border-spacing:0 6px">
      ${row("קבוצה", `<b>${esc(title)}</b>`)}
      ${row("מתי", esc(groupWhen(group)))}
      ${row("איפה", esc([venueName, courtName].filter(Boolean).join(" · ")))}
      ${row("מאמן", esc(coachName || ""))}
      ${row("מנוי", reg.planName ? `${esc(reg.planName)} · ${ltr("₪" + (reg.price || 0))}` : "")}
    </table>`;
  const hi = name ? `${esc(name)}, ` : "";
  const t = {
    "created-pending": {
      subject: `קיבלנו את ההרשמה של ${reg.childName} · ${title}`,
      head: `${hi}קיבלנו את ההרשמה של ${child} 📝`,
      text: "המקום שמור. בית הספר יאשר את ההרשמה בקרוב ויעדכן איך משלמים.",
      push: ["📝 ההרשמה התקבלה", `${reg.childName} · ${title}. המקום שמור, נעדכן כשיאושר.`],
    },
    "created-waitlisted": {
      subject: `${reg.childName} ברשימת ההמתנה · ${title}`,
      head: `${hi}${child} ברשימת ההמתנה ⏳`,
      text: "הקבוצה מלאה כרגע. כשיתפנה מקום נודיע לך.",
      push: ["⏳ ברשימת ההמתנה", `${reg.childName} · ${title}. נודיע כשיתפנה מקום.`],
    },
    "approved": {
      subject: `ההרשמה של ${reg.childName} אושרה ✅ · ${title}`,
      head: `${hi}ההרשמה של ${child} אושרה ✅`,
      text: "נתראה באימון! פרטי התשלום יגיעו מבית הספר.",
      push: ["✅ ההרשמה אושרה", `${reg.childName} · ${title}. נתראה באימון!`],
    },
    "promoted": {
      subject: `התפנה מקום! ${reg.childName} בקבוצה · ${title}`,
      head: `${hi}התפנה מקום, ו${child} בפנים 🎉`,
      text: "עברתם מרשימת ההמתנה לקבוצה. פרטי התשלום יגיעו מבית הספר.",
      push: ["🎉 התפנה מקום!", `${reg.childName} נכנס/ה ל${title}.`],
    },
    "rejected": {
      subject: `ההרשמה של ${reg.childName} לא אושרה · ${title}`,
      head: `${hi}ההרשמה של ${child} לא אושרה`,
      text: "לשאלות אפשר לפנות לבית הספר. אפשר גם לבחור קבוצה אחרת באפליקציה.",
      push: ["ההרשמה לא אושרה", `${reg.childName} · ${title}`],
    },
    "removed": {
      subject: `${reg.childName} הוצא/ה מהקבוצה · ${title}`,
      head: `${hi}${child} כבר לא רשום/ה לקבוצה`,
      text: "בית הספר הוציא את ההרשמה. לשאלות אפשר לפנות לבית הספר.",
      push: ["ההרשמה בוטלה", `${reg.childName} · ${title}`],
    },
    "moved": {
      subject: `${reg.childName} עבר/ה קבוצה · ${title}`,
      head: `${hi}${child} עבר/ה ל${esc(title)}`,
      text: reg.status === "waitlisted" ? "הקבוצה החדשה מלאה, אז אתם ברשימת ההמתנה שלה. נודיע כשיתפנה מקום."
        : `בית הספר העביר את ${child} לקבוצה הזו. הפרטים למטה.`,
      push: ["🔁 עברתם קבוצה", `${reg.childName} → ${title}`],
    },
  }[kind];
  if (!t) return null;
  const html = shell(`
    <h2 style="margin:0 0 8px">${t.head}</h2>
    <p>${t.text}</p>
    ${details}
    ${button("לרישומים שלי")}`);
  return {subject: t.subject, html, push: {title: t.push[0], body: t.push[1]}};
}

/** Push text for the venue admins and the group's coach. */
function staffPush(kind, {reg, group, waiting = 0}) {
  const title = groupTitle(group);
  const who = reg.childName || "";
  const parent = [reg.parentName, reg.parentPhone].filter(Boolean).join(" · ");
  switch (kind) {
    case "created-pending": return {title: `📝 הרשמה חדשה: ${who}`, body: `${title} · ממתין לאישור${parent ? " · " + parent : ""}`};
    case "created-waitlisted": return {title: `⏳ לרשימת ההמתנה: ${who}`, body: `${title}${parent ? " · " + parent : ""}`};
    case "cancelled": return {title: `↩️ ${who} ביטל/ה הרשמה`, body: title};
    case "seat-freed": return {title: `🔔 התפנה מקום ב${title}`, body: `${waiting} ממתינים ברשימה. אשרו את הראשון בתור.`};
    default: return null;
  }
}

/** An update from the school to a group's parents. */
function messageEmail({name, msg, groupTitle: title, venueName}) {
  const text = esc(String(msg.text || "")).split(String.fromCharCode(10)).join("<br>");
  const from = [msg.authorName, venueName].filter(Boolean).map(esc).join(" · ");
  const html = shell(`
    <h2 style="margin:0 0 8px">${name ? `${esc(name)}, ` : ""}עדכון מ${esc(title)} 📣</h2>
    <div style="font-size:16px;line-height:1.6;background:#f4f5f7;border-radius:10px;padding:12px 14px">${text}</div>
    ${from ? `<p style="color:#666;font-size:13px">${from}</p>` : ""}
    ${button("לאפליקציה")}`);
  return {subject: `עדכון: ${title}${venueName ? " · " + venueName : ""}`, html};
}

// ---------------- summaries (daily report section, weekly email) ----------------

const ymd = (d) => d.toISOString().slice(0, 10);
const monthKey = (d) => d.toISOString().slice(0, 7);
/** JS day (0 = Sunday) to the app's weekday (1 = Monday ... 7 = Sunday). */
const appWeekday = (d) => (d.getUTCDay() === 0 ? 7 : d.getUTCDay());
const ms = (t) => (t && typeof t.toMillis === "function" ? t.toMillis() : (t instanceof Date ? t.getTime() : 0));

/** Same as paymentState() in the app: monthly plans owe per month. */
function paymentState(reg, day) {
  const price = Number(reg.price || 0);
  const paid = reg.planType === "monthly"
    ? Number((reg.paidMonths || {})[monthKey(day)] || 0)
    : Number(reg.amountPaid || 0);
  const status = paid <= 0 ? (price <= 0 ? "paid" : "unpaid") : paid >= price ? "paid" : "partial";
  return {status, paid, due: Math.max(price - paid, 0)};
}

const owesMoney = (reg, day) => holds(reg.status) && paymentState(reg, day).status !== "paid";

/**
 * One venue's school now: counts, who owes, today's sessions, and what
 * happened since [sinceMs] (new sign-ups, cancellations).
 * [day] is israelDay(0).date (UTC noon of today in Israel).
 */
function schoolStats({regs, groups, coaches, day, sinceMs}) {
  const groupById = Object.fromEntries(groups.map((g) => [g.id, g]));
  const coachName = Object.fromEntries(coaches.map((c) => [c.id, c.name || ""]));
  const live = regs.filter((r) => groupById[r.groupId]);
  const unpaid = live.filter((r) => owesMoney(r, day));
  const wd = appWeekday(day);
  const today = groups
    .filter((g) => g.active !== false && (g.days || []).includes(wd))
    .sort((a, b) => String(a.startTime || "").localeCompare(String(b.startTime || "")))
    .map((g) => ({
      title: groupTitle(g), time: `${g.startTime || ""}–${g.endTime || ""}`,
      kids: live.filter((r) => r.groupId === g.id && holds(r.status)).length,
      coach: coachName[g.coachId] || "",
    }));
  return {
    signedUp: live.filter((r) => r.status === "approved").length,
    pending: live.filter((r) => r.status === "pending").length,
    waiting: live.filter((r) => r.status === "waitlisted").length,
    unpaidCount: unpaid.length,
    unpaidAmount: unpaid.reduce((s, r) => s + paymentState(r, day).due, 0),
    unpaidNames: unpaid.map((r) => `${r.childName || ""} (₪${paymentState(r, day).due})`),
    newSince: live.filter((r) => ms(r.createdAt) >= sinceMs).map((r) => ({
      child: r.childName || "", group: groupTitle(groupById[r.groupId]), status: r.status,
    })),
    cancelledSince: live.filter((r) => r.status === "cancelled" && ms(r.cancelledAt) >= sinceMs).length,
    today,
    groups: groups.filter((g) => g.active !== false).map((g) => ({
      title: groupTitle(g),
      kids: live.filter((r) => r.groupId === g.id && holds(r.status)).length,
      capacity: Number(g.capacity || 0),
      waiting: live.filter((r) => r.groupId === g.id && r.status === "waitlisted").length,
    })),
  };
}

/** Whether a venue's school has anything worth an email section. */
const schoolHasNews = (s) => s.pending || s.newSince.length || s.today.length || s.unpaidCount || s.cancelledSince;

const statCell = (label, value) =>
  `<td style="padding:10px;background:#f4f5f7;border-radius:8px;text-align:center"><div style="font-size:20px;font-weight:900">${value}</div><div style="color:#666;font-size:12px">${label}</div></td>`;

/** The school part of the 07:00 report. */
function schoolDailyHtml(venueName, s) {
  const todayRows = s.today.map((t) => `<tr>
      <td style="padding:6px 8px;border-bottom:1px solid #eee;white-space:nowrap"><b>${ltr(t.time)}</b></td>
      <td style="padding:6px 8px;border-bottom:1px solid #eee">${esc(t.title)}<br><span style="color:#888;font-size:12px">${t.kids} ילדים${t.coach ? " · " + esc(t.coach) : ""}</span></td>
    </tr>`).join("");
  const news = s.newSince.map((n) => `<li>${esc(n.child)} · ${esc(n.group)}${n.status === "waitlisted" ? " (רשימת המתנה)" : ""}</li>`).join("");
  return `
    <h3 style="margin:24px 0 8px">⚽ בית הספר${venueName ? " · " + esc(venueName) : ""}</h3>
    <table style="width:100%;border-spacing:6px"><tr>
      ${statCell("ממתינים לאישור", s.pending)}${statCell("רשימת המתנה", s.waiting)}${statCell("לא שילמו", s.unpaidCount ? `${s.unpaidCount} · ₪${s.unpaidAmount}` : 0)}
    </tr></table>
    ${news ? `<p style="margin:10px 0 4px"><b>הרשמות חדשות מאתמול:</b></p><ul style="margin:0;padding-right:18px">${news}</ul>` : ""}
    ${s.cancelledSince ? `<p style="margin:8px 0">ביטולים מאתמול: <b>${s.cancelledSince}</b></p>` : ""}
    ${todayRows ? `<p style="margin:10px 0 4px"><b>אימונים היום:</b></p><table style="width:100%;border-collapse:collapse;font-size:14px">${todayRows}</table>` : ""}`;
}

/** Sunday's weekly school email for a venue admin. */
function schoolWeeklyEmail({venueName, s, week}) {
  const groupRows = s.groups.map((g) => `<tr>
      <td style="padding:6px 8px;border-bottom:1px solid #eee">${esc(g.title)}</td>
      <td style="padding:6px 8px;border-bottom:1px solid #eee;text-align:center">${g.kids}/${g.capacity}</td>
      <td style="padding:6px 8px;border-bottom:1px solid #eee;text-align:center">${g.waiting || ""}</td>
    </tr>`).join("");
  const unpaid = s.unpaidNames.slice(0, 30).map((n) => `<li>${esc(n)}</li>`).join("");
  const html = shell(`
    <h2 style="margin:0 0 4px">הסיכום השבועי של בית הספר</h2>
    <p style="margin:0 0 16px;color:#666">${esc(venueName)}</p>
    <table style="width:100%;border-spacing:6px"><tr>
      ${statCell("רשומים", s.signedUp)}${statCell("ממתינים לאישור", s.pending)}${statCell("רשימת המתנה", s.waiting)}
    </tr><tr>
      ${statCell("נרשמו השבוע", s.newSince.length)}${statCell("ביטלו השבוע", s.cancelledSince)}${statCell("נגבה השבוע", "₪" + Math.round(week.collected))}
    </tr></table>
    ${week.sessions ? `<p>השבוע סומנה נוכחות ב-${week.sessions} אימונים, בממוצע ${week.avgPresent} ילדים באימון.</p>` : ""}
    ${groupRows ? `<h3 style="margin:20px 0 8px">הקבוצות</h3>
      <table style="width:100%;border-collapse:collapse;font-size:14px">
        <tr style="color:#666"><td style="padding:6px 8px">קבוצה</td><td style="padding:6px 8px;text-align:center">ילדים</td><td style="padding:6px 8px;text-align:center">ממתינים</td></tr>
        ${groupRows}</table>` : ""}
    ${unpaid ? `<h3 style="margin:20px 0 8px">לא שילמו (₪${s.unpaidAmount})</h3><ul style="margin:0;padding-right:18px">${unpaid}</ul>` : ""}
    ${button("לבית הספר באפליקציה")}`);
  return {subject: `סיכום שבועי · בית הספר ${venueName}: ${s.signedUp} רשומים, ${s.newSince.length} חדשים`, html};
}

module.exports = {
  groupTitle, groupWhen, holds, regChange, parentMessage, staffPush, messageEmail,
  paymentState, owesMoney, schoolStats, schoolHasNews, schoolDailyHtml, schoolWeeklyEmail, appWeekday, ymd,
};
