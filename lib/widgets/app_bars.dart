import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/auth_service.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/push_service.dart';
import '../services/roles.dart';
import '../screens/login_screen.dart';
import '../screens/contact_screen.dart';
import '../screens/notifications_screen.dart';
import '../screens/profile_screen.dart';
import '../screens/app_contact_config_screen.dart';
import 'app_logo.dart';
import 'design/design.dart';

// ==================== TOP BARS ====================
// AppTopBar with the app's own actions. Main tabs show the bell and the
// menu; inner screens have the back button and a centered title only.

/// Player screens.
class PlayerAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final PreferredSizeWidget? bottom;
  final double maxWidth;
  /// Inner screens: the one action at the end.
  final List<Widget> actions;
  const PlayerAppBar({super.key, this.title = '', this.bottom, this.maxWidth = AppSize.column, this.actions = const []});

  @override
  Size get preferredSize => Size.fromHeight(AppTopBar.height + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) => AppTopBar(
    title: title,
    bottom: bottom,
    maxWidth: maxWidth,
    actions: Navigator.of(context).canPop() ? actions : [
      ...actions,
      const NotificationsBell(),
      const SizedBox(width: AppSpace.s8),
      const PlayerMenuButton(),
    ],
  );
}

/// The bell, with a dot while something is unread.
class NotificationsBell extends StatelessWidget {
  const NotificationsBell({super.key});

  @override
  Widget build(BuildContext context) => unreadNotifications((context, unread) => Stack(children: [
    CircleIconButton(
      icon: Icons.notifications_none_rounded,
      tooltip: tr('התראות', 'Notifications'),
      semanticsId: 'top_bar_notifications',
      onPressed: () => openNotifications(context),
    ),
    if (unread) PositionedDirectional(top: AppSpace.s12, end: AppSpace.s12, child: IgnorePointer(child: Container(
      width: 8, height: 8,
      decoration: BoxDecoration(color: context.colors.accentText, shape: BoxShape.circle),
    ))),
  ]));
}

Widget unreadNotifications(Widget Function(BuildContext context, bool unread) builder) {
  final user = FirebaseAuth.instance.currentUser;
  return StreamBuilder<QuerySnapshot>(
    stream: user == null ? null : FirebaseFirestore.instance
        .collection('notifications')
        .where('userId', isEqualTo: user.uid)
        .where('read', isEqualTo: false)
        .snapshots(),
    builder: (context, snap) => builder(context, (snap.data?.docs.length ?? 0) > 0),
  );
}

Future<void> openNotifications(BuildContext context) async {
  if (!await requireAccount(context) || !context.mounted) return;
  navigateTo(context, const NotificationsScreen());
}

// ---------- menus ----------

typedef _Entry = (String value, IconData icon, String label, Color? color);

Widget _menu(BuildContext context, List<_Entry?> entries, {Widget? button}) {
  final c = context.colors;
  return PopupMenuButton<String>(
    tooltip: tr('תפריט', 'Menu'),
    padding: EdgeInsets.zero,
    offset: const Offset(0, 52),
    itemBuilder: (ctx) => [
      for (final e in entries)
        if (e == null)
          const PopupMenuDivider()
        else
          PopupMenuItem<String>(value: e.$1, child: Row(children: [
            Icon(e.$2, color: e.$4 ?? c.textSecondary, size: AppSize.icon),
            const SizedBox(width: AppSpace.s12),
            Flexible(child: Text(e.$3, style: context.text.body.copyWith(color: e.$4 ?? c.textPrimary))),
          ])),
    ],
    onSelected: (value) => _picked(context, value),
    child: button ?? const _MenuCircle(),
  );
}

