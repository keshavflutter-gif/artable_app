import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:artable_app/app/theme/app_colors.dart';
import 'package:artable_app/app/theme/app_gradients.dart';
import 'package:artable_app/core/widgets/app_back_header.dart';
import 'package:artable_app/core/widgets/app_scaffold.dart';
import 'package:artable_app/features/auth/presentation/bloc/auth_cubit.dart';

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _currentPasswordController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  var _obscureCurrent = true;
  var _obscureNew = true;
  var _obscureConfirm = true;

  String? _currentError;
  String? _newError;
  String? _confirmError;

  @override
  void dispose() {
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _clearFieldErrors() {
    setState(() {
      _currentError = null;
      _newError = null;
      _confirmError = null;
    });
  }

  Future<void> _updatePassword() async {
    final currentPassword = _currentPasswordController.text;
    final newPassword = _newPasswordController.text;
    final confirmPassword = _confirmPasswordController.text;

    String? currentErr;
    String? newErr;
    String? confirmErr;

    if (currentPassword.trim().isEmpty) {
      currentErr = 'Please enter your current password.';
    }

    if (newPassword.trim().isEmpty) {
      newErr = 'Please enter a new password.';
    } else if (newPassword.length < 8) {
      newErr = 'Password must be at least 8 characters long.';
    }

    if (confirmPassword.trim().isEmpty) {
      confirmErr = 'Please confirm your new password.';
    } else if (newPassword.isNotEmpty && newPassword != confirmPassword) {
      confirmErr = 'New password and confirm password do not match.';
    }

    setState(() {
      _currentError = currentErr;
      _newError = newErr;
      _confirmError = confirmErr;
    });

    if (currentErr != null || newErr != null || confirmErr != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(currentErr ?? newErr ?? confirmErr!),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final auth = context.read<AuthCubit>();
    if (auth.isChangingPassword) return;

    final success = await auth.changePassword(
      currentPassword: currentPassword,
      newPassword: newPassword,
    );

    if (!mounted) return;

    if (success) {
      _currentPasswordController.clear();
      _newPasswordController.clear();
      _confirmPasswordController.clear();
      _clearFieldErrors();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password updated successfully!'),
          backgroundColor: AppColors.success,
        ),
      );
      Future.delayed(const Duration(milliseconds: 500), () {
        if (mounted) context.pop();
      });
      return;
    }

    final apiMsg =
        auth.errorMessage ?? 'Failed to update password. Please try again.';
    final lower = apiMsg.toLowerCase();

    setState(() {
      if (lower.contains('old password') ||
          lower.contains('current password') ||
          lower.contains('incorrect password') ||
          lower.contains('wrong password')) {
        _currentError = apiMsg;
        _newError = null;
        _confirmError = null;
      } else if (lower.contains('new password')) {
        _newError = apiMsg;
        _currentError = null;
        _confirmError = null;
      } else {
        _confirmError = apiMsg;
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
  Widget build(BuildContext context) {
    final isChangingPassword = context.select<AuthCubit, bool>(
      (vm) => vm.isChangingPassword,
    );

    return AppScreen(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppBackHeader(title: 'Change Password'),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: AppContent(
                noBottomPad: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFBF9FF),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: const Color(0xFFECE8F5),
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: const BoxDecoration(
                              color: Color(0xFFF3EAFD),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.vpn_key_outlined,
                              color: Color(0xFF8B3DFF),
                              size: 18,
                            ),
                          ),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Keep your account secure',
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    color: Color(0xFF241E38),
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Use a strong password to keep your ARTABLE account secure.',
                                  style: TextStyle(
                                    fontFamily: 'Inter',
                                    color: Color(0xFF8B849C),
                                    fontWeight: FontWeight.w500,
                                    fontSize: 11,
                                    height: 1.3,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    _buildFieldLabel('CURRENT PASSWORD'),
                    const SizedBox(height: 6),
                    _buildPasswordField(
                      controller: _currentPasswordController,
                      hint: 'Enter current password',
                      obscure: _obscureCurrent,
                      hasError: _currentError != null,
                      onToggle: () =>
                          setState(() => _obscureCurrent = !_obscureCurrent),
                      onChanged: (_) {
                        if (_currentError != null) {
                          setState(() => _currentError = null);
                        }
                      },
                    ),
                    if (_currentError != null) _buildInlineError(_currentError!),
                    const SizedBox(height: 16),

                    _buildFieldLabel('NEW PASSWORD'),
                    const SizedBox(height: 6),
                    _buildPasswordField(
                      controller: _newPasswordController,
                      hint: 'Enter new password',
                      obscure: _obscureNew,
                      hasError: _newError != null,
                      onToggle: () => setState(() => _obscureNew = !_obscureNew),
                      onChanged: (_) {
                        if (_newError != null) {
                          setState(() => _newError = null);
                        }
                      },
                    ),
                    if (_newError != null) _buildInlineError(_newError!),
                    const SizedBox(height: 16),

                    _buildFieldLabel('CONFIRM NEW PASSWORD'),
                    const SizedBox(height: 6),
                    _buildPasswordField(
                      controller: _confirmPasswordController,
                      hint: 'Re-enter new password',
                      obscure: _obscureConfirm,
                      hasError: _confirmError != null,
                      onToggle: () =>
                          setState(() => _obscureConfirm = !_obscureConfirm),
                      onChanged: (_) {
                        if (_confirmError != null) {
                          setState(() => _confirmError = null);
                        }
                      },
                    ),
                    if (_confirmError != null) _buildInlineError(_confirmError!),
                    const SizedBox(height: 24),

                    const Text(
                      'PASSWORD RULES',
                      style: TextStyle(
                        fontFamily: 'Inter',
                        color: Color(0xFF8B849C),
                        fontWeight: FontWeight.w700,
                        fontSize: 10,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildRuleItem('At least 8 characters'),
                    const SizedBox(height: 8),
                    _buildRuleItem('Use letters and numbers'),
                    const SizedBox(height: 8),
                    _buildRuleItem('Avoid common passwords'),
                    const SizedBox(height: 32),

                    Container(
                      height: 54,
                      decoration: BoxDecoration(
                        gradient: AppGradients.button,
                        borderRadius: BorderRadius.circular(27),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFFFF5487).withValues(alpha: 0.3),
                            blurRadius: 16,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: isChangingPassword ? null : _updatePassword,
                          borderRadius: BorderRadius.circular(27),
                          child: Center(
                            child: isChangingPassword
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2.2,
                                    ),
                                  )
                                : const Text(
                                    'Update Password',
                                    style: TextStyle(
                                      fontFamily: 'Poppins',
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 15,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 40),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFieldLabel(String label) {
    return Text(
      label,
      style: const TextStyle(
        fontFamily: 'Inter',
        color: Color(0xFF8B849C),
        fontWeight: FontWeight.w700,
        fontSize: 10,
        letterSpacing: 0.8,
      ),
    );
  }

  Widget _buildInlineError(String message) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 4),
      child: Text(
        message,
        style: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 12,
          color: Color(0xFFFF3D77),
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _buildPasswordField({
    required TextEditingController controller,
    required String hint,
    required bool obscure,
    required VoidCallback onToggle,
    required ValueChanged<String> onChanged,
    bool hasError = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF8F7FC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: hasError ? const Color(0xFFFF3D77) : const Color(0xFFECE8F5),
          width: hasError ? 1.5 : 1.2,
        ),
      ),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        onChanged: onChanged,
        cursorColor: const Color(0xFF8B3DFF),
        style: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          color: Color(0xFF241E38),
          fontWeight: FontWeight.w600,
        ),
        decoration: InputDecoration(
          filled: false,
          hintText: hint,
          hintStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 14,
            color: Color(0xFFB7B1C6),
            fontWeight: FontWeight.w400,
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          suffixIcon: IconButton(
            icon: Icon(
              obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              color: const Color(0xFFB7B1C6),
              size: 20,
            ),
            onPressed: onToggle,
          ),
        ),
      ),
    );
  }

  Widget _buildRuleItem(String rule) {
    return Row(
      children: [
        const Icon(
          Icons.check_rounded,
          color: Color(0xFF8B3DFF),
          size: 16,
        ),
        const SizedBox(width: 8),
        Text(
          rule,
          style: const TextStyle(
            fontFamily: 'Inter',
            color: Color(0xFF241E38),
            fontWeight: FontWeight.w500,
            fontSize: 13,
          ),
        ),
      ],
    );
  }
}
