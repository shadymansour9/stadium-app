import 'package:flutter/material.dart';
import '../theme/colors.dart';
import '../services/contact_share.dart';
import '../services/lang.dart';

Widget privacyLink(BuildContext context) => Semantics(
  identifier: 'privacy_link',
  button: true,
  container: true,
  child: TextButton(
    onPressed: () => openExternalLink(context, Uri.parse(privacyUrl())),
    child: Text(tr('מדיניות פרטיות', 'Privacy policy'),
      style: TextStyle(color: textSecondary, fontSize: 12, decoration: TextDecoration.underline)),
  ),
);
