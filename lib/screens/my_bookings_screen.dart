import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../excel_report.dart';
import '../games/games_logic.dart';
import '../theme/colors.dart';
import '../models/tab_memory.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/app_bars.dart';
import '../widgets/booking_details_dialog.dart';
import '../widgets/booking_share_panel.dart';
import '../widgets/my_fixed_slots_card.dart';
import '../widgets/next_game_card.dart';
import '../games/game_page.dart';
import '../home/match_room.dart';
import '../home/price_split.dart';

// ==================== MY BOOKINGS ====================
class MyBookingsScreen extends StatefulWidget {
  const MyBookingsScreen({super.key});
  @override State<MyBookingsScreen> createState() => _MyBookingsScreenState();
}
class _MyBookingsScreenState extends State<MyBookingsScreen> with SingleTickerProviderStateMixin {
  static final _memory = TabMemory<List<QuerySnapshot>>();
  late TabController _tab;
  late Future<List<QuerySnapshot>> _future;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
    _refresh();
  }

  void _refresh() {
    final user = FirebaseAuth.instance.currentUser;
    final col = FirebaseFirestore.instance.collection('bookings');
    _future = Future.wait([
      col.where('userId', isEqualTo: user?.uid).get(),
      if (user != null) col.where('playerIds', arrayContains: user.uid).get(),
    ]).timeout(const Duration(seconds: 20));
  }

  Future<void> _cancelBooking(String docId) async {
    try {
      await FirebaseFirestore.instance.collection('bookings').doc(docId).delete();
      if (!mounted) return;
      setState(_refresh);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('ההזמנה בוטלה ✓', 'Booking cancelled ✓')),
        backgroundColor: accentGreen,
        duration: const Duration(seconds: 2),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה בביטול', 'Error cancelling')),
        backgroundColor: colorError,
      ));
    }
  }

  Future<void> _leaveGame(String docId, String myName) async {
    try {
      await FirebaseFirestore.instance.collection('bookings').doc(docId).update({
        'players': FieldValue.arrayRemove([myName]),
        'playerIds': FieldValue.arrayRemove([FirebaseAuth.instance.currentUser?.uid ?? '']),
        'roster.${FirebaseAuth.instance.currentUser?.uid ?? ''}': FieldValue.delete(),
        'attending.${FirebaseAuth.instance.currentUser?.uid ?? ''}': FieldValue.delete(),
      });
      if (!mounted) return;
      setState(_refresh);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('עזבת את המשחק ✓', 'Left the game ✓')),
        backgroundColor: colorWarning,
        duration: const Duration(seconds: 2),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה בעזיבה', 'Error leaving')),
        backgroundColor: colorError,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final myName = user?.displayName ?? user?.email ?? '';
    return Scaffold(backgroundColor: bgColor,
      appBar: PlayerAppBar(
        title: tr('ההזמנות שלי','MY BOOKINGS'),
        bottom: TabBar(
          controller: _tab,
          indicatorColor: accentGreen,
          labelColor: accentGreen,
          unselectedLabelColor: textSecondary,
          tabs: [Tab(text: tr('עתידיות','Upcoming')), Tab(text: tr('היסטוריה','History'))],
        ),
      ),
      body: RefreshIndicator(
        color: accentGreen,
        backgroundColor: cardColor,
        onRefresh: () async => setState(_refresh),
        child: FutureBuilder(
          future: _future,
          builder: (ctx, AsyncSnapshot<List<QuerySnapshot>> snap) {
          if (snap.hasData) _memory.save(snap.data!);
          final waiting = snap.connectionState == ConnectionState.waiting;
          final results = snap.hasData ? snap.data : (waiting ? _memory.value : null);
          if (waiting && results == null) return Center(child: CircularProgressIndicator(color: accentGreen));
          if (results == null) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.wifi_off_rounded, color: mutedIcon, size: 56),
            const SizedBox(height: 12),
            Text(tr('לא הצלחנו לטעון את ההזמנות', "Couldn't load your bookings"), style: TextStyle(color: textSecondary, fontSize: 15)),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: () => setState(_refresh),
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: onAccent, iconColor: onAccent),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(tr('נסה שוב', 'Try again')),
            ),
          ]));
          final Map<String, QueryDocumentSnapshot> map = {};
          for (final q in results) { for (final d in q.docs) map[d.id] = d; }
          final docs = map.values.toList();
          final now = DateTime.now();
          final upcoming = <QueryDocumentSnapshot>[];
          final past = <QueryDocumentSnapshot>[];
          for (final doc in docs) {
            final b = doc.data() as Map<String,dynamic>;
            try {
              final parts = (b['date'] as String).split('/');
              final h = int.parse((b['time'] as String).split(':')[0]);
              final bookingDate = DateTime(now.year, int.parse(parts[1]), int.parse(parts[0]), h);
              if (bookingDate.isAfter(now)) { upcoming.add(doc); } else { past.add(doc); }
            } catch(_) { upcoming.add(doc); }
          }
          return TabBarView(controller: _tab, children: [
            Column(children: [
              const MyFixedSlotsCard(),
              if (kPlayerGamesOn) const MyGamesSection(upcoming: true),
              Expanded(child: _buildList(context, upcoming, myName, user, tr('אין הזמנות עתידיות','No upcoming bookings'))),
            ]),
            Column(children: [
              if (kPlayerGamesOn) const MyGamesSection(upcoming: false),
              Expanded(child: _buildList(context, past, myName, user, tr('אין היסטוריה','No booking history'), isPast: true)),
            ]),
          ]);
        },
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context, List<QueryDocumentSnapshot> docs, String myName, User? user, String emptyMsg, {bool isPast = false}) {
    if (docs.isEmpty) return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(isPast ? Icons.history : Icons.calendar_today_outlined, color: mutedIcon, size: 64),
      const SizedBox(height: 16),
      Text(emptyMsg, style: TextStyle(color: textSecondary, fontSize: 16))]));

    return ListView.builder(padding: const EdgeInsets.all(16), itemCount: docs.length, addAutomaticKeepAlives: false, addRepaintBoundaries: true, itemBuilder: (ctx, i) {
      final doc = docs[i]; final b = doc.data() as Map<String,dynamic>;
      final players = (b['players'] as List?)??[]; final isOrg = b['userId']==user?.uid;
      bool canCancel = !isPast;
      if (!isPast) {
        try { final parts=(b['date'] as String).split('/'); final h=int.parse((b['time'] as String).split(':')[0]); final now=DateTime.now(); canCancel=DateTime(now.year,int.parse(parts[1]),int.parse(parts[0]),h).difference(now).inHours>=3; } catch(_) {}
      }
      return Container(margin: const EdgeInsets.only(bottom: 14), decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isPast ? borderColor : isOrg?accentGreen.withValues(alpha: 0.3):Colors.blue.withValues(alpha: 0.2))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(color: isPast ? bgMuted : isOrg?accentGreen.withValues(alpha: 0.08):Colors.blue.withValues(alpha: 0.06), borderRadius: const BorderRadius.vertical(top: Radius.circular(16))),
            child: Row(children: [
              Icon(isPast ? Icons.history : (isOrg?Icons.star_outline:Icons.sports_soccer), color: isPast ? textSecondary : (isOrg?accentAmber:Colors.blue), size: 14),
              const SizedBox(width: 6),
              Text(isPast ? tr('הסתיים','COMPLETED') : (isOrg?tr('מארגן','ORGANIZER'):tr('שחקן','PLAYER')),
                style: TextStyle(color: isPast ? textSecondary : (isOrg?accentAmber:Colors.blue), fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2)),
              const Spacer(),
              if (isOrg) Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6)), child: Text(b['bookingCode']??'', style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900, letterSpacing: 3, fontSize: 13))),
              if (isOrg && !isPast) ...[
                const SizedBox(width: 8),
                Semantics(
                  identifier: 'booking_share',
                  button: true,
                  container: true,
                  child: GestureDetector(
                    onTap: () => showDialog(context: context, builder: (dialogContext) => AlertDialog(
                      scrollable: true,
                      backgroundColor: cardColor,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      content: BookingSharePanel(bookingId: doc.id, code: (b['bookingCode'] ?? '').toString(), summary: '${b['stadiumName'] ?? ''} • ${b['day'] ?? ''} ${b['date'] ?? ''} • ${b['time'] ?? ''}'),
                      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('סגור', 'Close'), style: TextStyle(color: textSecondary)))],
                    )),
                    child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.share_outlined, color: accentGreen, size: 12), const SizedBox(width: 4), Text(tr('שתף','Share'), style: TextStyle(color: accentGreen, fontSize: 11, fontWeight: FontWeight.bold))])),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => showBookingDetails(context, b),
                child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: Colors.blue.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.blue.withValues(alpha: 0.3))),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.info_outline, color: Colors.blue, size: 12), const SizedBox(width: 4), Text(tr('פרטים','Details'), style: const TextStyle(color: Colors.blue, fontSize: 11, fontWeight: FontWeight.bold))])),
              ),
            ])),
          Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(b['stadiumName']??'', style: TextStyle(color: isPast ? textSecondary : textPrimary, fontWeight: FontWeight.w900, fontSize: 16)),
            const SizedBox(height: 6),
            Row(children: [Icon(Icons.calendar_today_outlined,color:textSecondary,size:13),const SizedBox(width:4),Text('${b['day']} ${b['date']}',style:TextStyle(color:textSecondary,fontSize:12)),const SizedBox(width:12),Icon(Icons.access_time_outlined,color:textSecondary,size:13),const SizedBox(width:4),Text(b['time']??'', textDirection: TextDirection.ltr,style:TextStyle(color:textSecondary,fontSize:12))]),
            const SizedBox(height: 4),
            // "₪200 · שעתיים" rather than the stored "₪200/2h".
            Text(b['durationMinutes'] is int
                    ? '₪${bookingAmount(b)} · ${slotLengthLabel(b['durationMinutes'] as int)}'
                    : (b['price'] ?? '').toString(),
              style: TextStyle(color: isPast ? textSecondary : accentGreen, fontSize: 13, fontWeight: FontWeight.bold)),
            if (!isPast && bookingStart(b) != null) ...[
              const SizedBox(height: 6),
              GameCountdown(start: bookingStart(b)!, durationMinutes: (b['durationMinutes'] as int?) ?? 60),
            ],
            if (players.isNotEmpty && !isPast) ...[const SizedBox(height: 10), playersFill(have: players.length, max: (b['maxPlayers'] as num?)?.toInt() ?? 15, amount: bookingAmount(b))],
            if (!isPast || mvpOpen(b, DateTime.now())) ...[
              const SizedBox(height: 10),
              Semantics(identifier: 'match_room_${doc.id}', button: true, container: true, child: SizedBox(
                width: double.infinity, height: 44,
                child: OutlinedButton.icon(
                  onPressed: () => navigateTo(context, MatchRoomScreen(bookingId: doc.id)),
                  icon: Icon(isPast ? Icons.emoji_events_outlined : Icons.groups_rounded, size: 18, color: accentGreen),
                  label: Text(isPast ? tr('הצבעה על MVP', 'Vote for the MVP') : tr('חדר המשחק · מי מגיע וקבוצות', 'Match room · who\u2019s coming, teams'),
                    style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                  style: OutlinedButton.styleFrom(side: BorderSide(color: accentGreen.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                ),
              )),
            ]
            else if (players.isNotEmpty) ...[const SizedBox(height:8),Text('${tr('שחקנים','Players')}: ${players.length}/${b['maxPlayers'] ?? 15}', style: TextStyle(color: textSecondary, fontSize: 12))],
            if (isOrg && b['payMethod'] != null) ...[
              const SizedBox(height: 8),
              if (bookingPaid(b))
                Text(tr('שולם ✓', 'Paid ✓'), style: TextStyle(color: accentGreen, fontSize: 13, fontWeight: FontWeight.w900))
              else ...[
                if (bookingPayState(b) == 'partial')
                  Text(tr('שילמת ₪${bookingPaidAmount(b)} · נשאר ₪${bookingMissingAmount(b)}',
                          'You paid ₪${bookingPaidAmount(b)} · ₪${bookingMissingAmount(b)} left'),
                    style: TextStyle(color: colorWarning, fontSize: 13, fontWeight: FontWeight.w900)),
                if (b['payMethod'] == 'paybox')
                  Padding(padding: const EdgeInsets.only(top: 4), child: Text(
                    tr('בהערה בתשלום כתוב: ${b['bookingCode'] ?? ''}', 'In the payment note write: ${b['bookingCode'] ?? ''}'),
                    style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700))),
              ],
              if (bookingPaid(b))
                const SizedBox.shrink()
              else if (b['payMethod'] == 'paybox' && !isPast)
                Semantics(identifier: 'my_booking_pay_${doc.id}', button: true, container: true, child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => openPaybox(context, stadiumById((b['stadiumId'] as String?) ?? '')),
                    icon: const Icon(Icons.phone_iphone, size: 18),
                    label: Text(bookingPayState(b) == 'partial'
                        ? tr('שלם את היתרה ₪${bookingMissingAmount(b)} ב-PayBox', 'Pay the ₪${bookingMissingAmount(b)} left with PayBox')
                        : tr('שלם ₪${bookingAmount(b)} ב-PayBox', 'Pay ₪${bookingAmount(b)} with PayBox'),
                      style: const TextStyle(fontWeight: FontWeight.w900)),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00A3E0), foregroundColor: Colors.white, iconColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                  ),
                ))
              else if (bookingPayState(b) != 'partial')
                Text(tr('לתשלום ₪${bookingAmount(b)} · ${payMethodLabel(b['payMethod'] as String?)}',
                        'To pay ₪${bookingAmount(b)} · ${payMethodLabel(b['payMethod'] as String?)}'),
                  style: TextStyle(color: colorWarning, fontSize: 12, fontWeight: FontWeight.w800)),
            ],
            if (!isPast) ...[
              const SizedBox(height: 12),
              if (isOrg) SizedBox(width: double.infinity, child: TextButton(onPressed: canCancel?() async {
                final ok=await showDialog<bool>(context:context,builder:(_)=>AlertDialog(backgroundColor:cardColor,
                  title:Text(tr('ביטול הזמנה?','Cancel Booking?'),style:TextStyle(color:textPrimary,fontWeight:FontWeight.bold)),
                  content:Text(tr('זה יבטל את ההזמנה לכל השחקנים.','This cancels for all players.'),style:TextStyle(color:textSecondary)),
                  actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:Text(tr('השאר','KEEP'),style:TextStyle(color:textSecondary))),TextButton(onPressed:()=>Navigator.pop(context,true),child:Text(tr('בטל','CANCEL'),style:const TextStyle(color:Colors.red,fontWeight:FontWeight.bold)))]));
                if (ok==true) await _cancelBooking(doc.id);
              }:null,
                style:TextButton.styleFrom(backgroundColor:canCancel?Colors.red.withValues(alpha:0.08):bgMuted,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(8),side:BorderSide(color:canCancel?Colors.red.withValues(alpha:0.3):borderColor))),
                child:Text(canCancel?tr('בטל הזמנה','CANCEL BOOKING'):tr('לא ניתן לבטל (פחות מ-3 שעות)','CANNOT CANCEL (< 3 HRS)'),style:TextStyle(color:canCancel?Colors.red:const Color(0xFF444444),fontSize:12,fontWeight:FontWeight.w900))))
              else SizedBox(width:double.infinity,child:TextButton(onPressed:canCancel?()async{await _leaveGame(doc.id, myName);}:null,
                style:TextButton.styleFrom(backgroundColor:canCancel?colorWarning.withValues(alpha:0.08):bgMuted,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(8),side:BorderSide(color:canCancel?colorWarning.withValues(alpha:0.3):borderColor))),
                child:Text(canCancel?tr('עזוב משחק','LEAVE GAME'):tr('לא ניתן לעזוב (פחות מ-3 שעות)','CANNOT LEAVE (< 3 HRS)'),style:TextStyle(color:canCancel?colorWarning:const Color(0xFF444444),fontSize:12,fontWeight:FontWeight.w900)))),
            ],
          ])),
        ]));
    });
  }
}

Widget _bookCard(Map<String,dynamic> b, {BuildContext? context}) {
  final players=(b['players'] as List?)??[];
  return GestureDetector(
    onTap: context != null ? () => showBookingDetails(context, b) : null,
    child: Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(b['stadiumName']??'', style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900, fontSize: 14), maxLines: 1, overflow: TextOverflow.ellipsis)),
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: accentAmber.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6), border: Border.all(color: accentAmber.withValues(alpha: 0.3))), child: Text(b['bookingCode']??'', style: TextStyle(color: accentAmber, fontWeight: FontWeight.w900, letterSpacing: 2, fontSize: 12))),
          if (context != null) ...[const SizedBox(width: 8), const Icon(Icons.info_outline, color: Colors.blue, size: 16)],
        ]),
        const SizedBox(height: 6),
        Text('${b['userName']??''} • ${b['day']} ${b['date']} • ${b['time']}', style: TextStyle(color: textSecondary, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 4),
        Text('${players.length}/${b['maxPlayers'] ?? 15} ${tr('שחקנים','players')}${players.isNotEmpty?': ${players.join(', ')}':''}', style: TextStyle(color: textSecondary, fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
      ])),
  );
}
