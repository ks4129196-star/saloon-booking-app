import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import '../data/salon_repository.dart';
import '../models/profile.dart';

class MobileNumberScreen extends StatefulWidget {
  const MobileNumberScreen({
    super.key,
    required this.profile,
    required this.onSaved,
  });

  final Profile profile;
  final Future<void> Function() onSaved;

  @override
  State<MobileNumberScreen> createState() => _MobileNumberScreenState();
}

class _MobileNumberScreenState extends State<MobileNumberScreen> {
  final _formKey = GlobalKey<FormState>();
  final _repository = SalonRepository();
  late final _phone = TextEditingController(text: widget.profile.phone ?? '');
  bool _saving = false;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await _repository.updateMobileNumber(_phone.text.trim());
      await widget.onSaved();
      if (mounted) Navigator.of(context).pop();
    } on RepositoryException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mobile number')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.m),
          children: [
            const Text(
              'Add a mobile number to sign in with your phone and password.',
              style: AppText.muted,
            ),
            const SizedBox(height: AppSpacing.m),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.telephoneNumber],
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9+()\- ]')),
              ],
              decoration: const InputDecoration(
                labelText: 'Mobile number',
                hintText: '+91 98765 43210',
                prefixIcon: Icon(Icons.phone_outlined),
              ),
              validator: (value) {
                final digits = (value ?? '').replaceAll(RegExp(r'[^0-9]'), '');
                return digits.length >= 8 && digits.length <= 15
                    ? null
                    : 'Enter a valid mobile number.';
              },
              onFieldSubmitted: (_) => _save(),
            ),
            const SizedBox(height: AppSpacing.m),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save mobile number'),
            ),
          ],
        ),
      ),
    );
  }
}
