import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_text_field.dart';
import '../data/auth_repository.dart';
import 'auth_controller.dart';

class CreateAccountScreen extends ConsumerStatefulWidget {
  const CreateAccountScreen({super.key});

  @override
  ConsumerState<CreateAccountScreen> createState() => _CreateAccountScreenState();
}

class _CreateAccountScreenState extends ConsumerState<CreateAccountScreen> {
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _dobCtrl = TextEditingController();
  final _pwdCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  DateTime? _dob;
  List<GeoItem> _countries = [];
  List<GeoItem> _states = [];
  List<GeoItem> _districts = [];

  int? _countryId;
  int? _stateId;
  int? _districtId;

  bool _loading = false;
  bool _loadingGeo = true;
  bool _obscurePwd = true;
  bool _obscureConfirm = true;
  String? _error;

  static final _emailRx = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static final _e164Rx = RegExp(r'^\+[1-9]\d{6,14}$');
  static final _pwdRx = RegExp(r'^(?=.*[a-z])(?=.*[A-Z])(?=.*\d)(?=.*[^A-Za-z\d]).{8,}$');

  @override
  void initState() {
    super.initState();
    _loadCountries();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _dobCtrl.dispose();
    _pwdCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCountries() async {
    try {
      final list = await ref.read(authRepositoryProvider).getCountries();
      if (mounted) {
        setState(() {
          _countries = list;
          _loadingGeo = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Failed to load countries. Tap retry.';
          _loadingGeo = false;
        });
      }
    }
  }

  Future<void> _onCountryChanged(int? id) async {
    setState(() {
      _countryId = id;
      _stateId = null;
      _districtId = null;
      _states = [];
      _districts = [];
    });
    if (id == null) return;
    final states = await ref.read(authRepositoryProvider).getStates(id);
    if (mounted) setState(() => _states = states);
  }

  Future<void> _onStateChanged(int? id) async {
    setState(() {
      _stateId = id;
      _districtId = null;
      _districts = [];
    });
    if (id == null) return;
    final districts = await ref.read(authRepositoryProvider).getDistricts(id);
    if (mounted) setState(() => _districts = districts);
  }

  bool get _isAgeValid {
    if (_dob == null) return false;
    final now = DateTime.now();
    int age = now.year - _dob!.year;
    if (now.month < _dob!.month || (now.month == _dob!.month && now.day < _dob!.day)) {
      age--;
    }
    return age >= 13;
  }

  bool get _isFormValid =>
      _nameCtrl.text.trim().isNotEmpty &&
      _emailRx.hasMatch(_emailCtrl.text.trim()) &&
      _e164Rx.hasMatch(_phoneCtrl.text.trim()) &&
      _isAgeValid &&
      _countryId != null &&
      _stateId != null &&
      _districtId != null &&
      _pwdRx.hasMatch(_pwdCtrl.text) &&
      _confirmCtrl.text == _pwdCtrl.text;

  Future<void> _pickDob() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(now.year - 20, now.month, now.day),
      firstDate: DateTime(1920),
      lastDate: now,
    );
    if (picked != null) {
      setState(() {
        _dob = picked;
        _dobCtrl.text = DateFormat('yyyy-MM-dd').format(picked);
      });
    }
  }

  Future<void> _submit() async {
    if (!_isFormValid || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).register(
            name: _nameCtrl.text.trim(),
            email: _emailCtrl.text.trim().toLowerCase(),
            phone: _phoneCtrl.text.trim(),
            dateOfBirth: _dobCtrl.text.trim(),
            countryId: _countryId!,
            stateId: _stateId!,
            districtId: _districtId!,
            password: _pwdCtrl.text,
            confirmPassword: _confirmCtrl.text,
          );
    } on DioException catch (e) {
      final msg = (e.response?.data is Map)
          ? (e.response?.data['message']?.toString() ?? 'Registration failed')
          : 'Network error. Please try again.';
      setState(() => _error = msg);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Create Account')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.pageMargin),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppTextField(
                label: 'Full Name',
                controller: _nameCtrl,
                hintText: 'Enter your full name',
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: AppSpacing.md),
              AppTextField(
                label: 'Email',
                controller: _emailCtrl,
                hintText: 'you@example.com',
                keyboardType: TextInputType.emailAddress,
                errorText: _emailCtrl.text.isNotEmpty && !_emailRx.hasMatch(_emailCtrl.text.trim())
                    ? 'Enter a valid email address'
                    : null,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: AppSpacing.md),
              AppTextField(
                label: 'Phone Number (E.164)',
                controller: _phoneCtrl,
                hintText: '+919876543210',
                keyboardType: TextInputType.phone,
                errorText: _phoneCtrl.text.isNotEmpty && !_e164Rx.hasMatch(_phoneCtrl.text.trim())
                    ? 'Use E.164 format (e.g. +919876543210)'
                    : null,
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
                errorText: _dob != null && !_isAgeValid ? 'You must be at least 13 years old' : null,
              ),
              const SizedBox(height: AppSpacing.md),
              _GeoDropdown(
                label: 'Country',
                value: _countryId,
                items: _countries,
                enabled: !_loadingGeo && _countries.isNotEmpty,
                isLoading: _loadingGeo,
                onRetry: _countries.isEmpty && !_loadingGeo ? _loadCountries : null,
                onChanged: _onCountryChanged,
              ),
              const SizedBox(height: AppSpacing.md),
              _GeoDropdown(
                label: 'State',
                value: _stateId,
                items: _states,
                enabled: _states.isNotEmpty,
                onChanged: _onStateChanged,
              ),
              const SizedBox(height: AppSpacing.md),
              _GeoDropdown(
                label: 'District',
                value: _districtId,
                items: _districts,
                enabled: _districts.isNotEmpty,
                onChanged: (v) => setState(() => _districtId = v),
              ),
              const SizedBox(height: AppSpacing.md),
              AppTextField(
                label: 'New Password',
                controller: _pwdCtrl,
                hintText: 'Min 8 chars, upper, lower, digit, symbol',
                obscureText: _obscurePwd,
                errorText: _pwdCtrl.text.isNotEmpty && !_pwdRx.hasMatch(_pwdCtrl.text)
                    ? 'Include upper, lower, digit, and symbol (8+ chars)'
                    : null,
                suffixIcon: IconButton(
                  icon: Icon(_obscurePwd ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
                  onPressed: () => setState(() => _obscurePwd = !_obscurePwd),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: AppSpacing.md),
              AppTextField(
                label: 'Confirm Password',
                controller: _confirmCtrl,
                hintText: 'Re-enter your password',
                obscureText: _obscureConfirm,
                errorText: _confirmCtrl.text.isNotEmpty && _confirmCtrl.text != _pwdCtrl.text
                    ? 'Passwords do not match'
                    : null,
                suffixIcon: IconButton(
                  icon: Icon(_obscureConfirm ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
                  onPressed: () => setState(() => _obscureConfirm = !_obscureConfirm),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                Text(_error!, style: tt.bodyMedium?.copyWith(color: cs.primary)),
              ],
              const SizedBox(height: AppSpacing.xl),
              AppButton(
                label: 'Create Account',
                isLoading: _loading,
                onPressed: _isFormValid ? _submit : null,
              ),
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }
}

class _GeoDropdown extends StatelessWidget {
  const _GeoDropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.enabled,
    required this.onChanged,
    this.isLoading = false,
    this.onRetry,
  });

  final String label;
  final int? value;
  final List<GeoItem> items;
  final bool enabled;
  final ValueChanged<int?> onChanged;
  final bool isLoading;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: tt.labelMedium?.copyWith(color: cs.onSurface)),
            if (isLoading)
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
            else if (onRetry != null)
              GestureDetector(
                onTap: onRetry,
                child: Text('Tap to retry', style: tt.labelSmall?.copyWith(color: cs.primary)),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        DropdownButtonFormField<int>(
          value: value,
          isExpanded: true,
          dropdownColor: cs.surfaceContainerHigh,
          style: tt.bodyLarge?.copyWith(color: cs.onSurface),
          decoration: InputDecoration(
            filled: true,
            fillColor: cs.surfaceContainer,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
              borderSide: BorderSide(color: cs.outline),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
              borderSide: BorderSide(color: cs.outline),
            ),
          ),
          hint: Text(isLoading ? 'Loading $label...' : 'Select $label', style: tt.bodyMedium),
          items: items
              .map((e) => DropdownMenuItem<int>(
                    value: e.id,
                    child: Text(e.name, style: tt.bodyLarge?.copyWith(color: cs.onSurface)),
                  ))
              .toList(),
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}
