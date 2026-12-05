import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_text_field.dart';
import 'auth_controller.dart';

class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _emailCtrl = TextEditingController();
  final _dobCtrl = TextEditingController();
  final _pwdCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  String? _resetToken;
  String? _statusMsg;
  bool _loading = false;

  static final _pwdRx = RegExp(r'^(?=.*[a-z])(?=.*[A-Z])(?=.*\d)(?=.*[^A-Za-z\d]).{8,}$');

  @override
  void dispose() {
    _emailCtrl.dispose();
    _dobCtrl.dispose();
    _pwdCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDob() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(1998, 1, 1),
      firstDate: DateTime(1920),
      lastDate: DateTime.now(),
    );
    if (picked != null) {
      setState(() => _dobCtrl.text = DateFormat('yyyy-MM-dd').format(picked));
    }
  }

  Future<void> _verify() async {
    setState(() {
      _loading = true;
      _statusMsg = null;
    });
    try {
      final res = await ref.read(authRepositoryProvider).forgotPasswordVerify(
            email: _emailCtrl.text.trim().toLowerCase(),
            dateOfBirth: _dobCtrl.text.trim(),
          );
      setState(() {
        _statusMsg = res['message']?.toString();
        _resetToken = res['resetToken'] as String?;
      });
    } on DioException catch (e) {
      setState(() {
        _statusMsg = (e.response?.data is Map)
            ? e.response?.data['message']?.toString()
            : 'Request failed. Please try again.';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _reset() async {
    if (_resetToken == null) return;
    setState(() {
      _loading = true;
      _statusMsg = null;
    });
    try {
      await ref.read(authRepositoryProvider).resetPassword(
            resetToken: _resetToken!,
            newPassword: _pwdCtrl.text,
            confirmPassword: _confirmCtrl.text,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Password updated. Please sign in.')),
        );
        context.pop();
      }
    } on DioException catch (e) {
      setState(() {
        _statusMsg = (e.response?.data is Map)
            ? e.response?.data['message']?.toString()
            : 'Unable to reset password.';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Forgot Password')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.pageMargin),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_resetToken == null) ...[
                Text(
                  'Enter your registered email and date of birth to verify your identity.',
                  style: tt.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.xl),
                AppTextField(
                  label: 'Email',
                  controller: _emailCtrl,
                  hintText: 'you@example.com',
                  keyboardType: TextInputType.emailAddress,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: AppSpacing.md),
                AppTextField(
                  label: 'Date of Birth',
                  controller: _dobCtrl,
                  hintText: 'YYYY-MM-DD',
                  readOnly: true,
                  onTap: _pickDob,
                  suffixIcon: const Icon(Icons.calendar_today_outlined, size: 18),
                ),
                const SizedBox(height: AppSpacing.xl),
                AppButton(
                  label: 'Continue',
                  isLoading: _loading,
                  onPressed: _emailCtrl.text.trim().isNotEmpty && _dobCtrl.text.isNotEmpty
                      ? _verify
                      : null,
                ),
              ] else ...[
                Text('Set your new password.', style: tt.bodyMedium),
                const SizedBox(height: AppSpacing.xl),
                AppTextField(
                  label: 'New Password',
                  controller: _pwdCtrl,
                  obscureText: true,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: AppSpacing.md),
                AppTextField(
                  label: 'Confirm Password',
                  controller: _confirmCtrl,
                  obscureText: true,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: AppSpacing.xl),
                AppButton(
                  label: 'Update Password',
                  isLoading: _loading,
                  onPressed: _pwdRx.hasMatch(_pwdCtrl.text) && _confirmCtrl.text == _pwdCtrl.text
                      ? _reset
                      : null,
                ),
              ],
              if (_statusMsg != null) ...[
                const SizedBox(height: AppSpacing.lg),
                Text(_statusMsg!, style: tt.bodyMedium),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
