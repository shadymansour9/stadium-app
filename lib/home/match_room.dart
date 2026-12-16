import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../games/games_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../theme/text_styles.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/app_bars.dart';
import '../widgets/booking_share_panel.dart';
import '../widgets/court_info.dart';
import '../widgets/design_widgets.dart';
import '../widgets/next_game_card.dart';
import 'home_hero.dart';
import 'price_split.dart';

// ==================== MATCH ROOM ====================
// Everything a group needs around one booking: who's coming, the teams
// (the booker splits them) and, after the game, the MVP vote. Lives on the
// booking doc (roster, attending, teams) and bookings/{id}/votes.

/// uid -> name of a booking's players: the roster, else names by position
/// (bookings from before the roster).
Map<String, String> bookingRoster(Map<String, dynamic> b) {
  final ids = ((b['playerIds'] as List?) ?? const []).map((e) => '$e').where((s) => s.isNotEmpty).toList();
  final names = ((b['players'] as List?) ?? const []).map((e) => '$e').toList();
  final roster = ((b['roster'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));
  return {
    for (var i = 0; i < ids.length; i++)
      ids[i]: roster[ids[i]] ?? (i < names.length ? names[i] : tr('שחקן', 'Player')),
  };
}

/// The game is over (and for 3 days after: MVP time).
bool bookingOver(Map<String, dynamic> b, DateTime now) {
  final start = bookingStart(b);
  if (start == null) return false;
  return now.isAfter(start.add(Duration(minutes: (b['durationMinutes'] as int?) ?? 120)));
}

bool mvpOpen(Map<String, dynamic> b, DateTime now) {
  final start = bookingStart(b);
  if (start == null || !bookingOver(b, now)) return false;
  return now.isBefore(start.add(const Duration(days: 3)));
}

class MatchRoomScreen extends StatelessWidget {
  final String bookingId;
  const MatchRoomScreen({super.key, required this.bookingId});

  @override
  Widget build(BuildContext context) {
    final ref = FirebaseFirestore.instance.collection('bookings').doc(bookingId);
    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('חדר המשחק', 'Match room')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: ref.snapshots(),
        builder: (ctx, snap) {
          if (snap.hasError) {
            return appEmptyState(icon: Icons.lock_outline_rounded,
              title: tr('אין גישה למשחק הזה', "You can't open this game"),
              subtitle: tr('רק מי שבמשחק רואה אותו', 'Only the players see it'));
          }
          if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
          final b = snap.data!.data();
          if (b == null) {
            return appEmptyState(icon: Icons.event_busy_rounded, title: tr('המשחק בוטל', 'This game was cancelled'), subtitle: '');
          }
          final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
          // Votes are read only when the MVP vote is open (and you're in).
          if (!(bookingRoster(b).containsKey(uid) && mvpOpen(b, DateTime.now()))) {
            return MatchRoomView(bookingId: bookingId, b: b, uid: uid, votes: const {});
          }
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: ref.collection('votes').snapshots(),
            builder: (ctx, vs) => MatchRoomView(bookingId: bookingId, b: b, uid: uid, votes: {
              for (final d in vs.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]) d.id: '${d.data()['for']}',
            }),
          );
        },
      ),
    );
  }
}

/// The room itself, from the booking and the MVP votes (voter -> player).
class MatchRoomView extends StatefulWidget {
  final String bookingId;
  final Map<String, dynamic> b;
  final String uid;
  final Map<String, String> votes;
  const MatchRoomView({super.key, required this.bookingId, required this.b, required this.uid, required this.votes});
  @override
  State<MatchRoomView> createState() => _MatchRoomViewState();
}

class _MatchRoomViewState extends State<MatchRoomView> {
  DocumentReference<Map<String, dynamic>> get _ref => FirebaseFirestore.instance.collection('bookings').doc(widget.bookingId);
  String get _uid => widget.uid;

  static const _letters = ['A', 'B', 'C'];
  String _teamName(String t) => switch (t) {
    'A' => tr("קבוצה א'", 'Team A'),
    'B' => tr("קבוצה ב'", 'Team B'),
    _ => tr("קבוצה ג'", 'Team C'),
  };
  // Bibs: lime, white, sky.
  Color _teamColor(String t) => switch (t) {
    'A' => accentGreen,
    'B' => isLightMode ? const Color(0xFF5B6470) : const Color(0xFFE8ECE6),
    _ => const Color(0xFF4FB3FF),
  };

