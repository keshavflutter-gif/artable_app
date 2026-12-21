import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:artable_app/app/theme/app_gradients.dart';
import 'package:artable_app/features/auth/presentation/bloc/auth_cubit.dart';
import 'package:artable_app/app/routes/app_routes.dart';
import 'package:artable_app/features/auth/presentation/widgets/otp_input_row.dart';
import 'package:artable_app/features/referral/presentation/bloc/referral_cubit.dart';

class OtpVerificationScreen extends StatefulWidget {
  const OtpVerificationScreen({
    super.key,
    this.from = 'signup',
    this.destination = '+1 •••• •• 123',
    this.verifyId = '',
    this.userId = '',
    this.channel = 'SMS',
    this.email,
    this.phoneNumber,
    this.password,
  });

  final String from;
  final String destination;
  final String verifyId;
  final String userId;
  final String channel;
  final String? email;
  final String? phoneNumber;
  final String? password;

  @override
  State<OtpVerificationScreen> createState() => _OtpVerificationScreenState();
}

class _OtpVerificationScreenState extends State<OtpVerificationScreen> {
  late final List<TextEditingController> _controllers;
  late final List<FocusNode> _focusNodes;
  late String _currentVerifyId;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _currentVerifyId = widget.verifyId;
    _controllers = List.generate(6, (_) => TextEditingController());
    _focusNodes = List.generate(6, (_) => FocusNode());
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  bool _isOtpComplete() => _controllers.every((c) => c.text.length == 1);

  void _clearOtp() {
    for (final c in _controllers) {
      c.clear();
    }
    _focusNodes.first.requestFocus();
  }

