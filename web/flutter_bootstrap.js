{{flutter_js}}
{{flutter_build_config}}

// Starts the app without a service worker: we build with --pwa-strategy=none,
// and Flutter's own version of this file would still try to register one.
// (Push notifications use firebase-messaging-sw.js, which registers itself.)
_flutter.loader.load();