Future<void> _picked(BuildContext context, String value) async {
  switch (value) {
    case 'profile':
      navigateTo(context, const ProfileScreen());
    case 'contact':
      navigateTo(context, const ContactScreen());
    case 'edit_contact':
      navigateTo(context, const AppContactConfigScreen());
    case 'push':
      await openPushSettings(context);
    case 'theme':
      toggleAppTheme();
    case 'language':
      toggleAppLanguage(context);
    case 'login':
      navigateTo(context, const LoginScreen());
    case 'logout':
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(tr('יציאה?', 'Sign out?')),
          content: Text(tr('האם אתה בטוח שברצונך לצאת?', 'Are you sure you want to sign out?')),
          actions: [
            GhostButton(label: tr('ביטול', 'Cancel'), onPressed: () => Navigator.pop(dialog, false)),
            DangerButton(label: tr('יציאה', 'Sign out'), expand: false, onPressed: () => Navigator.pop(dialog, true)),
          ],
        ),
      );
      if (ok == true && context.mounted) await signOutUser(context);
  }
}

_Entry get _contact => ('contact', Icons.support_agent_outlined, tr('צור קשר', 'Contact'), null);
_Entry get _theme => ('theme', isLightMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
  isLightMode ? tr('מצב כהה', 'Dark mode') : tr('מצב בהיר', 'Light mode'), null);
_Entry get _language => ('language', Icons.language_rounded, isHebrew ? 'English' : 'עברית', null);

/// Contact, theme, language and signing in or out. [button] replaces the
/// round menu button (Home's stays dark on the video in both themes).
class PlayerMenuButton extends StatelessWidget {
  final Widget? button;
  const PlayerMenuButton({super.key, this.button});

  @override
  Widget build(BuildContext context) => _menu(context, button: button, [
    _contact, _theme, _language, null,
    if (isGuestUser)
      ('login', Icons.login_rounded, tr('כניסה / הרשמה', 'Sign in / Register'), context.colors.accentText)
    else
      ('logout', Icons.logout_rounded, tr('יציאה', 'Sign out'), context.colors.danger),
  ]);
}

class _AdminMenuButton extends StatelessWidget {
  const _AdminMenuButton();

  @override
  Widget build(BuildContext context) => _menu(context, [
    ('profile', Icons.person_outline_rounded, tr('הפרופיל שלי', 'My profile'), null),
    null, _contact,
    if (isOwnerEmail(FirebaseAuth.instance.currentUser?.email))
      ('edit_contact', Icons.edit_note_rounded, tr('ערוך פרטי קשר', 'Edit contact info'), null),
    ('push', Icons.notifications_active_outlined, tr('התראות על הזמנות', 'Booking notifications'), null),
    _theme, _language, null,
    ('logout', Icons.logout_rounded, tr('יציאה', 'Sign out'), context.colors.danger),
  ]);
}

class _MenuCircle extends StatelessWidget {
  const _MenuCircle();

  @override
  Widget build(BuildContext context) => SizedBox.square(dimension: AppSize.touch, child: Center(child: Container(
    width: 44, height: 44,
    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: context.colors.border)),
    child: Icon(Icons.menu_rounded, size: AppSize.icon, color: context.colors.textPrimary),
  )));
}

/// Court admin, coach and owner screens: the logo, the title and the menu;
/// inner screens like the players' ones.
class AdminAppBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget? title;
  final PreferredSizeWidget? bottom;
  final List<Widget> actions;
  const AdminAppBar({super.key, this.title, this.bottom, this.actions = const []});

  @override
  Size get preferredSize => Size.fromHeight(AppTopBar.height + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final inner = Navigator.of(context).canPop();
    final heading = DefaultTextStyle.merge(style: context.text.h2, maxLines: 1, overflow: TextOverflow.ellipsis,
      child: title ?? const SizedBox.shrink());
    return AppTopBar(
      title: '',
      titleWidget: inner ? heading : Row(mainAxisSize: MainAxisSize.min, children: [
        const AppLogo(size: AppSize.avatar, radius: AppRadius.sm),
        const SizedBox(width: AppSpace.s12),
        Flexible(child: heading),
      ]),
      bottom: bottom,
      maxWidth: AppSize.wide,
      actions: inner ? actions : [...actions, const _AdminMenuButton()],
    );
  }
}
