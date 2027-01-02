#!/usr/bin/env node
/**
 * Fills the LOCAL Firebase emulators with made-up people, courts, bookings,
 * a kids school and a store, to look at every screen as a player, a court
 * admin, a coach and the owner. It can't reach the live project: the hosts
 * are fixed to this computer and the project id starts with "demo-".
 *
 *   firebase emulators:start --only auth,firestore --project demo-stadium --config firebase.emulators.json
 *   node scripts/seed_emulator.js
 *   flutter run -d web-server --web-port 8085 --dart-define=EMU=true
 *   http://localhost:8085/?as=player#/design-preview/app/profile
 *
 * Only "Arena North" is connected (takes bookings). SEED_CONNECTED=none seeds
 * it as the live app starts: no venue is connected.
 *
 * Accounts (password "demo1234"): player / admin / coach / new @demo.test
 * and the owner's address, all of them only in the emulator.
 */
process.env.FIRESTORE_EMULATOR_HOST = '127.0.0.1:8080';
process.env.FIREBASE_AUTH_EMULATOR_HOST = '127.0.0.1:9199';
const fs = require('fs');
const path = require('path');
const admin = require('firebase-admin');
const {buildCustomers} = require('../functions/crm.js');

const PROJECT = 'demo-stadium';
admin.initializeApp({projectId: PROJECT});
const db = admin.firestore();
const auth = admin.auth();
const TS = (d) => admin.firestore.Timestamp.fromDate(d);

const roles = fs.readFileSync(path.join(__dirname, '../lib/services/roles.dart'), 'utf8');
const OWNER = roles.match(/kOwnerEmail = '([^']+)'/)[1];

const now = new Date();
const day = (n) => new Date(now.getFullYear(), now.getMonth(), now.getDate() + n, 12);
const dm = (d) => `${d.getDate()}/${d.getMonth() + 1}`;
const ymd = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const HE = ["א'", "ב'", "ג'", "ד'", "ה'", "ו'", "ש'"];
const add = (t, m) => {
  const [h, mm] = t.split(':').map(Number); const x = (h * 60 + mm + m) % 1440;
  return `${String(Math.floor(x / 60)).padStart(2, '0')}:${String(x % 60).padStart(2, '0')}`;
};

const NAMES = ['יוסי כהן', 'מוחמד עלי', 'דניאל לוי', 'רמי חדד', 'עומר נסר', 'איתי בר', 'אלון גל', 'תומר שמש', 'כרים סעיד',
  'ליאור דהן', 'סאמר ח׳ורי', 'נועם פז', 'גיא רון', 'רועי אדר', 'באסל עיסא', 'עידו מור', 'טל שגב'];
const uid = (i) => i === 0 ? 'player' : `friend${i}`;

