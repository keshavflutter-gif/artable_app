import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:artable_app/app/theme/app_gradients.dart';
import 'package:artable_app/features/auth/presentation/bloc/auth_cubit.dart';
import 'package:artable_app/app/routes/app_routes.dart';
import 'package:artable_app/core/services/deep_link_service.dart';
import 'package:artable_app/core/services/notification_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.initialEmail, this.initialPassword});

  final String? initialEmail;
  final String? initialPassword;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController _emailController;
  late final TextEditingController _passwordController;
  bool _obscurePassword = true;
  String? _emailError;
  String? _passwordError;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail ?? '');
    _passwordController = TextEditingController(
      text: widget.initialPassword ?? '',
    );
  }

  Future<void> _goAfterLogin() async {
    final opened = await DeepLinkService.consumePendingIfAny();
    if (!mounted) return;
    if (opened) return;
    final openedNotif =
        await NotificationService.instance.consumePendingNavigation();
    if (!mounted) return;
    if (!openedNotif) {
      context.go(AppRoutes.home);
    }
  }

  Future<void> _submitLogin() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    String? emailErr;
    String? passErr;

    if (email.isEmpty) {
      emailErr = 'Email address is required';
    } else if (!RegExp(
      r'^[a-zA-Z0-9.+_-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
    ).hasMatch(email)) {
      emailErr = 'Please enter a valid email address';
    }

    if (password.isEmpty) {
      passErr = 'Password is required';
    }

    setState(() {
      _emailError = emailErr;
      _passwordError = passErr;
    });

    if (emailErr != null || passErr != null) {
      return;
    }

    final auth = context.read<AuthCubit>();
    if (auth.isLoading) return;

    // Fetch FCM token before login
    String? fcmToken = NotificationService.instance.currentToken;
    if (fcmToken == null || fcmToken.trim().isEmpty) {
      try {
        fcmToken = await NotificationService.instance.getFcmToken();
      } catch (e) {
        debugPrint('Error getting FCM token on login: $e');
      }
    }
    if (fcmToken == null || fcmToken.trim().isEmpty) {
      fcmToken = 'optional-fcm-token';
    }

    final success = await auth.login(email, password, fcmToken: fcmToken);
    if (!mounted) return;

    if (success) {
      await _goAfterLogin();
      return;
    }

    final pending = auth.loginVerificationRequired;
    if (pending != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            pending.channel == 'SMS'
                ? 'Please verify your mobile number to continue.'
                : 'Please verify your email to continue.',
          ),
          backgroundColor: const Color(0xFF9B51E0),
        ),
      );
      final phone = pending.channel == 'SMS' &&
              pending.destination.isNotEmpty &&
              !pending.destination.contains('@')
          ? pending.destination
          : '';
      final phoneQuery = phone.isNotEmpty
          ? '&phone=${Uri.encodeComponent(phone)}'
          : '';
      context.push(
        '${AppRoutes.otpVerification}'
        '?from=login'
        '&destination=${Uri.encodeComponent(pending.destination)}'
        '&verifyId=${Uri.encodeComponent(pending.verifyId)}'
        '&userId=${Uri.encodeComponent(pending.userId)}'
        '&channel=${pending.channel}'
        '&email=${Uri.encodeComponent(pending.email)}'
        '$phoneQuery',
        extra: {
          'email': pending.email,
          'password': pending.password,
          'verifyId': pending.verifyId,
          'userId': pending.userId,
          'channel': pending.channel,
          if (phone.isNotEmpty) 'phoneNumber': phone,
        },
      );
      return;
    }

    final apiMsg = auth.errorMessage ?? 'Unable to log in.';
    final lower = apiMsg.toLowerCase();
    final isPasswordErr = lower.contains('password') ||
        lower.contains('credential') ||
        lower.contains('invalid login') ||
        lower.contains('incorrect');
    final isEmailErr = !isPasswordErr &&
        (lower.contains('email') ||
            lower.contains('user') ||
            lower.contains('not found') ||
            lower.contains('no user'));

    setState(() {
      if (isEmailErr) {
        _emailError = apiMsg;
        _passwordError = null;
      } else {
        _passwordError = apiMsg;
        if (!isPasswordErr) _emailError = null;
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(apiMsg),
        backgroundColor: Colors.redAccent,
      ),
    );
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
              'assets/bg-frame-3.png',
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
            ),
          ),

          // 2. Main Login content in SingleChildScrollView to prevent overflow
          GestureDetector(
            onTap: () => FocusScope.of(context).unfocus(),
            behavior: HitTestBehavior.translucent,
            child: SafeArea(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  24,
                  0,
                  24,
                  24 + MediaQuery.viewInsetsOf(context).bottom,
                ),
              child: Column(
                children: [
                  const SizedBox(height: 16),

                  // Compact Logo Centerpiece
                  SizedBox(
                    height: 125,
                    child: Center(
                      child: Image.asset(
                        'assets/logo1.png',
                        width: 125,
                        height: 125,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // ARTABLE Title
                  const Text(
                    'ARTABLE',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 2.0,
                      color: Color(0xFF1E1633),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),

                  // Tagline with Gradient Text
                  ShaderMask(
                    blendMode: BlendMode.srcIn,
                    shaderCallback: (bounds) =>
                        AppGradients.text.createShader(bounds),
                    child: const Text(
                      'Every Talent Deserves a Stage',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.1,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),

                  const SizedBox(height: 22),

                  // Welcome Back Title & Subtitle (Left-aligned matching Figma)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        Text(
                          'Welcome Back!',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.3,
                            color: Color(0xFF1E1633),
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Log in to continue your creative journey',
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF8E82A6),
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Email Address Input
                  _CustomAuthInput(
                    controller: _emailController,
                    hintText: 'Email Address',
                    icon: Icons.mail_outline_rounded,
                    keyboardType: TextInputType.emailAddress,
                    errorText: _emailError,
                    onChanged: (_) {
                      if (_emailError != null)
                        setState(() => _emailError = null);
                    },
                  ),

                  const SizedBox(height: 12),

                  // Password Input
                  _CustomAuthInput(
                    controller: _passwordController,
                    hintText: 'Password',
                    icon: Icons.lock_outline_rounded,
                    obscureText: _obscurePassword,
                    errorText: _passwordError,
                    onChanged: (_) {
                      if (_passwordError != null)
                        setState(() => _passwordError = null);
                    },
                    suffixIcon: IconButton(
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 18,
                        color: const Color(0xFF9E95B4),
                      ),
                    ),
                  ),

                  const SizedBox(height: 8),

                  // Forgot Password Link
                  Align(
                    alignment: Alignment.centerRight,
                    child: GestureDetector(
                      onTap: () => context.push(AppRoutes.forgotPassword),
                      child: const Text(
                        'Forgot Password?',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF9B51E0),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 18),

                  // LOG IN Button
                  GestureDetector(
                    onTap:
                        context.select<AuthCubit, bool>(
                          (auth) => auth.isLoading,
                        )
                        ? null
                        : _submitLogin,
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
                            (auth) => auth.isLoading,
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
                                  'LOG IN ',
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

                  const SizedBox(height: 20),

                  // OR CONTINUE WITH Divider
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 1,
                          color: const Color(0xFFEFEBF7),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'OR CONTINUE WITH',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFB3A9C9),
                            letterSpacing: 1.0,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Container(
                          height: 1,
                          color: const Color(0xFFEFEBF7),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),

                  // Social Buttons (Google & Apple)
                  Row(
                    children: [
                      Expanded(
                        child: _SocialButton(
                          asset: 'assets/google.svg',
                          label: 'Google',
                          onTap: () async {
                            final auth = context.read<AuthCubit>();
                            final success = await auth.loginWithGoogle();
                            if (!context.mounted) return;
                            if (success) {
                              await _goAfterLogin();
                            } else if (auth.errorMessage != null &&
                                auth.errorMessage!.isNotEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(auth.errorMessage!),
                                  backgroundColor: Colors.redAccent,
                                ),
                              );
                            }
                          },
                        ),
                      ),
                      if (defaultTargetPlatform != TargetPlatform.android) ...[
                        const SizedBox(width: 12),
                        Expanded(
                          child: _SocialButton(
                            asset: 'assets/apple.svg',
                            label: 'Apple',
                            onTap: () async {
                              final auth = context.read<AuthCubit>();
                              final success = await auth.loginWithApple();
                              if (!context.mounted) return;
                              if (success) {
                                await _goAfterLogin();
                              } else if (auth.errorMessage != null &&
                                  auth.errorMessage!.isNotEmpty) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(auth.errorMessage!),
                                    backgroundColor: Colors.redAccent,
                                  ),
                                );
                              }
                            },
                          ),
                        ),
                      ],
                    ],
                  ),

                  const SizedBox(height: 20),

                  // New here? Sign Up Link
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text(
                        'New here? ',
                        style: TextStyle(
                          fontSize: 13,
                          color: Color(0xFF7A6F93),
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                      GestureDetector(
                        onTap: () => context.push(AppRoutes.signup),
                        child: const Text(
                          'Sign Up',
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF9B51E0),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 28),
                ],
              ),
            ),
          ),
          ),
        ],
      ),
    );
  }
}

