import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../widgets/design_widgets.dart';

// ==================== ACCESS CODE ====================
class AccessCodeScreen extends StatefulWidget {
  const AccessCodeScreen({super.key});

  @override
  State<AccessCodeScreen> createState() => _AccessCodeScreenState();
}

class _AccessCodeScreenState extends State<AccessCodeScreen> {
  final _codeCtrl = TextEditingController();
  bool _loading = false;

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkCode() async {
    final code = _codeCtrl.text.trim();
    if (code.isEmpty) return;
    setState(() => _loading = true);
    try {
      final query = await FirebaseFirestore.instance
          .collection('booking_slots')
          .where('bookingCode', isEqualTo: code)
          .limit(1)
          .get();
      if (query.docs.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(tr('קוד לא נמצא', 'Code not found')),
              backgroundColor: colorError,
            ),
          );
        }
      } else {
        final data = query.docs.first.data();
        if (mounted) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: cardColor,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
              title: Text(tr('פרטי הזמנה', 'Booking Details'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _detailRow(tr('שם', 'Name'), '${data['userName'] ?? '-'}'),
                  _detailRow(courtWord(data['sport'] as String? ?? kSportFootball, 'מגרש', 'Field'), '${data['stadiumName'] ?? '-'}'),
                  _detailRow(tr('תאריך', 'Date'), '${data['date'] ?? '-'}'),
                  _detailRow(tr('שעה', 'Time'), '${data['time'] ?? '-'}'),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(tr('סגור', 'Close'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Text('$label: ', style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
        Expanded(child: Text(value, style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 700;

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: isMobile ? spaceMd : spaceXl,
              vertical: spaceLg,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: InkWell(
                      onTap: () => Navigator.pop(context),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 40, height: 40,
                        decoration: BoxDecoration(
                          color: cardColor,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: borderColor),
                        ),
                        child: Icon(
                          Icons.arrow_back,
                          color: textPrimary, size: 18,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: spaceLg),
                  Center(
                    child: Container(
                      width: 72, height: 72,
                      decoration: BoxDecoration(
                        color: accentOrange.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(Icons.qr_code_2_rounded, color: accentOrange, size: 40),
                    ),
                  ),
                  const SizedBox(height: spaceMd),
                  Text(
                    tr('קוד גישה', 'Access Code'),
                    style: TextStyle(color: textPrimary, fontSize: 24, fontWeight: FontWeight.w900),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr('הזן את הקוד שקיבלת בעת ההזמנה', 'Enter the code you received'),
                    style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w500),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: spaceLg),
                  Container(
                    padding: const EdgeInsets.all(spaceLg),
                    decoration: BoxDecoration(
                      color: cardColor,
                      borderRadius: BorderRadius.circular(radiusXl),
                      border: Border.all(color: borderColor),
                    ),
                    child: Column(children: [
                      appTextField(
                        controller: _codeCtrl,
                        label: tr('קוד הזמנה', 'Booking code'),
                        icon: Icons.confirmation_number_outlined,
                        keyboardType: TextInputType.number,
                      ),
                      const SizedBox(height: spaceMd),
                      appPrimaryButton(
                        label: _loading ? tr('בודק...', 'Checking...') : tr('בדוק קוד', 'Check Code'),
                        icon: _loading ? null : Icons.search,
                        onPressed: _loading ? null : _checkCode,
                      ),
                    ]),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
