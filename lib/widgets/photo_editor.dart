import 'package:flutter/material.dart';
import '../services/lang.dart';
import 'design/design.dart';

/// Admin: one cover photo with a preview, "choose from gallery", the upload
/// progress and "remove". Used by the court's and the venue's photo pages.
class PhotoEditor extends StatelessWidget {
  final String title;
  /// null: no photo yet, the drawn pitch is shown.
  final Widget? preview;
  final bool loading;
  final bool uploading;
  final double progress;
  final VoidCallback onPick;
  final VoidCallback onRemove;
  final String note;
  const PhotoEditor({super.key, required this.title, required this.preview, required this.loading, required this.uploading,
    required this.progress, required this.onPick, required this.onRemove, required this.note});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Scaffold(
      appBar: AppTopBar(title: title),
      body: loading ? const SkeletonList(rows: 2, height: 200) : PageList(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: SizedBox(height: 220, width: double.infinity, child: preview ?? const MiniPitch()),
        ),
        if (preview == null) ...[
          const SizedBox(height: AppSpace.s8),
          Text(tr('אין עדיין תמונה', 'No photo yet'), textAlign: TextAlign.center, style: t.caption),
        ],
        const SizedBox(height: AppSpace.s24),
        if (uploading) StadiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(tr('מעלה תמונה...', 'Uploading...'), style: t.bodyStrong)),
            Text('${(progress * 100).toInt()}%', style: t.label.tabular),
          ]),
          const SizedBox(height: AppSpace.s12),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.full),
            child: LinearProgressIndicator(value: progress, minHeight: 6, color: c.accent, backgroundColor: c.surfaceRaised),
          ),
        ])) else ...[
          PrimaryButton(label: tr('בחר תמונה מהגלריה', 'Choose a photo'), icon: Icons.add_photo_alternate_outlined, onPressed: onPick),
          if (preview != null) ...[
            const SizedBox(height: AppSpace.item),
            DangerButton(label: tr('הסר תמונה', 'Remove the photo'), icon: Icons.delete_outline_rounded, onPressed: onRemove),
          ],
        ],
        const SizedBox(height: AppSpace.s24),
        AppNotice(tone: StatusTone.info, text: note),
      ]),
    );
  }
}
