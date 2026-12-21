import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/design/design.dart';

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
        content: Text(tr('פרטי הקשר נשמרו', 'Contact details saved')),
      ));
    } catch (e) {
      if (mounted) showAppError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: AppSpace.s16);
    return Scaffold(
      appBar: AppTopBar(title: tr('פרטי קשר של האפליקציה', 'App contact info'), maxWidth: 560),
      body: _loading
          ? const SkeletonList(height: AppSize.field)
          : Form(key: _formKey, child: PageList(maxWidth: 560, top: AppSpace.s16, children: [
              Text(tr('מה שהמשתמשים רואים ב"צור קשר".', 'What people see under "Contact us".'), style: context.text.label),
              gap,
              AppTextField(controller: _nameCtrl, label: tr('שם', 'Name'), prefixIcon: Icons.person_outline_rounded),
              gap,
              AppTextField(controller: _emailCtrl, label: tr('אימייל', 'Email'), prefixIcon: Icons.email_outlined, keyboardType: TextInputType.emailAddress),
              gap,
              AppTextField(controller: _phoneCtrl, label: tr('טלפון', 'Phone'), prefixIcon: Icons.phone_outlined, keyboardType: TextInputType.phone),
              gap,
              AppTextField(controller: _noteCtrl, label: tr('הערה', 'Note'), maxLines: 4),
              const SizedBox(height: AppSpace.s24),
              PrimaryButton(label: tr('שמור', 'Save'), loading: _saving, onPressed: _save),
            ])),
    );
  }
}
