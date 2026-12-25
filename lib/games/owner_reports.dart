import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../home/match_open.dart' show confirmAction;
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/server_calls.dart' as server;
import '../widgets/adaptive_grid.dart';
import '../widgets/design/design.dart';
import 'safety.dart' show reportReasonLabel;

// ==================== REPORTS (the app's owner) ====================
// The owner's "דיווחים" tab: what players reported (from the player sheet or
// a request card), open ones first. "טופל" closes one; "השעה ממשחקים
// פתוחים ל-30 יום" also stops the player asking to join open games for 30
// days and cancels their waiting requests (the server, handleReport).

class PlayerReport {
  final String id, reporterId, reporterName, targetUid, targetName, reason, text, where, bookingId, status, action;
  final DateTime? createdAt, handledAt, suspendedUntil;
  const PlayerReport({required this.id, this.reporterId = '', this.reporterName = '', required this.targetUid,
    this.targetName = '', this.reason = 'other', this.text = '', this.where = '', this.bookingId = '', this.status = 'open',
    this.action = '', this.createdAt, this.handledAt, this.suspendedUntil});

  static DateTime? _time(dynamic v) => v is Timestamp ? v.toDate() : v is DateTime ? v : v is String ? DateTime.tryParse(v) : null;

  factory PlayerReport.fromMap(String id, Map<String, dynamic> d) => PlayerReport(
    id: id, reporterId: '${d['reporterId'] ?? ''}', reporterName: '${d['reporterName'] ?? ''}',
    targetUid: '${d['targetUid'] ?? ''}', targetName: '${d['targetName'] ?? ''}', reason: '${d['reason'] ?? 'other'}',
    text: '${d['text'] ?? ''}', where: '${d['where'] ?? ''}', bookingId: '${d['bookingId'] ?? ''}',
    status: '${d['status'] ?? 'open'}', action: '${d['action'] ?? ''}',
    createdAt: _time(d['createdAt']), handledAt: _time(d['handledAt']), suspendedUntil: _time(d['suspendedUntil']),
  );

  bool get open => status != 'handled';
  bool get suspended => action == 'suspend';
}

/// Open first, then the newest.
List<PlayerReport> reportsShown(Iterable<PlayerReport> all) => all.toList()
  ..sort((a, b) {
    if (a.open != b.open) return a.open ? -1 : 1;
    final at = a.createdAt, bt = b.createdAt;
    if (at == null || bt == null) return at == null ? (bt == null ? 0 : 1) : -1;
    return bt.compareTo(at);
  });

/// How many reports each player has (to see a pattern).
Map<String, int> reportsPerPlayer(Iterable<PlayerReport> all) {
  final out = <String, int>{};
  for (final r in all) {
    out[r.targetUid] = (out[r.targetUid] ?? 0) + 1;
  }
  return out;
}

String _day(DateTime d) => '${d.day}.${d.month}.${d.year}';

/// Firestore and the server; the design preview and the tests replace it.
class ReportsBackend {
  const ReportsBackend();
  Stream<List<PlayerReport>> reports() => FirebaseFirestore.instance.collection('reports')
      .orderBy('createdAt', descending: true).limit(300).snapshots()
      .map((s) => [for (final d in s.docs) PlayerReport.fromMap(d.id, d.data())]);
  Future<void> handle(String reportId, {required bool suspend}) => server.handleReport(reportId, suspend: suspend);
}

class OwnerReportsView extends StatefulWidget {
  final ReportsBackend? backend;
  const OwnerReportsView({super.key, this.backend});

  @override
  State<OwnerReportsView> createState() => _OwnerReportsViewState();
}

class _OwnerReportsViewState extends State<OwnerReportsView> {
  ReportsBackend get _api => widget.backend ?? const ReportsBackend();
  late final _reports = _api.reports();
  /// The report being handled.
  String? _busy;