async function main() {
  // Start clean.
  await Promise.all([
    fetch(`http://127.0.0.1:8080/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, {method: 'DELETE'}),
    fetch(`http://127.0.0.1:9199/emulator/v1/projects/${PROJECT}/accounts`, {method: 'DELETE', headers: {Authorization: 'Bearer owner'}}),
  ]);
  const w = db.bulkWriter();
  const set = (p, d) => w.set(db.doc(p), d);

  for (const [id, email, name, verified] of [
    ['player', 'player@demo.test', NAMES[0], true], ['admin', 'admin@demo.test', 'סיגל אבן', true],
    ['coach', 'coach@demo.test', 'אמיר זועבי', true], ['owner', OWNER, 'Owner Demo', true],
    ['newbie', 'new@demo.test', 'חן אביב', false],
  ]) {
    await auth.createUser({uid: id, email, password: 'demo1234', displayName: name, emailVerified: verified});
    set(`users/${id}`, {name, email, phone: '0500000000', city: 'חיפה', emailVerified: verified, createdAt: TS(day(-120)),
      ...(id === 'player' ? {dob: '1994-05-12', gender: 'male', noShows: 1} : {})});
  }

  // ---------- venues and courts ----------
  const on = process.env.SEED_CONNECTED !== 'none';
  const live = {modules: {crm: true, store: true, kids_school: true}, status: 'active', trialEnds: null};
  set('venues/arena', {name: 'ארנה צפון', nameEn: 'Arena North', region: 'חיפה', regionEn: 'Haifa', description: 'מועדון כדורגל בחיפה',
    descriptionEn: 'Football club in Haifa', color: 'green', emoji: '', hasTraining: true, active: true, connected: on, license: live, crmBuiltAt: TS(now)});
  set('venues/carmel', {name: 'פאדל הכרמל', nameEn: 'Carmel Padel', region: 'טירת כרמל', regionEn: 'Tirat Carmel', description: 'מועדון פאדל בטירת כרמל',
    descriptionEn: 'Padel club in Tirat Carmel', color: 'green', emoji: '', hasTraining: false, active: true, crmBuiltAt: TS(now),
    license: {modules: {store: true}, status: 'trial', trialEnds: TS(day(5))}});
  set('venues/galil', {name: 'ספורטק הגליל', nameEn: 'Galil Sports Park', region: 'נצרת', regionEn: 'Nazareth', description: 'מועדון כדורגל בנצרת',
    descriptionEn: 'Football club in Nazareth', color: 'green', emoji: '', hasTraining: false, active: true, crmBuiltAt: TS(now),
    license: {modules: {store: true}, status: 'suspended', trialEnds: null}});
  // The public court, the same data as live.
  const pub = require('./public_court.js');
  set('venues/public', {...pub.venue, crmBuiltAt: TS(now)});
  set('stadiums/public_1', {...pub.court, venueId: 'public'});
  set('venue_licenses/arena', {plan: 'Pro', monthlyPrice: 149, notes: '', updatedAt: TS(now)});
  set('venue_licenses/carmel', {plan: 'Trial', monthlyPrice: 99, notes: 'לחזור אחרי הניסיון', updatedAt: TS(now)});
  const court = {active: true, location: 'חיפה', openTime: '09:00', closeTime: '00:00', createdAt: day(-200).toISOString()};
  set('stadiums/arena_1', {...court, name: 'מגרש מרכזי', venueId: 'arena', type: 'Football', pricePerHour: 230, price: 345, slotMinutes: 90, maxPlayers: 15,
    address: 'דרך הים 10, חיפה', amenities: ['parking', 'lights', 'turf', 'showers'], payCash: true, payPaybox: true, payboxLink: 'https://payboxapp.page.link/demo'});
  set('stadiums/arena_2', {...court, name: 'מגרש 2', venueId: 'arena', type: 'Football', pricePerHour: 200, price: 300, slotMinutes: 90, maxPlayers: 21, openBooking: true});
  set('stadiums/carmel_1', {...court, name: 'פאדל 1', venueId: 'carmel', type: 'Padel', pricePerHour: 120, price: 180, slotMinutes: 90, maxPlayers: 4, location: 'טירת כרמל', address: 'האלון 4, טירת כרמל'});
  set('stadiums/galil_1', {...court, name: 'מגרש הגליל', venueId: 'galil', type: 'Football', slotMinutes: 120, location: 'נצרת'}); // no price yet
  set('stadiums/galil_old', {...court, name: 'מגרש ישן', venueId: 'galil', type: 'Football', active: false, location: 'נצרת'});
  set('court_admins/admin@demo.test', {stadiumIds: ['arena_1', 'arena_2']});
  set('court_admins/dana@demo.test', {stadiumIds: ['carmel_1', 'galil_1']});
  set('app_config/contact', {name: 'STADIUM', phone: '0500000000', whatsapp: '0500000000', email: 'hello@demo.test'});

  // ---------- bookings ----------
  const all = [];
  const book = (id, court, n, start, who, extra = {}, answers = {}) => {
    const d = day(n);
    const mins = extra.durationMinutes || 90;
    const price = Math.round({arena_1: 230, arena_2: 200, carmel_1: 120}[court] * mins / 60);
    const names = {arena_1: 'מגרש מרכזי', arena_2: 'מגרש 2', carmel_1: 'פאדל 1'};
    const b = {
      userId: uid(who[0]), userName: NAMES[who[0]], phone: `05${String(20000000 + who[0] * 111)}`,
      stadiumId: court, stadiumName: names[court], day: HE[d.getDay()], date: dm(d), time: `${start} - ${add(start, mins)}`,
      price: `₪${price}`, priceAmount: price, durationMinutes: mins, bookingCode: String(4821 + all.length * 37),
      payMethod: 'cash', paymentStatus: 'unpaid', maxPlayers: court === 'carmel_1' ? 4 : court === 'arena_1' ? 15 : 21,
      players: who.map((i) => NAMES[i]), playerIds: who.map(uid), roster: Object.fromEntries(who.map((i) => [uid(i), NAMES[i]])),
      attending: Object.fromEntries(who.map((i) => [uid(i), answers[i] || 'yes']).filter((e) => e[1] !== '-')),
      createdAt: new Date(d.getTime() - 4 * 864e5).toISOString(),
      ...(court === 'carmel_1' ? {sport: 'Padel'} : {}), ...extra,
    };
    all.push([id, b]);
    set(`bookings/${id}`, b);
    const first = (s) => String(s || '').split(' ')[0];
    set(`booking_slots/${id}`, {stadiumId: b.stadiumId, stadiumName: b.stadiumName, day: b.day, date: b.date, time: b.time, bookingCode: b.bookingCode,
      players: b.players.map(first), playerIds: b.playerIds, userId: b.userId, userName: first(b.userName), sport: b.sport || '', format: '', isDemo: false,
      bookingType: '', bookingTypeEn: '', bookingTypeIcon: '', bookingTypeColor: '', maxPlayers: b.maxPlayers});
  };
  const r = (a, b) => Array.from({length: b - a}, (_, i) => a + i);
  const manual = (name, phone) => ({userId: 'manual', userName: name, phone, players: [name], playerIds: [], roster: {}, attending: {}, isManual: true});
  // The player's games: two ahead, then a history for the player card.
  book('next', 'arena_1', 2, '20:00', r(0, 14), {paymentStatus: 'unpaid'}, {0: '-', 12: 'maybe', 13: 'no'});
  book('later', 'carmel_1', 6, '19:30', [2, 0, 5, 8], {}, {8: '-'});
  book('later2', 'arena_2', 9, '21:30', [0, 1, 4], {paymentStatus: 'paid', paidAmount: 300, payMethod: 'paybox'});
  const past = [[-1, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11], 'friend1'], [-8, [0, 1, 2, 3, 5, 6, 7, 8, 9, 10], 'player'], [-15, [1, 0, 2, 4, 6, 7, 8, 9, 11, 12], 'friend1'],
    [-22, [0, 1, 2, 3, 4, 5, 6, 7], 'player'], [-29, [3, 0, 1, 2, 8, 9, 10, 11], 'friend2'], [-43, [0, 1, 4, 5, 6, 12, 13, 14], 'friend4']];
  past.forEach(([n, who, mvp], k) => {
    const id = `past${k}`;
    book(id, k === 4 ? 'arena_2' : 'arena_1', n, '20:00', who,
      {paymentStatus: k === 1 ? 'partial' : 'paid', paidAmount: k === 1 ? 200 : 345, payMethod: k % 2 ? 'paybox' : 'cash', ...(k === 5 ? {noShow: true, paymentStatus: 'unpaid', paidAmount: 0} : {})},
      k === 3 ? {5: 'no', 6: 'maybe'} : {});
    who.slice(1, 6).forEach((i) => { if (uid(i) !== mvp) set(`bookings/${id}/votes/${uid(i)}`, {for: mvp, at: day(n + 1).toISOString()}); });
  });
  // The player's own games, at a court that isn't connected.
  for (const [id, n, who] of [['own1', 3, [0, 2, 5, 6]], ['own0', -2, [0, 1, 2, 3, 4, 5]]]) {
    const d = day(n);
    set(`bookings/${id}`, {ownGame: true, placeId: 'galil_1', stadiumId: '', stadiumName: 'מגרש הגליל', userId: 'player', userName: NAMES[0],
      day: HE[d.getDay()], date: dm(d), time: '20:00 - 21:30', durationMinutes: 90, bookingCode: String(7100 + n), joinToken: `seedtoken${id}seedtoken12`, maxPlayers: 14,
      players: who.map((i) => NAMES[i]), playerIds: who.map(uid), roster: Object.fromEntries(who.map((i) => [uid(i), NAMES[i]])),
      attending: Object.fromEntries(who.map((i) => [uid(i), 'yes'])), createdAt: new Date(d.getTime() - 4 * 864e5).toISOString()});
  }
  // The admin's day.
  book('today1', 'arena_1', 0, '16:30', [1, 3, 5, 6, 7], {paymentStatus: 'paid', paidAmount: 345, payMethod: 'paybox'});
  book('today2', 'arena_1', 0, '18:00', [4, 2, 9, 10], {paymentStatus: 'partial', paidAmount: 150});
  book('today3', 'arena_1', 0, '21:00', [8], manual('אבי לוין', '0521112222'));
  book('today4', 'arena_2', 0, '19:30', [11, 12, 13], {paymentStatus: 'unpaid'});
  book('tom1', 'arena_1', 1, '19:30', [6, 7, 8, 9]);
  book('tom2', 'arena_1', 1, '22:30', [10], manual('קבוצת ההייטק', '0523334444'));
  book('w1', 'arena_1', 3, '18:00', [14, 15]);
  book('w2', 'arena_1', 4, '21:00', [16, 3, 2]);

  set('recurring_blocks/fix1', {stadiumId: 'arena_1', stadiumName: 'מגרש מרכזי', kind: 'group', reason: 'הקבוצה של אבי', days: [2], dayOfWeek: 2, dayName: "ג'",
    startTime: '21:00', endTime: '22:30', time: '21:00 - 22:30', skipDates: [], createdAt: day(-60).toISOString(), active: true});
  set('recurring_blocks/fix2', {stadiumId: 'arena_1', stadiumName: 'מגרש מרכזי', kind: 'school', reason: 'בית ספר לכדורגל', days: [0, 3], dayOfWeek: 0, dayName: "א'",
    startTime: '16:30', endTime: '18:00', time: '16:30 - 18:00', until: ymd(day(120)), skipDates: [], createdAt: day(-60).toISOString(), active: true});
  set('recurring_blocks/fix3', {stadiumId: 'arena_1', stadiumName: 'מגרש מרכזי', kind: 'group', reason: NAMES[0], dayOfWeek: 4, dayName: "ה'", time: '19:30 - 21:00',
    weeks: -1, createdAt: day(-20).toISOString(), active: true, userId: 'player', phone: '0500000000'});
  set('admin_schedule/arena_1_' + dm(day(0)).replace('/', '-'), {blocked: ['22:30 - 00:00']});
  set('fixed_requests/req1', {stadiumId: 'arena_1', stadiumName: 'מגרש מרכזי', venueId: 'arena', dayOfWeek: 1, time: '19:30 - 21:00', note: 'אנחנו קבוצה של 14, משחקים כל שבוע',
    userId: 'friend3', userName: NAMES[3], phone: '0520000333', status: 'pending', createdAt: day(-1).toISOString()});
  set('fixed_requests/req2', {stadiumId: 'arena_2', stadiumName: 'מגרש 2', venueId: 'arena', dayOfWeek: 5, time: '10:30 - 12:00', note: '',
    userId: 'friend9', userName: NAMES[9], phone: '0520000999', status: 'pending', createdAt: day(-2).toISOString()});
  [['הזמנה אושרה', `ההזמנה שלך ב-מגרש מרכזי ב-${dm(day(2))} • 20:00 - 21:30`, false, 0], ['שחקן הצטרף', 'מוחמד עלי הצטרף למשחק שלך', false, 0],
    ['השעה הקבועה שלך אושרה', "מגרש מרכזי · כל יום ה' · 19:30 - 21:00", true, -4], ['התפנתה שעה', 'התפנה מגרש 2 ביום ראשון ב-20:00', true, -9]]
    .forEach(([title, body, read, n], i) => set(`notifications/n${i}`, {userId: 'player', title, body, read, createdAt: new Date(day(n).getTime() - i * 36e5).toISOString()}));

  // ---------- customers (the same code the server runs) ----------
  const cards = buildCustomers({venueId: 'arena', courtIds: ['arena_1', 'arena_2'], today: ymd(now),
    bookings: all.map(([, b]) => ({...b}))});
  for (const [k, c] of Object.entries(cards)) {
    set(`venue_customers/arena__${k}`, {...c, cancellations: k === 'friend4' ? 2 : 0, storeSpent: k === 'player' ? 120 : 0, storeOrders: k === 'player' ? 1 : 0,
      notes: k === 'player' ? 'מעדיף ערב, תמיד מגיע עם הקבוצה' : '', tags: k === 'player' ? ['קבוע'] : k === 'friend4' ? ['מבטל ברגע האחרון'] : []});
  }

  // ---------- kids school ----------
  set('school_coaches/c1', {venueId: 'arena', name: 'אמיר זועבי', phone: '0500000001', email: 'coach@demo.test', bio: 'מאמן ילדים כבר 8 שנים', photoUrl: '', active: true});
  set('school_coaches/c2', {venueId: 'arena', name: 'שירה טל', phone: '0500000002', email: 'shira@demo.test', bio: '', photoUrl: '', active: true});
  set('school_plans/p1', {venueId: 'arena', type: 'monthly', name: '', price: 220, sessions: 0, active: true});
  set('school_plans/p2', {venueId: 'arena', type: 'punch', name: 'כרטיסייה', price: 400, sessions: 10, active: true});
  const wd = now.getDay() === 0 ? 7 : now.getDay();
  const y = now.getFullYear();
  set('school_groups/g1', {venueId: 'arena', name: 'כיתות א-ב', birthYearFrom: y - 8, birthYearTo: y - 7, coachId: 'c1', days: [wd, wd % 7 + 1], startTime: '16:30', endTime: '17:30',
    stadiumId: 'arena_1', capacity: 5, seatCount: 5, seasonStart: ymd(day(-90)), seasonEnd: ymd(day(180)), active: true});
  set('school_groups/g2', {venueId: 'arena', name: 'כיתות ג-ד', birthYearFrom: y - 10, birthYearTo: y - 9, coachId: 'c2', days: [2, 4], startTime: '17:30', endTime: '18:30',
    stadiumId: 'arena_2', capacity: 14, seatCount: 3, seasonStart: ymd(day(-90)), seasonEnd: ymd(day(180)), active: true});
  set('children/k0', {parentUserId: 'player', name: 'נועה כהן', birthDate: `${y - 8}-03-14`, medicalNotes: 'אלרגיה לבוטנים'});
  const reg = (id, group, child, parent, year, extra) => set(`school_registrations/${id}`, {venueId: 'arena', groupId: group, childId: parent === 'player' ? 'k0' : id, childName: child,
    childBirthDate: `${year}-06-02`, parentUserId: parent, parentName: parent === 'player' ? NAMES[0] : 'הורה של ' + child.split(' ')[0], parentPhone: '0500000010', parentEmail: '',
    planId: 'p1', planType: 'monthly', planName: '', price: 220, sessionsLeft: 0, sessionsUsed: 0, paymentStatus: 'unpaid', amountPaid: 0, status: 'approved', holdsSeat: true,
    createdAt: TS(day(-30)), ...extra});
  reg('r0', 'g1', 'נועה כהן', 'player', y - 8, {paymentStatus: 'partial', amountPaid: 100});
  reg('r1', 'g1', 'אדם חדד', 'friend3', y - 7, {paymentStatus: 'paid', amountPaid: 220});
  reg('r2', 'g1', 'ליה בר', 'friend5', y - 8, {planId: 'p2', planType: 'punch', planName: 'כרטיסייה', price: 400, sessionsLeft: 2, sessionsUsed: 8, paymentStatus: 'paid', amountPaid: 400});
  reg('r3', 'g1', 'מאיה גל', 'friend6', y - 7, {status: 'pending', createdAt: TS(day(-1))});
  reg('r4', 'g1', 'יואב שמש', 'friend7', y - 8, {status: 'waitlisted', holdsSeat: false, createdAt: TS(day(0))});
  reg('r5', 'g2', 'סמי סעיד', 'friend8', y - 9, {});
  reg('r6', 'g1', 'רון דהן', 'friend9', y - 8, {});
  set('school_registrations/r0/private/medical', {notes: 'אלרגיה לבוטנים'});
  set('school_registrations/r0/payments/pay1', {amount: 100, method: 'cash', provider: 'manual', month: ymd(now).slice(0, 7), note: '', recordedBy: 'admin', at: TS(day(-3))});
  for (const n of [-7, -14, -21]) {
    set(`school_sessions/g1_${ymd(day(n))}`, {venueId: 'arena', groupId: 'g1', date: ymd(day(n)), attendance: {r0: true, r1: n !== -14, r2: true, r6: n === -7}, charged: {r2: true}, markedBy: 'coach', updatedAt: TS(day(n))});
  }
  set('school_messages/m1', {venueId: 'arena', groupId: 'g1', authorUid: 'coach', authorName: 'אמיר זועבי', text: 'מחר מתחילים ב-16:45, להביא מים', createdAt: TS(day(-2))});

  // ---------- store ----------
  const product = (id, d) => set(`store_products/${id}`, {venueId: 'arena', description: '', sizes: [], trackStock: true, photoUrl: '', active: true, createdAt: TS(day(-20)), ...d});
  product('s1', {name: 'חולצת משחק', price: 89, category: 'apparel', sizes: ['S', 'M', 'L'], stock: {S: 4, M: 0, L: 7}, description: 'בד מנדף זיעה'});
  product('s2', {name: 'כדור 5', price: 120, category: 'equipment', stock: {_: 3}});
  product('s3', {name: 'מים 0.5', price: 6, category: 'drinks', trackStock: false, stock: {_: 0}});
  product('s4', {name: 'גרביים', price: 25, category: 'apparel', stock: {_: 0}, active: false});
  const order = (id, user, status, n, lines, pay) => {
    const total = lines.reduce((s, l) => s + l.price * l.qty, 0);
    set(`store_orders/${id}`, {venueId: 'arena', userId: uid(user), userName: NAMES[user], phone: '0500000010', note: user === 0 ? 'אאסוף לפני המשחק' : '', status, items: lines, total, price: total,
      paymentStatus: pay ? 'paid' : 'unpaid', amountPaid: pay ? total : 0, createdAt: TS(day(n)), placedAt: TS(day(n))});
  };
  order('o1', 0, 'new', 0, [{productId: 's1', name: 'חולצת משחק', size: 'L', qty: 1, price: 89}, {productId: 's3', name: 'מים 0.5', size: '', qty: 2, price: 6}], false);
  order('o2', 4, 'ready', -1, [{productId: 's2', name: 'כדור 5', size: '', qty: 1, price: 120}], true);
  order('o3', 0, 'picked_up', -12, [{productId: 's2', name: 'כדור 5', size: '', qty: 1, price: 120}], true);
  await w.close();
  console.log(`Seeded ${all.length} bookings and ${Object.keys(cards).length} customers into ${PROJECT} (emulator).`);
}
main().then(() => process.exit(0), (e) => { console.error(e); process.exit(1); });
