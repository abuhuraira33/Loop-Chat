import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/errors.dart';
import '../services/phone_auth.dart';
import '../widgets/shared.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, required this.auth});
  final PhoneAuth auth;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _phoneFormKey = GlobalKey<FormState>();
  final _otpFormKey = GlobalKey<FormState>();

  Country _selectedCountry = countries.first;
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();

  VerifyCode? _verifyCode;
  String? _number;
  bool _requesting = false;
  bool _verifying = false;
  String? _error;

  bool get _otpStep => _verifyCode != null;
  bool get _busy => _requesting || _verifying;

  @override
  void dispose() {
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  Future<void> _requestCode() async {
    if (_busy) return;
    if (!_phoneFormKey.currentState!.validate()) return;
    final number = normalizePhone(_phoneController.text, country: _selectedCountry)!;
    HapticFeedback.lightImpact();
    setState(() {
      _requesting = true;
      _error = null;
      _number = number;
    });

    await widget.auth.requestCode(
      number,
      codeSent: (verify) {
        if (!mounted) return;
        setState(() {
          _verifyCode = verify;
          _requesting = false;
          _otpController.clear();
        });
      },
      failed: (error) {
        if (!mounted) return;
        setState(() {
          _requesting = false;
          _error = serviceError(error, 'Could not continue. Try again.');
        });
      },
    );
  }

  Future<void> _verify() async {
    if (_busy || !_otpFormKey.currentState!.validate()) return;
    final verify = _verifyCode!;
    HapticFeedback.lightImpact();
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      await verify(_otpController.text.trim());
      // Auth stream routes the app after sign-in.
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = serviceError(error, 'Invalid OTP. Try again.'));
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  void _changeNumber() {
    setState(() {
      _verifyCode = null;
      _otpController.clear();
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Reveal(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Center(child: LoopMark(size: 64)),
                    const SizedBox(height: 28),
                    Center(
                      child: Text(
                        _otpStep ? 'Enter OTP' : 'Enter your phone number',
                        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -.8),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: Text(
                        _otpStep
                            ? 'Enter the OTP for $_number'
                            : 'Enter your number to continue.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13, height: 1.4),
                      ),
                    ),
                    if (_error case final error?) ...[
                      const SizedBox(height: 16),
                      Semantics(liveRegion: true, child: Text(error, style: TextStyle(color: colors.error))),
                    ],
                    const SizedBox(height: 32),
                    if (!_otpStep)
                      Form(
                        key: _phoneFormKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('COUNTRY / REGION', style: TextStyle(fontSize: 10, letterSpacing: 1.8, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<Country>(
                              key: const Key('country-picker'),
                              initialValue: _selectedCountry,
                              isExpanded: true,
                              decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12)),
                              items: countries
                                  .map((c) => DropdownMenuItem(value: c, child: Text('${c.flag}  ${c.name} (${c.code})', overflow: TextOverflow.ellipsis)))
                                  .toList(),
                              onChanged: _busy ? null : (val) { if (val != null) setState(() => _selectedCountry = val); },
                            ),
                            const SizedBox(height: 20),
                            const Text('PHONE NUMBER', style: TextStyle(fontSize: 10, letterSpacing: 1.8, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 8),
                            TextFormField(
                              key: const Key('phone-input'),
                              controller: _phoneController,
                              keyboardType: TextInputType.phone,
                              enabled: !_busy,
                              autofillHints: const [AutofillHints.telephoneNumber],
                              decoration: InputDecoration(
                                prefixIcon: Padding(
                                  padding: const EdgeInsets.only(left: 16, right: 10, top: 14, bottom: 14),
                                  child: Text(_selectedCountry.code, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                                ),
                                prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
                                hintText: _selectedCountry.code == '+92' ? '0300 1234567' : 'Mobile number',
                              ),
                              validator: (val) {
                                if (val == null || val.trim().isEmpty) return 'Please enter your phone number.';
                                if (normalizePhone(val, country: _selectedCountry) == null) return 'Enter a valid mobile number.';
                                return null;
                              },
                            ),
                            const SizedBox(height: 28),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                key: const Key('send-code'),
                                onPressed: _busy ? null : _requestCode,
                                child: Text(_busy ? 'Please wait…' : 'Continue'),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Form(
                        key: _otpFormKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('OTP CODE', style: TextStyle(fontSize: 10, letterSpacing: 1.8, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 8),
                            TextFormField(
                              key: const Key('otp-input'),
                              controller: _otpController,
                              keyboardType: TextInputType.number,
                              enabled: !_busy,
                              decoration: const InputDecoration(hintText: 'Enter OTP'),
                              validator: (val) {
                                if (val == null || val.trim().isEmpty) return 'Please enter OTP.';
                                return null;
                              },
                            ),
                            const SizedBox(height: 20),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                key: const Key('verify-otp'),
                                onPressed: _busy ? null : _verify,
                                child: Text(_busy ? 'Verifying…' : 'Verify & Continue'),
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextButton(onPressed: _busy ? null : _changeNumber, child: const Text('Change number')),
                          ],
                        ),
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
}
