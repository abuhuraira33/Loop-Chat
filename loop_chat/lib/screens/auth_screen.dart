import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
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
  int? _resendToken;
  int _requestId = 0;
  final _sentAt = <String, DateTime>{};
  Timer? _cooldownTimer;
  int _secondsLeft = 0;
  bool _requesting = false;
  bool _verifying = false;
  bool _verified = false;
  String? _error;

  bool get _otpStep => _verifyCode != null;
  bool get _busy => _requesting || _verifying || _verified;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  Future<void> _requestCode({bool resend = false}) async {
    if (_busy) return;
    if (!resend && !_phoneFormKey.currentState!.validate()) return;
    final number = resend
        ? _number!
        : normalizePhone(_phoneController.text, country: _selectedCountry)!;
    final remaining = _remaining(number);
    if (remaining > 0) {
      setState(
        () =>
            _error = 'Wait $remaining seconds before requesting another code.',
      );
      return;
    }
    HapticFeedback.lightImpact();
    final requestId = ++_requestId;
    setState(() {
      _requesting = true;
      _error = null;
      _number = number;
    });

    void failed(Object error) {
      if (!mounted || requestId != _requestId || _verified || _verifying) {
        return;
      }
      setState(() {
        _requesting = false;
        _error = serviceError(
          error,
          'Could not send a verification code. Try again.',
        );
      });
    }

    try {
      await widget.auth.requestCode(
        number,
        resendToken: resend ? _resendToken : null,
        codeSent: (verify, token) {
          if (!mounted || requestId != _requestId || _verified) return;
          setState(() {
            _verifyCode = verify;
            _resendToken = token;
            _otpController.clear();
            _requesting = false;
            _secondsLeft = 30;
            _sentAt[number] = DateTime.now();
          });
          _cooldownTimer?.cancel();
          _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
            final seconds = _remaining(number);
            setState(() => _secondsLeft = seconds);
            if (seconds == 0) timer.cancel();
          });
        },
        autoVerified: (verify) {
          if (!mounted || requestId != _requestId || _verified || _verifying) {
            return;
          }
          unawaited(_signIn(verify));
        },
        failed: failed,
      );
    } catch (error) {
      failed(error);
    }
  }

  int _remaining(String number) {
    final sentAt = _sentAt[number];
    if (sentAt == null) return 0;
    return (30 - DateTime.now().difference(sentAt).inSeconds).clamp(0, 30);
  }

  void _verifyAndLogin() {
    if (_busy || !_otpFormKey.currentState!.validate()) return;
    final verify = _verifyCode!;
    final code = _otpController.text;
    HapticFeedback.lightImpact();
    unawaited(_signIn(() => verify(code)));
  }

  Future<void> _signIn(Future<void> Function() verify) async {
    setState(() {
      _requesting = false;
      _verifying = true;
      _error = null;
    });
    try {
      await verify();
      if (mounted) setState(() => _verified = true);
    } on FirebaseAuthException catch (error) {
      if (!mounted) return;
      setState(
        () => _error = serviceError(
          error,
          'Could not verify the code. Try again.',
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not verify the code. Try again.');
      }
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  void _changeNumber() {
    _cooldownTimer?.cancel();
    setState(() {
      _requestId++;
      _verifyCode = null;
      _resendToken = null;
      _secondsLeft = 0;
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
                        _otpStep
                            ? 'Verify phone number'
                            : 'Enter your phone number',
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.8,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: Text(
                        _otpStep
                            ? 'Enter the code sent to $_number'
                            : 'Loop Chat will send an SMS code to verify your number.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                    ),
                    if (_error case final error?) ...[
                      const SizedBox(height: 16),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          error,
                          style: TextStyle(color: colors.error),
                        ),
                      ),
                    ],
                    const SizedBox(height: 32),
                    if (!_otpStep) ...[
                      Form(
                        key: _phoneFormKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'COUNTRY / REGION',
                              style: TextStyle(
                                fontSize: 10,
                                letterSpacing: 1.8,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<Country>(
                              key: const Key('country-picker'),
                              initialValue: _selectedCountry,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                              ),
                              items: countries
                                  .map(
                                    (c) => DropdownMenuItem(
                                      value: c,
                                      child: Text(
                                        '${c.flag}  ${c.name} (${c.code})',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: _busy
                                  ? null
                                  : (val) {
                                      if (val != null) {
                                        setState(() => _selectedCountry = val);
                                      }
                                    },
                            ),
                            const SizedBox(height: 20),
                            Text(
                              'PHONE NUMBER',
                              style: const TextStyle(
                                fontSize: 10,
                                letterSpacing: 1.8,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextFormField(
                              key: const Key('phone-input'),
                              controller: _phoneController,
                              keyboardType: TextInputType.phone,
                              enabled: !_busy,
                              autofillHints: const [
                                AutofillHints.telephoneNumber,
                              ],
                              decoration: InputDecoration(
                                prefixIcon: Padding(
                                  padding: const EdgeInsets.only(
                                    left: 16,
                                    right: 10,
                                    top: 14,
                                    bottom: 14,
                                  ),
                                  child: Text(
                                    _selectedCountry.code,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                                prefixIconConstraints: const BoxConstraints(
                                  minWidth: 0,
                                  minHeight: 0,
                                ),
                                hintText: _selectedCountry.code == '+92'
                                    ? '0300 1234567'
                                    : 'Mobile number',
                              ),
                              validator: (val) {
                                if (val == null || val.trim().isEmpty) {
                                  return 'Please enter your phone number.';
                                }
                                if (normalizePhone(
                                      val,
                                      country: _selectedCountry,
                                    ) ==
                                    null) {
                                  return 'Enter a valid mobile number.';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 28),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                key: const Key('generate-otp'),
                                onPressed: _busy ? null : _requestCode,
                                child: _busy
                                    ? const Text('Requesting code…')
                                    : const Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Text('Send code'),
                                          SizedBox(width: 10),
                                          Icon(
                                            Icons.arrow_forward_rounded,
                                            size: 18,
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      Form(
                        key: _otpFormKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'OTP CODE',
                              style: TextStyle(
                                fontSize: 10,
                                letterSpacing: 1.8,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextFormField(
                              key: const Key('otp-input'),
                              controller: _otpController,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              maxLength: 6,
                              enabled: !_busy,
                              autofillHints: const [AutofillHints.oneTimeCode],
                              style: const TextStyle(
                                fontSize: 24,
                                letterSpacing: 8,
                                fontWeight: FontWeight.w700,
                              ),
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: const InputDecoration(
                                hintText: '• • • • • •',
                                counterText: '',
                              ),
                              validator: (val) {
                                if (val == null || val.trim().isEmpty) {
                                  return 'Please enter the OTP code.';
                                }
                                if (val.trim().length != 6) {
                                  return 'Enter the six-digit code.';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 24),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                key: const Key('verify-otp'),
                                onPressed: _busy ? null : _verifyAndLogin,
                                child: Text(
                                  _verifying || _verified
                                      ? 'Verifying…'
                                      : 'Verify & Continue',
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Center(
                              child: TextButton(
                                onPressed: _busy ? null : _changeNumber,
                                child: const Text('Change phone number'),
                              ),
                            ),
                            Center(
                              child: TextButton(
                                onPressed: _busy || _secondsLeft > 0
                                    ? null
                                    : () => _requestCode(resend: true),
                                child: Text(
                                  _requesting
                                      ? 'Requesting code…'
                                      : _secondsLeft > 0
                                      ? 'Resend code in ${_secondsLeft}s'
                                      : 'Resend code',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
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
