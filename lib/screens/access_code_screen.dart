import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../widgets/design/design.dart';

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
              title: Text(tr('פרטי הזמנה', 'Booking details')),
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
                  child: Text(tr('סגור', 'Close')),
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

  Widget _detailRow(String label, String value) => InfoRow(label: label, value: value);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppTopBar(title: tr('קוד גישה', 'Access code'), maxWidth: 440),
    body: PageList(maxWidth: 440, top: AppSpace.s16, children: [
      Text(tr('הזן את הקוד שקיבלת בעת ההזמנה', 'Enter the code you got when you booked'), style: context.text.label),
      const SizedBox(height: AppSpace.s16),
      AppTextField(
        controller: _codeCtrl,
        label: tr('קוד הזמנה', 'Booking code'),
        prefixIcon: Icons.confirmation_number_outlined,
        keyboardType: TextInputType.number,
        onSubmitted: (_) => _checkCode(),
      ),
      const SizedBox(height: AppSpace.s24),
      PrimaryButton(label: tr('בדוק קוד', 'Check the code'), loading: _loading, onPressed: _checkCode),
    ]),
  );
}
