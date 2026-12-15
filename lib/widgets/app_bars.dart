import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/auth_service.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/push_service.dart';
import '../services/roles.dart';
import 'app_logo.dart';
import '../screens/contact_screen.dart';
import '../screens/notifications_screen.dart';
import '../screens/profile_screen.dart';
import '../screens/app_contact_config_screen.dart';

Widget langButton(BuildContext context) => TextButton(
  onPressed: () => toggleAppLanguage(context),
  child: Text(isHebrew ? 'EN' : 'עב', style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900, fontSize: 13)),
);

// ==================== HELPERS ====================
AppBar playerAppBarFor(String t, BuildContext context) => AppBar(
  backgroundColor: bgColor, elevation: 0, iconTheme: IconThemeData(color: textSecondary),
  title: Text(t, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 2, fontSize: 16)),
  actions: [langButton(context)],
);

// ==================== PLAYER APP BAR ====================
class PlayerAppBar extends StatefulWidget implements PreferredSizeWidget {
  final String? title;
  final PreferredSizeWidget? bottom;

  const PlayerAppBar({super.key, this.title, this.bottom});

  @override
  Size get preferredSize => Size.fromHeight(
    kToolbarHeight + (bottom?.preferredSize.height ?? 0),
  );

  @override
  State<PlayerAppBar> createState() => _PlayerAppBarState();
}

class _PlayerAppBarState extends State<PlayerAppBar> {
  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    return AppBar(
      backgroundColor: bgColor,
      elevation: 0,
      iconTheme: IconThemeData(color: textSecondary),
      title: widget.title != null
          ? Text(
              widget.title!,
              style: TextStyle(
                color: textPrimary,
                fontWeight: FontWeight.w900,
                letterSpacing: isHebrew ? 0 : 2,
                fontSize: 16,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : null,
      bottom: widget.bottom,
      actions: [
        // Notifications bell with unread badge
        StreamBuilder<QuerySnapshot>(
          stream: user != null
              ? FirebaseFirestore.instance
                  .collection('notifications')
                  .where('userId', isEqualTo: user.uid)
                  .where('read', isEqualTo: false)
                  .snapshots()
              : null,
          builder: (ctx, snap) {
            final count = snap.data?.docs.length ?? 0;
            return Stack(
              alignment: Alignment.center,
              children: [
                IconButton(
                  icon: Icon(Icons.notifications_outlined, color: textSecondary),
                  tooltip: tr('התראות', 'Notifications'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const NotificationsScreen()),
                  ),
                ),
                if (count > 0)
                  Positioned(
                    right: 6, top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                      decoration: BoxDecoration(color: accentGreen, shape: BoxShape.circle),
                      child: Center(
                        child: Text(
                          '$count',
                          style: TextStyle(color: bgColor, fontSize: 9, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        // Hamburger menu (matches VenueSelectionScreen header)
        PopupMenuButton<String>(
          tooltip: tr('תפריט', 'Menu'),
          icon: Icon(Icons.menu, color: textSecondary, size: 22),
          color: cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusLg),
            side: BorderSide(color: borderColor),
          ),
          offset: const Offset(0, 48),
          itemBuilder: (ctx) => [
            PopupMenuItem<String>(
              value: 'contact',
              child: _menuRow(Icons.contact_support_outlined, tr('צור קשר', 'Contact'), accentAmber),
            ),
            PopupMenuItem<String>(
              value: 'theme',
              child: _menuRow(isLightMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined, isLightMode ? tr('מצב כהה', 'Dark mode') : tr('מצב בהיר', 'Light mode'), textPrimary),
            ),
            PopupMenuItem<String>(
              value: 'language',
              child: _menuRow(Icons.language, isHebrew ? 'English' : 'עברית', textPrimary),
            ),
            const PopupMenuDivider(),
            PopupMenuItem<String>(
              value: 'logout',
              child: _menuRow(Icons.logout, tr('יציאה', 'Sign Out'), Colors.red),
            ),
          ],
          onSelected: (value) async {
            switch (value) {
              case 'contact':
                navigateTo(context, const ContactScreen());
                break;
              case 'theme':
                toggleAppTheme();
                break;
              case 'language':
                toggleAppLanguage(context);
                break;
              case 'logout':
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    backgroundColor: cardColor,
                    title: Text(
                      tr('יציאה?', 'Sign Out?'),
                      style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold),
                    ),
                    content: Text(
                      tr('האם אתה בטוח שברצונך לצאת?', 'Are you sure you want to sign out?'),
                      style: TextStyle(color: textSecondary),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary)),
                      ),
                      ElevatedButton(
                        onPressed: () => Navigator.pop(context, true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red,
                          foregroundColor: Colors.white, iconColor: Colors.white,
                        ),
                        child: Text(tr('יציאה', 'Sign Out'), style: const TextStyle(fontWeight: FontWeight.w900)),
                      ),
                    ],
                  ),
                );
                if (ok == true && context.mounted) await signOutUser(context);
                break;
            }
          },
        ),
      ],
    );
  }