  Future<void> _handle(PlayerReport r, {required bool suspend}) async {
    final name = r.targetName.isEmpty ? tr('השחקן', 'the player') : r.targetName;
    if (suspend) {
      final ok = await confirmAction(context, semanticsId: 'report_suspend_confirm',
        title: tr('להשעות את $name ממשחקים פתוחים?', 'Suspend $name from open games?'),
        text: tr('ל-30 יום הוא לא יוכל לבקש להצטרף למשחקים פתוחים, והבקשות שמחכות לתשובה יבוטלו. הוא יקבל על כך הודעה. המשחקים שהוא כבר בהם נשארים.',
            "For 30 days they can't ask to join open games, and their waiting requests are cancelled. They'll be told. Games they're already in stay."),
        yes: tr('השעה ל-30 יום', 'Suspend for 30 days'));
      if (!ok || !mounted) return;
    }
    setState(() => _busy = r.id);
    try {
      await _api.handle(r.id, suspend: suspend);
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<PlayerReport>>(
    stream: _reports,
    builder: (context, snap) {
      if (snap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
      if (!snap.hasData) return const SkeletonList();
      final all = reportsShown(snap.data!);
      if (all.isEmpty) {
        return EmptyState(icon: Icons.flag_outlined, semanticsId: 'reports_empty', title: tr('אין דיווחים', 'No reports'),
          subtitle: tr('כששחקן ידווח על שחקן אחר, הדיווח יופיע כאן', 'When a player reports another, it shows up here'));
      }
      final perPlayer = reportsPerPlayer(all);
      final open = all.where((r) => r.open).toList();
      final done = all.where((r) => !r.open).toList();
      return PageList(maxWidth: AppSize.wide, top: AppSpace.s12, children: [
        SectionHeader(title: open.isEmpty ? tr('אין דיווחים פתוחים', 'No open reports') : tr('פתוחים (${open.length})', 'Open (${open.length})'),
          semanticsId: 'reports_open'),
        if (open.isNotEmpty) ...[
          const SizedBox(height: AppSpace.item),
          AdaptiveGrid(maxColumns: 2, children: [for (final r in open) _card(r, perPlayer[r.targetUid] ?? 1)]),
        ],
        if (done.isNotEmpty) ...[
          const SizedBox(height: AppSpace.section),
          SectionHeader(title: tr('טופלו', 'Handled'), semanticsId: 'reports_done'),
          const SizedBox(height: AppSpace.item),
          AdaptiveGrid(maxColumns: 2, children: [for (final r in done) _card(r, perPlayer[r.targetUid] ?? 1)]),
        ],
      ]);
    },
  );

  Widget _card(PlayerReport r, int aboutThem) {
    final c = context.colors;
    final t = context.text;
    final name = r.targetName.isEmpty ? tr('שחקן', 'Player') : r.targetName;
    final busy = _busy == r.id;
    final badge = r.open
        ? StatusBadge(label: tr('פתוח', 'Open'), tone: StatusTone.warning)
        : r.suspended
            ? StatusBadge(label: r.suspendedUntil == null ? tr('הושעה', 'Suspended')
                : tr('הושעה עד ${_day(r.suspendedUntil!)}', 'Suspended until ${_day(r.suspendedUntil!)}'), tone: StatusTone.danger)
            : StatusBadge(label: tr('טופל', 'Handled'), tone: StatusTone.neutral);
    final line = [
      reportReasonLabel(r.reason),
      r.where == 'request' ? tr('מבקשה להצטרף', 'From a request to join') : tr('מחדר המשחק', 'From the match room'),
      if (r.createdAt != null) _day(r.createdAt!),
    ].join(' · ');
    return StadiumCard(
      semanticsId: 'report_${r.id}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          AppAvatar(name: name),
          const SizedBox(width: AppSpace.s12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: t.h2, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(line, style: t.label, maxLines: 2, overflow: TextOverflow.ellipsis),
          ])),
          const SizedBox(width: AppSpace.s8),
          badge,
        ]),
        if (r.text.trim().isNotEmpty) ...[
          const SizedBox(height: AppSpace.s12),
          Text(savedText(r.text), style: t.body.copyWith(color: c.textPrimary)),
        ],
        const SizedBox(height: AppSpace.s12),
        Text([
          tr('דיווח: ${r.reporterName.isEmpty ? 'שחקן' : r.reporterName}', 'Reported by ${r.reporterName.isEmpty ? 'a player' : r.reporterName}'),
          if (aboutThem > 1) tr('$aboutThem דיווחים על השחקן הזה', '$aboutThem reports about this player'),
        ].join(' · '), style: t.caption.copyWith(color: aboutThem > 1 ? c.warning : null)),
        if (r.open) ...[
          const SizedBox(height: AppSpace.s16),
          Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
            CompactButton(label: tr('טופל', 'Handled'), icon: Icons.check_rounded, semanticsId: 'report_done',
              leading: busy ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: c.textDisabled)) : null,
              onPressed: busy ? null : () => _handle(r, suspend: false)),
            CompactButton(label: tr('השעה ממשחקים פתוחים ל-30 יום', 'Suspend from open games for 30 days'), icon: Icons.timer_off_outlined,
              danger: true, semanticsId: 'report_suspend', onPressed: busy ? null : () => _handle(r, suspend: true)),
          ]),
        ],
      ]),
    );
  }
}
