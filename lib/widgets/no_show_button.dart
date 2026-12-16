import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/errors.dart';
import '../services/lang.dart';

/// After this many "didn't show up" marks a player books through the court
/// (phone) instead of the app. Counted by the server on users/{uid}.noShows.
const int kNoShowLimit = 3;

/// Court admin: mark that the person who booked didn't come (or undo it).
/// Shown once the game has started, and only for bookings made in the app.
class NoShowButton extends StatelessWidget {
  final String docId;
  final Map<String, dynamic> booking;
  const NoShowButton({super.key, required this.docId, required this.booking});

  @override
  Widget build(BuildContext context) {
    final uid = (booking['userId'] as String?) ?? '';
    final start = bookingStart(booking);
    if (uid.isEmpty || uid == 'manual' || start == null || start.isAfter(DateTime.now())) {
      return const SizedBox.shrink();
    }
    final marked = booking['noShow'] == true;
    final name = ((booking['userName'] as String?) ?? '').trim();
    return Semantics(
      identifier: 'admin_noshow_$docId',
      button: true,
      container: true,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: () async {
            if (!marked) {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  backgroundColor: cardColor,
                  title: Text(tr('${name.isEmpty ? 'השחקן' : name} לא הגיע?', "${name.isEmpty ? 'The player' : name} didn't show up?"),
                    style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
                  content: Text(tr('אחרי $kNoShowLimit פעמים שלא הגיע, הוא יוכל להזמין רק דרכך (בטלפון). אפשר לבטל את הסימון.',
                      "After $kNoShowLimit times they can only book through you (by phone). You can undo this."),
                    style: TextStyle(color: textSecondary)),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
                    TextButton(onPressed: () => Navigator.pop(ctx, true),
                      child: Text(tr('סמן שלא הגיע', 'Mark no-show'), style: TextStyle(color: colorError, fontWeight: FontWeight.w900))),
                  ],
                ),
              );
              if (ok != true) return;
            }
            try {
              await FirebaseFirestore.instance.collection('bookings').doc(docId).update({'noShow': !marked});
            } catch (e) {
              if (context.mounted) showAppError(context, e);
            }
          },
          icon: Icon(marked ? Icons.person_off : Icons.person_off_outlined, size: 16, color: marked ? colorError : textSecondary),
          label: Text(
            marked ? tr('סומן: לא הגיע · ביטול הסימון', 'Marked no-show · undo') : tr('לא הגיע?', "Didn't show up?"),
            style: TextStyle(color: marked ? colorError : textSecondary, fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}
