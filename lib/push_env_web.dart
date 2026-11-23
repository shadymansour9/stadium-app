import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

@JS('Notification')
external JSAny? get _notificationClass;

@JS('PushManager')
external JSAny? get _pushManagerClass;

bool _standalone() =>
    web.window.matchMedia('(display-mode: standalone)').matches ||
    // Safari's own flag for a site opened from the home screen.
    ((web.window.navigator as JSObject).getProperty<JSAny?>('standalone'.toJS)?.dartify() == true);

bool _isIos() {
  final ua = web.window.navigator.userAgent;
  final iPadOs = web.window.navigator.platform == 'MacIntel' && web.window.navigator.maxTouchPoints > 1;
  return RegExp(r'iPhone|iPad|iPod').hasMatch(ua) || iPadOs;
}

/// The browser can show push notifications here (and now).
bool webPushSupported() {
  if (_notificationClass == null || _pushManagerClass == null) return false;
  if (_isIos() && !_standalone()) return false;
  return true;
}

/// iPhone/iPad in Safari, not opened from the home screen: Apple only allows
/// push for sites added to the home screen (iOS 16.4+).
bool iosNeedsHomeScreen() => _isIos() && !_standalone();
