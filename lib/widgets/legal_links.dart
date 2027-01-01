import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../services/contact_share.dart';
import '../services/lang.dart';
import 'design/design.dart';

// ==================== LEGAL PAGES ====================
// Plain pages of the website (web/terms.html, privacy.html,
// accessibility.html), on whichever site is open.

enum LegalPage {
  terms('terms'), privacy('privacy'), accessibility('accessibility');

  final String file;
  const LegalPage(this.file);

  String get url => '${kIsWeb ? Uri.base.origin : 'https://stadium-d5b5f.web.app'}/$file.html';
  String get label => switch (this) {
    LegalPage.terms => tr('תנאי שימוש', 'Terms of use'),
    LegalPage.privacy => tr('מדיניות פרטיות', 'Privacy policy'),
    LegalPage.accessibility => tr('הצהרת נגישות', 'Accessibility'),
  };
  String get semanticsId => '${file}_link';
}

void openLegalPage(BuildContext context, LegalPage page) => openExternalLink(context, Uri.parse(page.url));

/// The three pages as quiet text buttons in a row that wraps.
class LegalLinks extends StatelessWidget {
  const LegalLinks({super.key});

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    children: [
      for (final page in LegalPage.values) Semantics(
        identifier: page.semanticsId, button: true, container: true,
        child: TextButton(
          onPressed: () => openLegalPage(context, page),
          child: Text(page.label, style: context.text.label),
        ),
      ),
    ],
  );
}

/// Register: what creating an account agrees to, with both pages linked.
/// Each link is its own button, so screen readers and thumbs can reach it.
class LegalAgreement extends StatelessWidget {
  const LegalAgreement({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    Widget link(LegalPage page, String text) => Semantics(
      identifier: page.semanticsId, link: true, container: true,
      child: InkWell(
        onTap: () => openLegalPage(context, page),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppSize.touch),
          child: Align(widthFactor: 1, child: Text(text, style: t.label.copyWith(
            color: context.colors.accentText, decoration: TextDecoration.underline, decorationColor: context.colors.accentText))),
        ),
      ),
    );
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(tr('ביצירת חשבון אתה מסכים ', 'By creating an account you agree to the '), style: t.label),
        link(LegalPage.terms, tr('לתנאי השימוש', 'terms of use')),
        Text(tr(' ', ' and the '), style: t.label),
        link(LegalPage.privacy, tr('ולמדיניות הפרטיות', 'privacy policy')),
      ],
    );
  }
}
