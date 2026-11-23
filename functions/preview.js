// Renders the report and reminder emails from sample data, without Firebase
// or sending anything:  node preview.js <out-dir>
const fs = require("fs");
const path = require("path");
const {israelDay, reportWorkbook, reportEmail, reminderEmail} = require("./mail");

(async () => {
  const out = process.argv[2] || ".";
  const yesterday = israelDay(-1);
  const today = israelDay(0);
  const b = (time, name, price, pay, extra = {}) => ({
    time, userName: name, phone: "0500000000", stadiumName: "מגרש לדוגמה",
    bookingCode: String(1000 + Math.floor(Math.random() * 9000)), price: `₪${price}/2hr`,
    players: ["a", "b", "c"], paymentStatus: pay, ...extra,
  });
  const yList = [b("20:00 - 22:00", "דני", 400, "paid"), b("18:00 - 20:00", "יוסי", 400, "unpaid")];
  const tList = [b("16:00 - 18:00", "רון", 400, "unpaid")];

  const r = reportEmail({courtNames: ["מגרש לדוגמה"], yesterday, today, yList, tList});
  fs.writeFileSync(path.join(out, "report.html"), r.html);
  fs.writeFileSync(path.join(out, "report.xlsx"), await reportWorkbook([
    {title: `אתמול ${yesterday.key}`, list: yList}, {title: `היום ${today.key}`, list: tList},
  ]));
  const m = reminderEmail({name: "דני", booking: tList[0], day: israelDay(1),
    court: {address: "פאולוס השישי 12, נצרת", mapsLink: "https://maps.google.com"}});
  fs.writeFileSync(path.join(out, "reminder.html"), m.html);
  console.log("subjects:\n ", r.subject, "\n ", m.subject, "\n days:", yesterday, today);
})();