  void _showSnack(String message, Color color) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message), backgroundColor: color));
  }

  Future<void> _verify() async {
    if (!_isOtpComplete()) {
      setState(() => _hasError = true);
      _showSnack('Please enter the 6-digit code.', Colors.redAccent);
      return;
    }

    final otp = _controllers.map((c) => c.text.trim()).join();
    final auth = context.read<AuthCubit>();
    if (auth.isVerifyingOtp) return;

    if (widget.from == 'forgot') {
      final targetEmail =
          (widget.email != null && widget.email!.trim().isNotEmpty)
              ? widget.email!.trim()
              : widget.destination.trim();
      final resetToken = await auth.verifyForgotPasswordOtp(
        email: targetEmail,
        otp: otp,
      );
      if (!mounted) return;
      if (resetToken == null || resetToken.isEmpty) {
        setState(() => _hasError = true);
        _clearOtp();
        _showSnack(
          auth.errorMessage ?? 'Invalid or expired code. Please try again.',
          Colors.redAccent,
        );
        return;
      }
      setState(() => _hasError = false);
      _showSnack(
        'Code verified. Please set a new password.',
        const Color(0xFF27AE60),
      );
      final encodedEmail = Uri.encodeComponent(targetEmail);
      final encodedToken = Uri.encodeComponent(resetToken);
      context.push(
        '${AppRoutes.resetPassword}?email=$encodedEmail&token=$encodedToken',
        extra: {'email': targetEmail, 'token': resetToken},
      );
      return;
    }

    final effectiveVerifyId = _currentVerifyId.isNotEmpty
        ? _currentVerifyId
        : (auth.pendingVerifyId ?? '');
    if (effectiveVerifyId.isEmpty) {
      _showSnack(
        'Verification session expired. Tap "Resend Code".',
        Colors.redAccent,
      );
      return;
    }

    final response = await auth.verifyOtp(
      verifyId: effectiveVerifyId,
      otp: otp,
      channel: widget.channel,
      email: widget.email,
      password: widget.password,
    );

    if (!mounted) return;

    if (response == null || !response.success) {
      setState(() => _hasError = true);
      _clearOtp();
      _showSnack(
        auth.errorMessage ??
            (response?.message.isNotEmpty == true
                ? response!.message
                : 'Invalid or expired code. Please try again.'),
        Colors.redAccent,
      );
      return;
    }

    setState(() => _hasError = false);
    _showSnack(
      widget.channel == 'SMS'
          ? 'Mobile number verified successfully'
          : 'Email verified successfully',
      const Color(0xFF27AE60),
    );

    if (widget.from == 'forgot') {
      context.push(AppRoutes.resetPassword);
      return;
    }

    // verifyOtp logs the user in (tokens or auto-login with email/password).
    if (auth.isLoggedIn) {
      if (widget.from == 'signup') {
        unawaited(
          context.read<ReferralCubit>().applyPendingReferralIfAny(),
        );
      }
      context.go(AppRoutes.home);
      return;
    }

    final emailParam = widget.email != null
        ? Uri.encodeComponent(widget.email!)
        : '';
    final loginUrl = emailParam.isNotEmpty
        ? '${AppRoutes.login}?email=$emailParam'
        : AppRoutes.login;
    context.go(loginUrl);
  }

  String? _resolvePhoneNumber() {
    final explicit = widget.phoneNumber?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;

    final dest = widget.destination.trim();
    if (dest.isEmpty || dest.contains('@') || dest.contains('•')) {
      return null;
    }
    final digits = dest.replaceAll(RegExp(r'\D'), '');
    if (digits.length >= 10) return dest;
    return null;
  }

  Future<void> _resendOtp() async {
    final auth = context.read<AuthCubit>();
    if (auth.isResendingOtp || auth.isSendingForgotPassword) return;

    final dest = widget.destination.trim();
    final targetEmail = (widget.email != null && widget.email!.trim().isNotEmpty)
        ? widget.email!.trim()
        : (dest.contains('@') ? dest : null);

    if (widget.from == 'forgot' && targetEmail != null) {
      final res = await auth.forgotPassword(email: targetEmail);
      if (!mounted) return;
      if (res != null && res.success) {
        setState(() => _hasError = false);
        _clearOtp();
        _showSnack(
          res.message.isNotEmpty ? res.message : 'OTP resent successfully',
          const Color(0xFF27AE60),
        );
      } else {
        _showSnack(
          auth.errorMessage ?? res?.message ?? 'Failed to resend OTP',
          Colors.redAccent,
        );
      }
      return;
    }

    // Backend PHONE resend requires phoneNumber (email alone is rejected).
    final targetPhone = _resolvePhoneNumber();

    final response = await auth.resendOtp(
      userId: widget.userId,
      email: targetEmail,
      phoneNumber: targetPhone,
      channel: widget.channel,
    );

    if (!mounted) return;

    if (response != null && response.success) {
      setState(() {
        if (response.verifyId.isNotEmpty) {
          _currentVerifyId = response.verifyId;
        }
        _hasError = false;
      });
      _clearOtp();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            response.message.isNotEmpty
                ? response.message
                : 'OTP resent successfully',
          ),
          backgroundColor: const Color(0xFF27AE60),
        ),
      );
    } else {
      final errorMsg =
          auth.errorMessage ?? response?.message ?? 'Failed to resend OTP';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errorMsg), backgroundColor: Colors.redAccent),
      );
    }
  }

  String get _formattedDestination {
    final raw = widget.destination.trim();
    if (raw.isEmpty || raw == '+1 •••• •• 123') {
      return '+1 **** ** 123';
    }
    if (RegExp(r'^\d{10}$').hasMatch(raw)) {
      return '+91 **** ** ${raw.substring(7)}';
    }
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final backRoute = switch (widget.from) {
      'forgot' => AppRoutes.forgotPassword,
      'login' => AppRoutes.login,
      _ => AppRoutes.signup,
    };

    final screenSize = MediaQuery.sizeOf(context);

    return Scaffold(
      backgroundColor: Colors.white,
      // Keep watercolor background fixed when the keyboard opens.
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Full-bleed background pinned to screen size (ignores keyboard inset)
          Positioned(
            top: 0,
            left: 0,
            width: screenSize.width,
            height: screenSize.height,
            child: Image.asset(
              'assets/bg-frame-1.png',
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
            ),
          ),

          // 2. Main OTP Content inside SingleChildScrollView
          SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                24,
                0,
                24,
                24 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Column(
                children: [
                  const SizedBox(height: 8),

                  // Top Back Button
                  Align(
                    alignment: Alignment.centerLeft,
                    child: GestureDetector(
                      onTap: () => context.canPop()
                          ? context.pop()
                          : context.go(backRoute),
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Color(0x15000000),
                              blurRadius: 8,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.chevron_left_rounded,
                          size: 22,
                          color: Color(0xFF1E1633),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 8),

                  // Logo Centerpiece
                  SizedBox(
                    height: 135,
                    child: Center(
                      child: Image.asset(
                        'assets/logo1.png',
                        width: 135,
                        height: 135,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),

                  const SizedBox(height: 14),

                  // Verify OTP Title
                  const Text(
                    'Verify OTP',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.3,
                      color: Color(0xFF1E1633),
                    ),
                    textAlign: TextAlign.center,
                  ),

                  const SizedBox(height: 8),

                  // Subtitle
                  Text(
                    widget.channel == 'SMS'
                        ? 'Enter the verification code sent to your mobile number'
                        : 'Enter the verification code sent to your email',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF8E82A6),
                      fontWeight: FontWeight.w400,
                      height: 1.35,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _formattedDestination,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF6E6485),
                      letterSpacing: 0.5,
                    ),
                    textAlign: TextAlign.center,
                  ),

                  const SizedBox(height: 20),

                  // 6 OTP Input Boxes
                  OtpInputRow(
                    controllers: _controllers,
                    focusNodes: _focusNodes,
                    hasError: _hasError,
                    onChanged: () {
                      if (_hasError) setState(() => _hasError = false);
                    },
                  ),

                  const SizedBox(height: 12),

                  // Resend Code Link
                  GestureDetector(
                    onTap:
                        context.select<AuthCubit, bool>(
                          (auth) =>
                              auth.isResendingOtp ||
                              auth.isSendingForgotPassword,
                        )
                        ? null
                        : _resendOtp,
                    child:
                        context.select<AuthCubit, bool>(
                          (auth) =>
                              auth.isResendingOtp ||
                              auth.isSendingForgotPassword,
                        )
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF9B51E0),
                            ),
                          )
                        : const Text(
                            'Resend Code',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF9B51E0),
                            ),
                            textAlign: TextAlign.center,
                          ),
                  ),

                  const SizedBox(height: 20),

                  // VERIFY Button
                  GestureDetector(
                    onTap:
                        context.select<AuthCubit, bool>(
                          (auth) => auth.isVerifyingOtp,
                        )
                        ? null
                        : _verify,
                    child: Container(
                      height: 50,
                      decoration: BoxDecoration(
                        gradient: AppGradients.button,
                        borderRadius: BorderRadius.circular(25),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x55FF3D77),
                            blurRadius: 16,
                            offset: Offset(0, 6),
                          ),
                        ],
                      ),
                      alignment: Alignment.center,
                      child:
                          context.select<AuthCubit, bool>(
                            (auth) => auth.isVerifyingOtp,
                          )
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: Colors.white,
                              ),
                            )
                          : const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  'VERIFY ',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                                Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 16,
                                  color: Colors.white,
                                ),
                              ],
                            ),
                    ),
                  ),

                  const SizedBox(height: 120),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
