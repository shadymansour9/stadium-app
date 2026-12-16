import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../models/enums.dart';
import '../services/lang.dart';
import '../services/push_service.dart';

/// Home: "turn on notifications" card, until they're on or it's closed.
class PushPromptBanner extends StatefulWidget {
  const PushPromptBanner({super.key});
  @override
  State<PushPromptBanner> createState() => _PushPromptBannerState();
}

class _PushPromptBannerState extends State<PushPromptBanner> {
  static const _kClosed = 'pushBannerClosed';
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    var closed = false;
    try { closed = (await SharedPreferences.getInstance()).getBool(_kClosed) ?? false; } catch (_) {}
    final state = await pushState();
    if (mounted) setState(() => _show = !closed && (state == PushState.off || state == PushState.iosHomeScreen));
  }

  Future<void> _close() async {
    setState(() => _show = false);
    try { (await SharedPreferences.getInstance()).setBool(_kClosed, true); } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: spaceMd),
      child: Semantics(identifier: 'push_banner', container: true, child: Container(
        padding: const EdgeInsets.all(spaceSm),
        decoration: BoxDecoration(
          color: accentAmber.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(radiusLg),
          border: Border.all(color: accentAmber.withValues(alpha: 0.35)),
        ),
        child: Row(children: [
          Icon(Icons.notifications_active_outlined, color: accentAmber, size: 22),
          const SizedBox(width: spaceSm),
          Expanded(child: Text(
            tr('קבל תזכורת לפני משחק והודעה כשמישהו מצטרף או כששעה מתפנה',
               'Get a reminder before games and a note when someone joins or a time frees up'),
            style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700))),
          TextButton(
            onPressed: () async {
              await openPushSettings(context);
              await _check();
            },
            style: TextButton.styleFrom(backgroundColor: accentAmber, foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
            child: Text(tr('הפעל', 'Turn on'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
          ),
          IconButton(onPressed: _close, visualDensity: VisualDensity.compact,
            icon: Icon(Icons.close_rounded, color: textSecondary, size: 18)),
        ]),
      )),
    );
  }
}
