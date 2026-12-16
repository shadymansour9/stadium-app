import 'dart:async';
import 'package:flutter/material.dart';
import '../excel_report.dart';
import '../export_stub.dart' if (dart.library.html) '../export_web.dart';
import '../theme/colors.dart';
import 'catalog.dart';
import 'lang.dart';

// ==================== EXCEL EXPORT ====================
/// Downloads the bookings as a tidy Excel report (see excel_report.dart).
Future<void> exportToCSV(BuildContext context, List<Map<String,dynamic>> bookings, String filename) async {
  final bytes = buildBookingsReport(bookings, hebrew: isHebrew);
  if (bytes == null) return;
  // "WyO80…_monthly_11-2026" -> "shadystadium_חודשי_11-2026": court names, not ids.
  var name = filename;
  for (final c in [...allStadiums, ...hiddenCourts]) {
    final id = c['id'] as String;
    if (name.contains(id)) name = name.replaceAll(id, c['name'] as String);
  }
  if (isHebrew) {
    const words = {'daily': 'יומי', 'weekly': 'שבועי', 'monthly': 'חודשי', 'custom': 'טווח',
      'upcoming': 'עתידיות', 'history': 'היסטוריה', 'report': 'דוח', 'all_bookings': 'כל_ההזמנות'};
    words.forEach((en, he) => name = name.replaceAll(en, he));
  }
  name = name.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
  final path = await saveExcelFile(bytes, '$name.xlsx');
  if (!context.mounted) return;
  final total = bookings.fold<int>(0, (s, b) => s + reportAmount(b));
  final owed = bookings.fold<int>(0, (s, b) => s + bookingMissingAmount(b));
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(path.isNotEmpty
        ? tr('הקובץ הורד · ${bookings.length} הזמנות · ₪$total${owed > 0 ? ' · חסר ₪$owed' : ''}',
             'File downloaded · ${bookings.length} bookings · ₪$total${owed > 0 ? ' · ₪$owed owed' : ''}')
        : tr('שגיאה בשמירה', 'Save failed')),
    backgroundColor: path.isNotEmpty ? accentGreen : Colors.red,
    duration: const Duration(seconds: 3),
  ));
}
