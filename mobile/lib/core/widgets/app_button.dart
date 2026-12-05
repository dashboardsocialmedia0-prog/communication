import 'package:flutter/material.dart';
import '../theme/app_tokens.dart';

enum AppButtonVariant { primary, secondary, ghost }

class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = AppButtonVariant.primary,
    this.icon,
    this.isLoading = false,
    this.fullWidth = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonVariant variant;
  final IconData? icon;
  final bool isLoading;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final disabled = onPressed == null || isLoading;

    final Color bg;
    final Color fg;
    final BorderSide side;

    switch (variant) {
      case AppButtonVariant.primary:
        bg = disabled ? cs.surfaceContainerHigh : cs.primary;
        fg = disabled ? cs.onSurfaceVariant : cs.onPrimary;
        side = BorderSide.none;
      case AppButtonVariant.secondary:
        bg = cs.surfaceContainer;
        fg = disabled ? cs.onSurfaceVariant : cs.onSurface;
        side = BorderSide(color: cs.outline, width: 1);
      case AppButtonVariant.ghost:
        bg = Colors.transparent;
        fg = disabled ? cs.onSurfaceVariant : cs.onSurface;
        side = BorderSide.none;
    }

    final child = isLoading
        ? SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: fg),
                const SizedBox(width: AppSpacing.sm),
              ],
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(color: fg),
              ),
            ],
          );

    return SizedBox(
      width: fullWidth ? double.infinity : null,
      height: 52,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          side: side,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.md),
          onTap: disabled ? null : onPressed,
          child: Center(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: child,
          )),
        ),
      ),
    );
  }
}