class _CustomAuthInput extends StatelessWidget {
  const _CustomAuthInput({
    required this.controller,
    required this.hintText,
    required this.icon,
    this.obscureText = false,
    this.keyboardType,
    this.suffixIcon,
    this.errorText,
    this.onChanged,
  });

  final TextEditingController controller;
  final String hintText;
  final IconData icon;
  final bool obscureText;
  final TextInputType? keyboardType;
  final Widget? suffixIcon;
  final String? errorText;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final hasError = errorText != null && errorText!.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: hasError
                  ? const Color(0xFFFF3D77)
                  : const Color(0xFFEFEBF7),
              width: hasError ? 1.5 : 1.2,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFFF6F3FC),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: const Color(0xFF9B51E0)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: controller,
                  obscureText: obscureText,
                  keyboardType: keyboardType,
                  onChanged: onChanged,
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: Color(0xFF1E1633),
                    fontWeight: FontWeight.w500,
                  ),
                  decoration: InputDecoration(
                    hintText: hintText,
                    hintStyle: const TextStyle(
                      fontSize: 13.5,
                      color: Color(0xFFB3A9C9),
                      fontWeight: FontWeight.w400,
                    ),
                    filled: false,
                    fillColor: Colors.transparent,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
              if (suffixIcon != null) suffixIcon!,
            ],
          ),
        ),
        if (hasError)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 4),
            child: Text(
              errorText!,
              style: const TextStyle(
                fontSize: 12,
                color: Colors.redAccent,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
      ],
    );
  }
}

class _SocialButton extends StatelessWidget {
  const _SocialButton({
    required this.asset,
    required this.label,
    required this.onTap,
  });

  final String asset;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(23),
          border: Border.all(color: const Color(0xFFEFEBF7), width: 1.2),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SvgPicture.asset(asset, width: 18, height: 18),
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Color(0xFF1E1633),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
