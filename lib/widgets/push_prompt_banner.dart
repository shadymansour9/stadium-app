import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/enums.dart';
import '../services/lang.dart';
import '../services/push_service.dart';
import 'design/design.dart';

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
    final c = context.colors;
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: AppSpace.s16),
      child: StadiumCard(
        semanticsId: 'push_banner',
        padding: const EdgeInsetsDirectional.fromSTEB(AppSpace.card, AppSpace.s12, AppSpace.s4, AppSpace.s4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.notifications_active_outlined, color: c.textSecondary, size: AppSize.icon),
            const SizedBox(width: AppSpace.s12),
            Expanded(child: Text(
              tr('קבל תזכורת לפני משחק והודעה כשמישהו מצטרף או כששעה מתפנה',
                 'Get a reminder before games and a note when someone joins or a time frees up'),
              style: context.text.body)),
            const SizedBox(width: AppSpace.s12),
          ]),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: _close, child: Text(tr('לא עכשיו', 'Not now'), style: context.text.label)),
            GhostButton(label: tr('הפעל תזכורות', 'Turn on'), onPressed: () async {
              await openPushSettings(context);
              await _check();
            }),
          ]),
        ]),
      ),
    );
  }
}