  Future<void> _write(Map<String, Object?> data) async {
    try {
      await _ref.update(data);
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  Future<void> _split(List<String> ids, int n) {
    final out = splitTeams(ids, teams: n);
    return _write({'teams': {for (var t = 0; t < out.length; t++) for (final id in out[t]) id: _letters[t]}});
  }

  Future<void> _move(String id, String name, String? current, int teams) async {
    final to = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: cardColor,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text(tr('להעביר את $name ל...', 'Move $name to...'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900))),
        for (final t in _letters.take(teams))
          if (t != current)
            ListTile(
              leading: Container(width: 14, height: 14, decoration: BoxDecoration(color: _teamColor(t), shape: BoxShape.circle)),
              title: Text(_teamName(t), style: TextStyle(color: textPrimary)),
              onTap: () => Navigator.pop(ctx, t)),
        const SizedBox(height: spaceSm),
      ])),
    );
    if (to != null) await _write({'teams.$id': to});
  }

  Future<void> _vote(String forUid) async {
    try {
      await _ref.collection('votes').doc(_uid).set({'for': forUid, 'at': DateTime.now().toIso8601String()});
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
  }

  // ---------- pieces ----------

  Widget _section(String title, Widget child, {Widget? trailing}) => Container(
    margin: const EdgeInsets.only(top: spaceSm),
    padding: const EdgeInsets.all(spaceMd),
    decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(title, style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900))),
        if (trailing != null) trailing,
      ]),
      const SizedBox(height: spaceSm),
      child,
    ]),
  );

  Widget _header(Map<String, dynamic> b) {
    final court = stadiumById((b['stadiumId'] as String?) ?? '');
    final start = bookingStart(b);
    return Container(
      padding: const EdgeInsets.all(spaceMd),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radiusLg),
        gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [Color(0xFF15301C), Color(0xFF0C1A10)]),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('המשחק', 'THE GAME'), style: TextStyle(color: kBrandLime, fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2)),
        const SizedBox(height: 4),
        Text((b['stadiumName'] as String?) ?? '', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
        const SizedBox(height: 2),
        // The time range stays left-to-right inside the Hebrew line.
        Text('${b['day'] ?? ''} ${b['date'] ?? ''} · \u2066${b['time'] ?? ''}\u2069',
          style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 14, fontWeight: FontWeight.w600)),
        if (start != null && !bookingOver(b, DateTime.now())) ...[
          const SizedBox(height: spaceXs),
          GameCountdown(start: start, durationMinutes: (b['durationMinutes'] as int?) ?? 120),
        ],
        if (court != null && courtHasLocation(court)) ...[
          const SizedBox(height: spaceSm),
          navigateButtons(context, court),
        ],
      ]),
    );
  }

  /// WhatsApp the group "who's coming?" with the link; the booker can open
  /// the full invite (code, QR, link) too.
  Widget _invite(Map<String, dynamic> b, bool isOrganizer) {
    final summary = '${b['stadiumName'] ?? ''} • ${b['day'] ?? ''} ${b['date'] ?? ''} • \u2066${b['time'] ?? ''}\u2069';
    final link = bookingJoinLink(widget.bookingId);
    return Padding(
      padding: const EdgeInsets.only(top: spaceSm),
      child: Row(children: [
        Expanded(child: Semantics(identifier: 'room_whatsapp', button: true, container: true, child: SizedBox(height: 48, child: ElevatedButton.icon(
          onPressed: () => sendWhatsApp(context, tr('מי מגיע? $summary\nאשרו כאן: $link', "Who's coming? $summary\nAnswer here: $link")),
          icon: const Icon(Icons.chat_rounded, size: 20),
          label: Text(tr('שאל בוואטסאפ מי מגיע', "Ask on WhatsApp who's coming"), style: const TextStyle(fontWeight: FontWeight.w900)),
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF25D366), foregroundColor: Colors.white, iconColor: Colors.white,
            elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
        )))),
        if (isOrganizer) ...[
          const SizedBox(width: spaceXs),
          Semantics(identifier: 'room_invite_more', button: true, container: true, child: SizedBox(height: 48, child: OutlinedButton(
            onPressed: () => showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
              scrollable: true,
              backgroundColor: cardColor,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              content: BookingSharePanel(bookingId: widget.bookingId, code: (b['bookingCode'] as String?) ?? '', summary: summary),
              actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('סגור', 'Close'), style: TextStyle(color: textSecondary)))],
            )),
            style: OutlinedButton.styleFrom(side: BorderSide(color: accentGreen.withValues(alpha: 0.5)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            child: Text(tr('קוד וקישור', 'Code & link'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
          ))),
        ],
      ]),
    );
  }

  Widget _attendance(Map<String, dynamic> b, Map<String, String> roster, bool amIn, bool over) {
    final att = ((b['attending'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));
    final yes = roster.keys.where((id) => att[id] == 'yes').length;
    final no = roster.keys.where((id) => att[id] == 'no').length;
    final open = roster.length - yes - no;
    final mine = att[_uid];
    final organizer = (b['userId'] as String?) ?? '';
    Widget choice(String id, String value, IconData icon, String label, Color color) {
      final on = mine == value;
      return Expanded(child: Semantics(identifier: id, button: true, container: true, child: SizedBox(height: 52, child: OutlinedButton.icon(
        onPressed: () => _write({'attending.$_uid': value}),
        icon: Icon(icon, size: 20, color: on ? onAccent : color),
        label: Text(label, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: on ? onAccent : color)),
        style: OutlinedButton.styleFrom(
          backgroundColor: on ? color : Colors.transparent,
          side: BorderSide(color: color, width: 1.4),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ))));
    }
    Widget stat(int n, String label, Color color) => Expanded(child: Column(children: [
      Text('$n', style: TextStyle(color: color, fontSize: 26, fontWeight: FontWeight.w700,
        fontFamily: kNumberFont, fontFamilyFallback: kNumberFontFallback, fontVariations: kNumberWeight)),
      Text(label, style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
    ]));
    return _section(tr('מי מגיע?', "Who's coming?"), Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (amIn && !over) ...[
        Row(children: [
          choice('room_coming', 'yes', Icons.check_rounded, tr('אני מגיע', "I'm in"), accentGreen),
          const SizedBox(width: spaceXs),
          choice('room_not_coming', 'no', Icons.close_rounded, tr('לא מגיע', "Can't make it"), colorError),
        ]),
        const SizedBox(height: spaceSm),
      ],
      Row(children: [
        stat(yes, tr('מגיעים', 'Coming'), accentGreen),
        stat(no, tr('לא מגיעים', 'Not coming'), colorError),
        stat(open, tr('עוד לא ענו', 'No answer'), textSecondary),
      ]),
      const SizedBox(height: spaceSm),
      playersFill(have: yes, max: (b['maxPlayers'] as num?)?.toInt() ?? 15, amount: bookingAmount(b)),
      const SizedBox(height: spaceSm),
      for (final e in roster.entries)
        Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [
          Icon(switch (att[e.key]) { 'yes' => Icons.check_circle_rounded, 'no' => Icons.cancel_rounded, _ => Icons.schedule_rounded },
            size: 20, color: switch (att[e.key]) { 'yes' => accentGreen, 'no' => colorError, _ => textTertiary }),
          const SizedBox(width: 10),
          Expanded(child: Text('${e.value}${e.key == _uid ? tr(' (אתה)', ' (you)') : ''}',
            style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w600))),
          if (e.key == organizer)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
              child: Text(tr('הזמין', 'Booked it'), style: TextStyle(color: accentGreen, fontSize: 11, fontWeight: FontWeight.w800))),
        ])),
    ]));
  }

  Widget _teamsBox(Map<String, dynamic> b, Map<String, String> roster, bool isOrganizer) {
    final teams = ((b['teams'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));
    final att = ((b['attending'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));
    final used = <String>{for (final id in roster.keys) if (teams[id] != null && _letters.contains(teams[id])) teams[id]!};
    final letters = _letters.where(used.contains).toList();
    final noTeam = [for (final id in roster.keys) if (!letters.contains(teams[id]) && att[id] != 'no') id];
    // Split who said they're coming; if nobody answered yet, everyone in.
    final coming = [for (final id in roster.keys) if (att[id] == 'yes') id];
    final pool = coming.isNotEmpty ? coming : [for (final id in roster.keys) if (att[id] != 'no') id];

    Widget person(String id, String? team) {
      final label = Text('${roster[id]}${id == _uid ? tr(' (אתה)', ' (you)') : ''}',
        style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w600));
      if (!isOrganizer || letters.isEmpty) return Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: label);
      return InkWell(
        onTap: () => _move(id, roster[id] ?? '', team, math.max(2, letters.length)),
        borderRadius: BorderRadius.circular(6),
        child: Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
          Expanded(child: label),
          Icon(Icons.swap_horiz_rounded, size: 16, color: textSecondary),
        ])),
      );
    }
    Widget box(String title, Color color, List<String> ids, String? team) => Container(
      padding: const EdgeInsets.all(spaceSm),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(radiusMd),
        border: Border(top: BorderSide(color: color, width: 3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('$title · ${ids.length}', style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        for (final id in ids) person(id, team),
      ]),
    );

    return _section(tr('קבוצות', 'Teams'), Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (letters.isEmpty)
        Text(isOrganizer
            ? tr('ההגרלה כוללת את מי שאישר שהוא מגיע.', 'The draw uses who said they are coming.')
            : tr('מי שהזמין עוד לא חילק לקבוצות.', "Teams haven't been made yet."),
          style: TextStyle(color: textSecondary, fontSize: 13))
      else ...[
        if (isOrganizer)
          Padding(padding: const EdgeInsets.only(bottom: spaceXs), child: Text(
            tr('לחץ על שחקן כדי להעביר אותו לקבוצה אחרת.', 'Tap a player to move them.'),
            style: TextStyle(color: textSecondary, fontSize: 12))),
        AdaptiveGrid(minItemWidth: 150, children: [
          for (final t in letters) box(_teamName(t), _teamColor(t), [for (final id in roster.keys) if (teams[id] == t) id], t),
          if (noTeam.isNotEmpty) box(tr('בלי קבוצה', 'No team yet'), accentAmber, noTeam, null),
        ]),
      ],
      if (isOrganizer && pool.length >= 2) ...[
        const SizedBox(height: spaceSm),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final n in [2, 3])
            Semantics(identifier: 'room_teams_$n', button: true, container: true, child: OutlinedButton.icon(
              onPressed: () => _split(pool, n),
              icon: Icon(Icons.shuffle_rounded, size: 18, color: accentGreen),
              label: Text(letters.isEmpty ? tr('הגרל $n קבוצות', 'Draw $n teams') : tr('הגרלה מחדש ($n)', 'Re-draw ($n)'),
                style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
            )),
          if (letters.isNotEmpty)
            TextButton(onPressed: () => _write({'teams': FieldValue.delete()}),
              child: Text(tr('בטל חלוקה', 'Clear teams'), style: TextStyle(color: textSecondary))),
        ]),
      ],
    ]));
  }

  Widget _mvpBox(Map<String, String> roster) {
    return Builder(
      builder: (ctx) {
        final votes = widget.votes;
        final voted = votes.containsKey(_uid);
        if (!voted) {
          return _section(tr('מי ה-MVP של המשחק?', 'Who was the MVP?'), Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in roster.entries)
              if (e.key != _uid)
                ActionChip(
                  label: Text(e.value, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700)),
                  avatar: Icon(Icons.star_outline_rounded, size: 18, color: accentAmber),
                  backgroundColor: bgColor,
                  side: BorderSide(color: borderColor),
                  onPressed: () => _vote(e.key),
                ),
          ]));
        }
        final tally = mvpTally(votes);
        return _section(tr('MVP של המשחק', 'MVP of the game'), Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (tally.winners.isNotEmpty)
            Row(children: [
              Icon(Icons.emoji_events_rounded, color: accentAmber, size: 28),
              const SizedBox(width: 8),
              Expanded(child: Text(tally.winners.map((w) => roster[w] ?? '').join(' · '),
                style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900))),
            ]),
          const SizedBox(height: spaceXs),
          for (final c in tally.counts)
            Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [
              Expanded(child: Text(roster[c.key] ?? '', style: TextStyle(color: textSecondary, fontSize: 13))),
              Text(tr('${c.value} קולות', '${c.value} votes'), style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w700)),
            ])),
          Text(tr('${votes.length} מתוך ${roster.length} הצביעו', '${votes.length} of ${roster.length} voted'),
            style: TextStyle(color: textTertiary, fontSize: 12)),
        ]));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.b;
    final roster = bookingRoster(b);
    final isOrganizer = b['userId'] == _uid;
    final amIn = roster.containsKey(_uid);
    final now = DateTime.now();
    final over = bookingOver(b, now);
    return Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
        _header(b),
        if (amIn && !over) _invite(b, isOrganizer),
        _attendance(b, roster, amIn, over),
        _teamsBox(b, roster, isOrganizer),
        if (amIn && mvpOpen(b, now) && roster.length >= 2) _mvpBox(roster),
        const SizedBox(height: spaceLg),
      ]),
    ));
  }
}
