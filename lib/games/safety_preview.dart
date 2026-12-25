import 'dart:async';
import 'package:flutter/material.dart';
import '../services/lang.dart';
import '../widgets/design/design.dart';
import 'owner_reports.dart';
import 'safety.dart';

// ==================== REPORT / BLOCK PREVIEW (debug builds only) ====================
//   #/design-preview/reports   the owner's "דיווחים": two open (one player twice), one suspended, one handled
//   #/design-preview/blocked   Profile → players you blocked
// The match room previews report and block in memory too. Nothing here
// reads or writes Firestore.

/// Report and block in memory.
class MemorySafety extends SafetyBackend {
  final Map<String, String> _blocked;
  final _changes = StreamController<Map<String, String>>.broadcast();
  final reports = <Map<String, dynamic>>[];
  MemorySafety([Map<String, String> blocked = const {}]) : _blocked = {...blocked};

  @override String get uid => 'p0';
  @override bool get member => true;
  @override String get myName => tr('יוסי כהן', 'Yossi Cohen');
  @override Future<void> report({required String targetUid, required String targetName, required String reason, required String text,
      required String where, String bookingId = ''}) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    reports.add(reportFields(reporterId: uid, reporterName: myName, targetUid: targetUid, targetName: targetName,
      reason: reason, text: text, where: where, bookingId: bookingId));
  }
  @override Future<void> block(String other, String name) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _blocked[other] = name;
    _changes.add({..._blocked});
  }
  @override Future<void> unblock(String other) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _blocked.remove(other);
    _changes.add({..._blocked});
  }
  @override Stream<Map<String, String>> blocked() async* {
    yield {..._blocked};
    yield* _changes.stream;
  }
}

List<PlayerReport> sampleReports(DateTime now) => [
  PlayerReport(id: 'r1', reporterName: tr('עומר חדד', 'Omer Haddad'), targetUid: 'u7', targetName: tr('אבי לוי', 'Avi Levi'),
    reason: 'abuse', where: 'player', createdAt: now.subtract(const Duration(hours: 5)),
    text: tr('צעק על שחקנים ודחף את השוער אחרי גול', 'Shouted at players and pushed the keeper after a goal')),
  PlayerReport(id: 'r2', reporterName: tr('דניאל', 'Daniel'), targetUid: 'u7', targetName: tr('אבי לוי', 'Avi Levi'),
    reason: 'no_show', where: 'request', createdAt: now.subtract(const Duration(days: 2))),
  PlayerReport(id: 'r3', reporterName: tr('מאיה', 'Maya'), targetUid: 'u9', targetName: 'spam_user_2026',
    reason: 'spam', where: 'request', status: 'handled', action: 'suspend', createdAt: now.subtract(const Duration(days: 6)),
    suspendedUntil: now.add(const Duration(days: 24)), text: tr('שלח קישור לאתר הימורים בהודעה', 'Sent a betting site link in the message')),
  PlayerReport(id: 'r4', reporterName: tr('כרים', 'Karim'), targetUid: 'u3', targetName: tr('רמי', 'Rami'),
    reason: 'other', where: 'player', status: 'handled', createdAt: now.subtract(const Duration(days: 9)),
    text: tr('לא שילם את החלק שלו', "Didn't pay his share")),
];

class PreviewReports extends ReportsBackend {
  PreviewReports() : _list = sampleReports(DateTime.now());
  List<PlayerReport> _list;
  final _changes = StreamController<List<PlayerReport>>.broadcast();
  @override Stream<List<PlayerReport>> reports() async* {
    yield _list;
    yield* _changes.stream;
  }
  @override Future<void> handle(String reportId, {required bool suspend}) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    _list = [
      for (final r in _list)
        r.id != reportId ? r : PlayerReport(id: r.id, reporterName: r.reporterName, targetUid: r.targetUid, targetName: r.targetName,
          reason: r.reason, text: r.text, where: r.where, createdAt: r.createdAt, status: 'handled',
          action: suspend ? 'suspend' : '', suspendedUntil: suspend ? DateTime.now().add(const Duration(days: 30)) : null),
    ];
    _changes.add(_list);
  }
}

Widget safetyPreviewFor(String page) => page == 'reports'
    ? Scaffold(appBar: AppTopBar(title: tr('דיווחים', 'Reports'), showBack: false, maxWidth: AppSize.wide), body: OwnerReportsView(backend: PreviewReports()))
    : BlockedPlayersScreen(api: MemorySafety({'u7': tr('אבי לוי', 'Avi Levi'), 'u9': 'spam_user_2026'}));
