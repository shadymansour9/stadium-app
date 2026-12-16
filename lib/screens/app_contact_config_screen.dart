import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/app_bars.dart';
import '../widgets/design_widgets.dart';

// ==================== CONTACT CONFIG (SUPER ADMIN) ====================
class AppContactConfigScreen extends StatefulWidget {
  const AppContactConfigScreen({super.key});

  @override
  State<AppContactConfigScreen> createState() => _AppContactConfigScreenState();
}

class _AppContactConfigScreenState extends State<AppContactConfigScreen> {
  final _formKey  = GlobalKey<FormState>();
  final _nameCtrl  = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _noteCtrl  = TextEditingController();
  bool _loading = true;
  bool _saving  = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final doc = await FirebaseFirestore.instance.collection('app_config').doc('contact').get();
      if (doc.exists) {
        final d = doc.data() ?? <String, dynamic>{};
        _nameCtrl.text  = (d['name']  as String?) ?? '';
        _emailCtrl.text = (d['email'] as String?) ?? '';
        _phoneCtrl.text = (d['phone'] as String?) ?? '';
        _noteCtrl.text  = (d['note']  as String?) ?? '';
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await FirebaseFirestore.instance.collection('app_config').doc('contact').set({
        'name':  _nameCtrl.text.trim(),
        'email': _emailCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'note':  _noteCtrl.text.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('פרטי הקשר נשמרו ✓', 'Contact details saved ✓')),
        backgroundColor: accentGreen,
      ));
    } catch (e) {
      if (mounted) showAppError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 700;
    return Scaffold(
      backgroundColor: bgColor,
      appBar: AdminAppBar(
        title: Text(
          tr('ערוך פרטי קשר', 'Edit Contact Info'),
          style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, letterSpacing: isHebrew ? 0 : 1, fontSize: 16),
        ),
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: accentGreen))
          : SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: isMobile ? spaceMd : spaceXl,
                    vertical: spaceLg,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Form(
                      key: _formKey,
                      child: Container(
                        padding: const EdgeInsets.all(spaceLg),
                        decoration: BoxDecoration(
                          color: cardColor,
                          borderRadius: BorderRadius.circular(radiusXl),
                          border: Border.all(color: borderColor),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            appTextField(
                              controller: _nameCtrl,
                              label: tr('שם', 'Name'),
                              icon: Icons.person_outline,
                            ),
                            const SizedBox(height: spaceMd),
                            appTextField(
                              controller: _emailCtrl,
                              label: tr('אימייל', 'Email'),
                              icon: Icons.email_outlined,
                              keyboardType: TextInputType.emailAddress,
                            ),
                            const SizedBox(height: spaceMd),
                            appTextField(
                              controller: _phoneCtrl,
                              label: tr('טלפון', 'Phone'),
                              icon: Icons.phone_outlined,
                              keyboardType: TextInputType.phone,
                            ),
                            const SizedBox(height: spaceMd),
                            TextFormField(
                              controller: _noteCtrl,
                              maxLines: 4,
                              style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
                              decoration: InputDecoration(
                                labelText: tr('הערה', 'Note'),
                                labelStyle: TextStyle(color: textSecondary, fontSize: 13),
                                filled: true,
                                fillColor: cardColor,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
                                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: accentGreen, width: 2)),
                              ),
                            ),
                            const SizedBox(height: spaceLg),
                            appPrimaryButton(
                              label: _saving ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
                              icon: _saving ? null : Icons.save_outlined,
                              onPressed: _saving ? null : _save,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
