import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../screens/booking_screen.dart';

// ==================== STADIUM CARD ====================
class StadiumCard extends StatelessWidget {
  final Map<String, dynamic> stadium;
  const StadiumCard({super.key, required this.stadium});
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => navigateTo(context, BookingScreen(stadium: stadium)),
    child: Container(margin: const EdgeInsets.only(bottom: 16), decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(16), border: Border.all(color: borderColor)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance.collection('stadium_config').doc(stadium['id'] as String).snapshots(),
          builder: (ctx, snap) {
            final bgImage = snap.hasData && snap.data!.exists ? (snap.data!.data()?['backgroundImage'] as String?) : null;
            final hasImage = bgImage != null && bgImage.isNotEmpty;
            Widget defaultBg = Container(
              height: 130,
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [accentGreen.withValues(alpha: 0.25), gradientEnd]),
              ),
              child: Center(child: Icon(stadium['type'] == 'Tennis' ? Icons.sports_tennis : Icons.sports_soccer, color: accentGreen.withValues(alpha: 0.6), size: 64)),
            );
            Widget imageWidget = hasImage
              ? ClipRRect(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                  child: Image.network(bgImage,
                    height: 130, width: double.infinity, fit: BoxFit.cover,
                    // Decode at the rendered size so we don't keep huge bitmaps
                    // in memory when the source URL points at a 4K photo.
                    cacheHeight: 260, cacheWidth: 1080,
                    loadingBuilder: (_, child, progress) => progress == null ? child
                      : SizedBox(height: 130, child: Container(decoration: BoxDecoration(borderRadius: BorderRadius.vertical(top: Radius.circular(16)), color: cardColor), child: Center(child: CircularProgressIndicator(color: accentGreen, strokeWidth: 2)))),
                    errorBuilder: (_, __, ___) => defaultBg,
                  ),
                )
              : defaultBg;
            return SizedBox(
              height: 130,
              child: Stack(children: [
                imageWidget,
                if (hasImage)
                  Positioned.fill(child: Container(
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                      color: Colors.black.withValues(alpha: 0.3),
                    ),
                  )),
                Positioned(top: 12, left: 12, child: Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: bgColor.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(8), border: Border.all(color: accentGreen.withValues(alpha: 0.5))), child: Text(stadium['type'], style: TextStyle(color: accentGreen, fontSize: 11, fontWeight: FontWeight.bold)))),
                Positioned(top: 12, right: 12, child: Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: accentGreen, borderRadius: BorderRadius.circular(8)), child: Text(stadium['pricePerHour'] != null ? '₪${stadium['pricePerHour']}/${tr('שעה', 'hr')}' : '₪${stadium['price']}/2hr', style: TextStyle(color: bgColor, fontSize: 11, fontWeight: FontWeight.w900)))),
              ]),
            );
          },
        ),
        Padding(padding: const EdgeInsets.all(14), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(stadium['name'], style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 17, letterSpacing: 1)),
            const SizedBox(height: 4),
            Row(children: [Icon(Icons.location_on_outlined, color: textSecondary, size: 14), const SizedBox(width: 2), Text(stadium['location'], style: TextStyle(color: textSecondary, fontSize: 13))]),
          ])),
          ElevatedButton(onPressed: () => navigateTo(context, BookingScreen(stadium: stadium)),
            style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10)),
            child: Text(tr('הזמן','BOOK'), style: const TextStyle(fontWeight: FontWeight.w900))),
        ])),
      ])),
  );
}
