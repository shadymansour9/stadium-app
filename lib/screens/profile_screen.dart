import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/tab_memory.dart';
import '../services/auth_service.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/push_service.dart';
import '../services/roles.dart';
import '../widgets/app_bars.dart';
import '../widgets/privacy_link.dart';
import 'contact_screen.dart';
import 'edit_profile_screen.dart';
import 'player_shell.dart';
import '../modules/store_shop.dart';
import '../modules/venue_modules.dart';
import '../school/school_parent.dart';
import '../widgets/design/design.dart';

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
    return Scaffold(
      appBar: PlayerAppBar(title: tr('פרופיל', 'Profile')),
      body: FutureBuilder<List<dynamic>>(
        future: _future,
        builder: (ctx, snap) {
          if (snap.hasData) _memory.save(snap.data!);
          final waiting = snap.connectionState == ConnectionState.waiting;
          final results = snap.hasData ? snap.data : (waiting ? _memory.value : null);
          if (waiting && results == null) {
            return const SkeletonList(rows: 4, height: 120);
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
            onRefresh: () async => setState(_refresh),
            child: PageList(children: [
              StadiumCard(padding: const EdgeInsetsDirectional.all(AppSpace.s24), child: Column(children: [
                AppAvatar(name: name.isNotEmpty ? name : (user?.email ?? ''), size: 80, photoUrl: user?.photoURL),
                const SizedBox(height: AppSpace.s12),
                Text(name.isNotEmpty ? name : tr('שחקן', 'Player'), style: context.text.h1, textAlign: TextAlign.center),
                if (city.isNotEmpty) Text(city, style: context.text.label),
                if (user?.emailVerified == false) ...[
                  const SizedBox(height: AppSpace.s12),
                  StatusBadge(label: tr('אימייל לא אומת', 'Email not verified'), tone: StatusTone.warning, icon: Icons.warning_amber_rounded),
                ],
              ])),
              const SizedBox(height: AppSpace.item),
              Row(children: [
                Expanded(child: StatTile(value: '$total', label: tr('הזמנות', 'Bookings'))),
                const SizedBox(width: AppSpace.item),
                Expanded(child: StatTile(
                  value: '${{for (final d in bookingsSnap?.docs ?? const []) (d.data() as Map<String, dynamic>)['stadiumName']}.length}',
                  label: tr('מגרשים ששיחקת בהם', 'Courts played'),
                )),
              ]),

              const SizedBox(height: AppSpace.section),
              SectionHeader(title: tr('פרטים אישיים', 'Personal details')),
              const SizedBox(height: AppSpace.item),
              RowGroup(children: [
                InfoRow(icon: Icons.email_outlined, label: tr('אימייל', 'Email'), value: email, ltr: true),
                if (phone.isNotEmpty) InfoRow(icon: Icons.phone_outlined, label: tr('טלפון', 'Phone'), value: phone, ltr: true),
                if (dob.isNotEmpty) InfoRow(icon: Icons.cake_outlined, label: tr('תאריך לידה', 'Date of birth'), value: dob, ltr: true),
                if (gender.isNotEmpty) InfoRow(icon: Icons.wc_outlined, label: tr('מין', 'Gender'), value: _genderLabel(gender)),
                if (city.isNotEmpty) InfoRow(icon: Icons.location_city_outlined, label: tr('עיר', 'City'), value: city),
              ]),

              const SizedBox(height: AppSpace.section),
              SectionHeader(title: tr('חשבון', 'Account')),
              const SizedBox(height: AppSpace.item),
              RowGroup(children: [
                AppRow(icon: Icons.edit_outlined, title: tr('עריכת פרטים', 'Edit details'), onTap: () async {
                  final changed = await Navigator.push<bool>(
                    context,
                    MaterialPageRoute(builder: (_) => EditProfileScreen(initial: data)),
                  );
                  if (changed == true && mounted) setState(_refresh);
                }),
                AppRow(icon: Icons.calendar_month_outlined, title: tr('ההזמנות שלי', 'My bookings'),
                  onTap: () => openPlayerTab(context, 1)),
                if (anyStoreOpen()) AppRow(icon: Icons.shopping_bag_outlined, title: tr('ההזמנות שלי מהחנות', 'My store orders'),
                  onTap: () => navigateTo(context, const MyStoreOrdersScreen())),
                if (anySchoolOpen()) AppRow(icon: Icons.school_outlined, title: tr('הילדים והרישומים שלי', 'My kids and sign-ups'),
                  onTap: () => navigateTo(context, const MySchoolScreen())),
                AppRow(icon: Icons.notifications_active_outlined, title: tr('הגדרות התראות', 'Notification settings'),
                  onTap: () => openPushSettings(context)),
                AppRow(icon: Icons.contact_support_outlined, title: tr('צור קשר', 'Contact us'),
                  onTap: () => navigateTo(context, const ContactScreen())),
              ]),
              const SizedBox(height: AppSpace.item),
              RowGroup(children: [
                AppRow(icon: Icons.logout_rounded, title: tr('יציאה', 'Sign out'), danger: true, onTap: () => signOutUser(context)),
              ]),
              const SizedBox(height: AppSpace.s24),
              Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: AppSpace.s16, children: [
                privacyLink(context),
                Semantics(
                  identifier: 'profile_delete_account',
                  button: true,
                  container: true,
                  child: TextButton(
                    onPressed: () => deleteMyAccount(context),
                    child: Text(tr('מחק את החשבון שלי', 'Delete my account'),
                      style: context.text.label.copyWith(color: context.colors.danger)),
                  ),
                ),
              ]),
            ]),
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
}
