import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';

/// First letter of a name, for avatars.
String initialOf(String name) {
  final n = name.trim();
  return n.isEmpty ? '?' : n.characters.first.toUpperCase();
}

/// DESIGN.md 6: a circle with a photo, else the initial in bodyStrong on
/// surfaceRaised. [color] fills it with a team colour (text #0E0F11);
/// [ring] draws the MVP's 3px white ring.
class AppAvatar extends StatelessWidget {
  final String name;
  final double size;
  final String? photoUrl;
  final Color? color;
  final bool ring;
  /// A thin outline in the background colour, so stacked avatars separate.
  final bool cutout;
  const AppAvatar({super.key, required this.name, this.size = AppSize.avatar, this.photoUrl, this.color,
    this.ring = false, this.cutout = false});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fill = color ?? c.surfaceRaised;
    final fg = color != null ? TeamColors.onTeam : c.textPrimary;
    final hasPhoto = photoUrl != null && photoUrl!.isNotEmpty;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: fill,
        shape: BoxShape.circle,
        border: ring
            ? Border.all(color: Colors.white, width: 3)
            : cutout ? Border.all(color: c.bg, width: 2) : null,
        image: hasPhoto ? DecorationImage(image: NetworkImage(photoUrl!), fit: BoxFit.cover) : null,
      ),
      alignment: Alignment.center,
      child: hasPhoto ? null : Text(initialOf(name),
        style: context.text.bodyStrong.copyWith(color: fg, fontSize: size * 0.42, height: 1)),
    );
  }
}

/// Overlapping avatars, the first [max] names and a "+N" circle.
class AvatarStack extends StatelessWidget {
  final List<String> names;
  final int max;
  final double size;
  const AvatarStack({super.key, required this.names, this.max = 3, this.size = 28});

  @override
  Widget build(BuildContext context) {
    final shown = names.take(max).toList();
    final extra = names.length - shown.length;
    final count = shown.length + (extra > 0 ? 1 : 0);
    if (count == 0) return const SizedBox.shrink();
    final step = size * 0.72;
    return SizedBox(
      width: size + step * (count - 1),
      height: size,
      child: Stack(children: [
        for (var i = 0; i < count; i++)
          PositionedDirectional(
            start: step * i,
            child: i < shown.length
                ? AppAvatar(name: shown[i], size: size, cutout: true)
                : _More(extra: extra, size: size),
          ),
      ]),
    );
  }
}

class _More extends StatelessWidget {
  final int extra;
  final double size;
  const _More({required this.extra, required this.size});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.surfaceRaised, shape: BoxShape.circle, border: Border.all(color: c.bg, width: 2)),
      child: Text('+$extra', textDirection: TextDirection.ltr,
        style: context.text.caption.copyWith(color: c.textPrimary)),
    );
  }
}
