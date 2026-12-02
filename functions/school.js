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

module.exports = {groupTitle, groupWhen, holds, regChange, parentMessage, staffPush, messageEmail};
