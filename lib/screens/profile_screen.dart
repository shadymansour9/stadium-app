import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../models/tab_memory.dart';
import '../services/auth_service.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/push_service.dart';
import '../services/roles.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';
import '../widgets/privacy_link.dart';
import 'contact_screen.dart';
import 'edit_profile_screen.dart';
import 'player_shell.dart';
import '../modules/store_shop.dart';
import '../modules/venue_modules.dart';
import '../school/school_parent.dart';

// ==================== PROFILE ====================
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late Future<List<dynamic>> _future;
  static final _memory = TabMemory<List<dynamic>>();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null && !user.emailVerified) {
      refreshVerified(user).then((ok) { if (ok && mounted) setState(() {}); }).catchError((_) {});
    }
    _future = Future.wait([
      FirebaseFirestore.instance.collection('users').doc(user?.uid).get(),
      FirebaseFirestore.instance.collection('bookings').where('userId', isEqualTo: user?.uid).get(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final init = (user?.displayName ?? user?.email ?? 'P').substring(0, 1).toUpperCase();

    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('פרופיל', 'PROFILE')),
      body: FutureBuilder<List<dynamic>>(
        future: _future,
        builder: (ctx, snap) {
          if (snap.hasData) _memory.save(snap.data!);
          final waiting = snap.connectionState == ConnectionState.waiting;
          final results = snap.hasData ? snap.data : (waiting ? _memory.value : null);
          if (waiting && results == null) {
            return Center(child: CircularProgressIndicator(color: accentGreen));
          }
          final userDoc = results?[0] as DocumentSnapshot<Map<String, dynamic>>?;
          final bookingsSnap = results?[1] as QuerySnapshot<Map<String, dynamic>>?;
          final data = userDoc?.data() ?? <String, dynamic>{};
          final total = bookingsSnap?.docs.length ?? 0;

          final name = (data['name'] as String?) ?? user?.displayName ?? '';
          final email = (data['email'] as String?) ?? user?.email ?? '';
          final phone = (data['phone'] as String?) ?? '';
          final dob = (data['dob'] as String?) ?? '';
          final gender = (data['gender'] as String?) ?? '';
          final city = (data['city'] as String?) ?? '';

          return RefreshIndicator(
            color: accentGreen,
            backgroundColor: cardColor,
            onRefresh: () async => setState(_refresh),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // PROFILE CARD
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(
                    children: [
                      Container(
                        width: 80, height: 80,
                        decoration: BoxDecoration(
                          color: accentGreen.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                          border: Border.all(color: accentGreen.withValues(alpha: 0.4), width: 2),
                        ),
                        child: Center(
                          child: Text(
                            init,
                            style: TextStyle(color: accentGreen, fontSize: 34, fontWeight: FontWeight.w900),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        name.isNotEmpty ? name : tr('שחקן', 'Player'),
                        style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900),
                      ),
                      const SizedBox(height: 4),
                      if (user?.emailVerified == false)
                        Container(
                          margin: const EdgeInsets.only(top: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: colorWarning.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: colorWarning.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.warning_amber_rounded, color: colorWarning, size: 12),
                              const SizedBox(width: 4),
                              Text(
                                tr('אימייל לא אומת', 'Email not verified'),
                                style: TextStyle(color: colorWarning, fontSize: 10, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),

                const SizedBox(height: 20),
                secTitle(tr('פרטים אישיים', 'PERSONAL DETAILS')),
                const SizedBox(height: 12),
                _infoRow(Icons.email_outlined, tr('אימייל', 'Email'), email),
                if (phone.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _infoRow(Icons.phone_outlined, tr('טלפון', 'Phone'), phone),
                ],
                if (dob.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _infoRow(Icons.cake_outlined, tr('תאריך לידה', 'Date of Birth'), dob),
                ],
                if (gender.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _infoRow(Icons.person_outline, tr('מין', 'Gender'), _genderLabel(gender)),
                ],
                if (city.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _infoRow(Icons.location_city_outlined, tr('עיר', 'City'), city),
                ],

                const SizedBox(height: 20),
                secTitle(tr('סטטיסטיקות', 'STATS')),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _statCard(tr('הזמנות', 'BOOKINGS'), '$total', Icons.calendar_month, accentGreen),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _statCard(tr('מגרשים ששיחקת בהם', 'COURTS PLAYED'),
                        '${{for (final d in bookingsSnap?.docs ?? const []) (d.data() as Map<String, dynamic>)['stadiumName']}.length}',
                        Icons.sports_soccer, Colors.blue),
                    ),
                  ],
                ),

                const SizedBox(height: 24),
                secTitle(tr('חשבון', 'ACCOUNT')),
                const SizedBox(height: 12),
                _menuItem(Icons.edit_outlined, tr('ערוך פרטים', 'Edit Details'), accentGreen, () async {
                  final changed = await Navigator.push<bool>(
                    context,
                    MaterialPageRoute(builder: (_) => EditProfileScreen(initial: data)),
                  );
                  if (changed == true && mounted) setState(_refresh);
                }),
                const SizedBox(height: 10),
                _menuItem(Icons.calendar_month_outlined, tr('ההזמנות שלי', 'My Bookings'), accentGreen,
                    () => openPlayerTab(context, 1)),
                if (anyStoreOpen()) ...[
                  const SizedBox(height: 10),
                  _menuItem(Icons.shopping_bag_outlined, tr('ההזמנות שלי מהחנות', 'My store orders'), accentAmber,
                      () => navigateTo(context, const MyStoreOrdersScreen())),
                ],
                if (anySchoolOpen()) ...[
                  const SizedBox(height: 10),
                  _menuItem(Icons.school_outlined, tr('הילדים והרישומים שלי', 'My kids & sign-ups'), colorInfo,
                      () => navigateTo(context, const MySchoolScreen())),
                ],
                const SizedBox(height: 10),
                _menuItem(Icons.notifications_active_outlined, tr('התראות', 'Notifications'), accentAmber,
                    () => openPushSettings(context)),
                const SizedBox(height: 10),
                _menuItem(Icons.contact_support_outlined, tr('צור קשר', 'Contact Us'), accentAmber,
                    () => navigateTo(context, const ContactScreen())),
                const SizedBox(height: 10),
                _menuItem(Icons.logout, tr('יציאה', 'Sign Out'), Colors.red, () => signOutUser(context)),
                const SizedBox(height: spaceLg),
                Center(child: privacyLink(context)),
                Center(child: Semantics(
                  identifier: 'profile_delete_account',
                  button: true,
                  container: true,
                  child: TextButton.icon(
                    onPressed: () => deleteMyAccount(context),
                    icon: Icon(Icons.delete_forever_outlined, size: 18, color: colorError.withValues(alpha: 0.8)),
                    label: Text(tr('מחק את החשבון שלי', 'Delete my account'),
                      style: TextStyle(color: colorError.withValues(alpha: 0.8), fontSize: 13, fontWeight: FontWeight.w700)),
                  ),
                )),
              ],
            ),
          );
        },
      ),
    );
  }

  String _genderLabel(String code) {
    switch (code) {
      case 'male':   return tr('זכר', 'Male');
      case 'female': return tr('נקבה', 'Female');
      case 'other':  return tr('אחר', 'Other');
      default:       return code;
    }
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              color: accentGreen.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: accentGreen, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: isHebrew ? 0 : 1),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _menuItem(IconData icon, String label, Color color, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: borderColor)),
      child: Row(children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 14),
        Text(label, style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
        const Spacer(),
        const Icon(Icons.arrow_forward_ios, color: Color(0xFF444444), size: 12),
      ]),
    ),
  );
}

Widget _statCard(String label, String value, IconData icon, Color color) => Container(
  padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: 0.2))),
  child: Row(children: [
    Icon(icon, color: color, size: 22),
    const SizedBox(width: 10),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: TextStyle(color: textSecondary, fontSize: 10, letterSpacing: isHebrew ? 0 : 1), maxLines: 1, overflow: TextOverflow.ellipsis),
      Text(value, style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.w900), maxLines: 1, overflow: TextOverflow.ellipsis),
    ])),
  ]));
