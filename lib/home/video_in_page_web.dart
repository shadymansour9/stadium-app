import 'package:web/web.dart' as web;

/// True once the video element is laid out in the page. Flutter adds it a
/// little after the widget is built, and Safari shows a black picture when a
/// video starts before that.
bool videoInPage() {
  final videos = web.document.querySelectorAll('video');
  for (var i = 0; i < videos.length; i++) {
    if ((videos.item(i)! as web.Element).getBoundingClientRect().width > 0) return true;
  }
  return false;
}
