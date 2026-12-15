import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/lang.dart';
import '../widgets/app_bars.dart';
import '../widgets/city_field.dart';
import '../widgets/design_widgets.dart';

// ==================== EDIT PROFILE ====================
class EditProfileScreen extends StatefulWidget {
  final Map<String, dynamic> initial;
  /// After a sign-in that gave no phone number (Google): same form, with a
  /// title asking the player to complete their details.
  final bool completing;
  const EditProfileScreen({super.key, required this.initial, this.completing = false});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _dobCtrl;
  late final TextEditingController _cityCtrl;
  String? _gender;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl  = TextEditingController(text: (widget.initial['name'] as String?) ?? '');
    _phoneCtrl = TextEditingController(text: (widget.initial['phone'] as String?) ?? '');
    _dobCtrl   = TextEditingController(text: (widget.initial['dob'] as String?) ?? '');
    _cityCtrl  = TextEditingController(text: (widget.initial['city'] as String?) ?? '');
    _gender    = (widget.initial['gender'] as String?);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _dobCtrl.dispose();
    _cityCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDob() async {
    final now = DateTime.now();
    DateTime initial = DateTime(now.year - 20, now.month, now.day);
    if (_dobCtrl.text.isNotEmpty) {
      try {
        final p = _dobCtrl.text.split('/');
        if (p.length == 3) {
          initial = DateTime(int.parse(p[2]), int.parse(p[1]), int.parse(p[0]));
        }
      } catch (_) {}
    }
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1920),
      lastDate: DateTime(now.year - 5),
      // Start on the year list: picking 2000 is one tap, not 25 years of months.
      initialDatePickerMode: DatePickerMode.year,
      builder: (ctx, child) => Theme(
        data: appThemeData(),
        child: child!,
      ),
    );
    if (picked != null) {
      _dobCtrl.text = '${picked.day.toString().padLeft(2, '0')}/${picked.month.toString().padLeft(2, '0')}/${picked.year}';
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final user = FirebaseAuth.instance.currentUser;
      final name = cleanPersonName(_nameCtrl.text);
      await user?.updateDisplayName(name);
      await FirebaseFirestore.instance.collection('users').doc(user!.uid).set({
        'name':  name,
        'phone': _phoneCtrl.text.trim(),
        'dob':   _dobCtrl.text.trim(),
        'gender': _gender ?? '',
        'city':  _cityCtrl.text.trim(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await user.reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('הפרטים נשמרו ✓', 'Details saved ✓')),
        backgroundColor: accentGreen,
        duration: const Duration(seconds: 2),
      ));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('שגיאה בשמירה', 'Error saving')),
        backgroundColor: colorError,
      ));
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
      appBar: PlayerAppBar(title: widget.completing ? tr('השלמת פרטים', 'Complete your details') : tr('ערוך פרטים', 'Edit Details')),
      body: SafeArea(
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(spaceLg),
                      decoration: BoxDecoration(
                        color: cardColor,
                        borderRadius: BorderRadius.circular(radiusXl),
                        border: Border.all(color: borderColor),
                      ),
                      child: Column(children: [
                        appTextField(
                          controller: _nameCtrl,
                          label: tr('שם מלא', 'Full Name'),
                          icon: Icons.person_outline,
                          validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                        ),
                        const SizedBox(height: spaceMd),
                        appTextField(
                          controller: _phoneCtrl,
                          label: tr('טלפון', 'Phone'),
                          icon: Icons.phone_outlined,
                          keyboardType: TextInputType.phone,
                          validator: (v) => (v == null || v.trim().isEmpty) ? tr('שדה חובה', 'Required') : null,
                        ),
                        const SizedBox(height: spaceMd),
                        // Finishing sign-up asks only what booking needs.
                        if (!widget.completing) ...[
                          appTextField(
                            controller: _dobCtrl,
                            label: tr('תאריך לידה (לא חובה)', 'Date of birth (optional)'),
                            icon: Icons.cake_outlined,
                            readOnly: true,
                            onTap: _pickDob,
                          ),
                          const SizedBox(height: spaceMd),
                          _genderDropdown(),
                          const SizedBox(height: spaceMd),
                        ],
                        CityField(
                          controller: _cityCtrl,
                          label: tr('עיר', 'City'),
                          identifier: 'profile_city',
                        ),
                        const SizedBox(height: spaceLg),
                        appPrimaryButton(
                          label: _saving ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
                          icon: _saving ? null : Icons.save_outlined,
                          onPressed: _saving ? null : _save,
                        ),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _genderDropdown() {
    return DropdownButtonFormField<String>(
      value: _gender == null || _gender!.isEmpty ? null : _gender,
      dropdownColor: cardColor,
      style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
      decoration: InputDecoration(
        labelText: tr('מין', 'Gender'),
        prefixIcon: Icon(Icons.wc_outlined, color: textSecondary, size: 20),
        labelStyle: TextStyle(color: textSecondary, fontSize: 13),
        filled: true,
        fillColor: cardColor,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: accentGreen, width: 2)),
      ),
      items: [
        DropdownMenuItem(value: 'male',   child: Text(tr('זכר',  'Male'))),
        DropdownMenuItem(value: 'female', child: Text(tr('נקבה', 'Female'))),
        DropdownMenuItem(value: 'other',  child: Text(tr('אחר',  'Other'))),
      ],
      onChanged: (v) => setState(() => _gender = v),
    );
  }
}