  Widget _menuRow(IconData icon, String label, Color iconColor) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: 18),
        const SizedBox(width: spaceSm),
        Text(
          label,
          style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

// ==================== ADMIN APP BAR ====================
/// Admin-flavored AppBar — same hamburger menu style as `PlayerAppBar` but
/// without the notifications bell. Items: My Profile, Language, Sign Out.
class AdminAppBar extends StatefulWidget implements PreferredSizeWidget {
  final Widget? title;
  final PreferredSizeWidget? bottom;

  const AdminAppBar({super.key, this.title, this.bottom});

  @override
  Size get preferredSize => Size.fromHeight(
    kToolbarHeight + (bottom?.preferredSize.height ?? 0),
  );

  @override
  State<AdminAppBar> createState() => _AdminAppBarState();
}

class _AdminAppBarState extends State<AdminAppBar> {
  @override
  Widget build(BuildContext context) {
    return AppBar(
      backgroundColor: bgColor,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: borderColor)),
      iconTheme: IconThemeData(color: textSecondary),
      titleSpacing: 12,
      title: Row(mainAxisSize: MainAxisSize.min, children: [
        const AppLogo(size: 34, radius: 9),
        if (widget.title != null) ...[
          const SizedBox(width: 10),
          Flexible(child: widget.title!),
        ],
      ]),
      bottom: widget.bottom,
      actions: [
        PopupMenuButton<String>(
          tooltip: tr('תפריט', 'Menu'),
          icon: Icon(Icons.menu, color: textSecondary, size: 22),
          color: cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusLg),
            side: BorderSide(color: borderColor),
          ),
          offset: const Offset(0, 48),
          itemBuilder: (ctx) {
            final isSuperAdmin = isOwnerEmail(FirebaseAuth.instance.currentUser?.email);
            return [
              PopupMenuItem<String>(
                value: 'profile',
                child: _adminMenuRow(Icons.person_outline, tr('הפרופיל שלי', 'My Profile'), accentGreen),
              ),
              const PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'contact',
                child: _adminMenuRow(Icons.contact_support_outlined, tr('צור קשר', 'Contact'), accentAmber),
              ),
              if (isSuperAdmin)
                PopupMenuItem<String>(
                  value: 'edit_contact',
                  child: _adminMenuRow(Icons.edit_note_outlined, tr('ערוך פרטי קשר', 'Edit Contact Info'), Colors.purple),
                ),
              PopupMenuItem<String>(
                value: 'push',
                child: _adminMenuRow(Icons.notifications_active_outlined, tr('התראות על הזמנות', 'Booking notifications'), accentAmber),
              ),
              PopupMenuItem<String>(
                value: 'theme',
                child: _adminMenuRow(isLightMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined, isLightMode ? tr('מצב כהה', 'Dark mode') : tr('מצב בהיר', 'Light mode'), textPrimary),
              ),
              PopupMenuItem<String>(
                value: 'language',
                child: _adminMenuRow(Icons.language, isHebrew ? 'English' : 'עברית', textPrimary),
              ),
              const PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'logout',
                child: _adminMenuRow(Icons.logout, tr('יציאה', 'Sign Out'), Colors.red),
              ),
            ];
          },
          onSelected: (value) async {
            switch (value) {
              case 'profile':
                navigateTo(context, const ProfileScreen());
                break;
              case 'contact':
                navigateTo(context, const ContactScreen());
                break;
              case 'edit_contact':
                navigateTo(context, const AppContactConfigScreen());
                break;
              case 'push':
                await openPushSettings(context);
                break;
              case 'theme':
                toggleAppTheme();
                break;
              case 'language':
                toggleAppLanguage(context);
                break;
              case 'logout':
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    backgroundColor: cardColor,
                    title: Text(
                      tr('יציאה?', 'Sign Out?'),
                      style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold),
                    ),
                    content: Text(
                      tr('האם אתה בטוח שברצונך לצאת?', 'Are you sure you want to sign out?'),
                      style: TextStyle(color: textSecondary),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary)),
                      ),
                      ElevatedButton(
                        onPressed: () => Navigator.pop(context, true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red,
                          foregroundColor: Colors.white, iconColor: Colors.white,
                        ),
                        child: Text(tr('יציאה', 'Sign Out'), style: const TextStyle(fontWeight: FontWeight.w900)),
                      ),
                    ],
                  ),
                );
                if (ok == true && context.mounted) await signOutUser(context);
                break;
            }
          },
        ),
      ],
    );
  }

  Widget _adminMenuRow(IconData icon, String label, Color iconColor) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: 18),
        const SizedBox(width: spaceSm),
        Text(
          label,
          style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}
