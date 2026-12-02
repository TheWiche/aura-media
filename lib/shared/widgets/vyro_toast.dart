import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/theme/vyro_colors.dart';
import '../../core/theme/vyro_dimensions.dart';
import '../../core/theme/vyro_typography.dart';

/// Sleek, auto-dismissing VYRO floating notification pill shown cleanly above the
/// bottom navigation bar. Unlike Material's SnackBar with an action button, this
/// ALWAYS auto-dismisses after [duration] even when Android Accessibility Services
/// (like floating assist balls) are enabled, and supports swipe-to-dismiss.
class VyroToast {
  VyroToast._();

  static OverlayEntry? _activeEntry;
  static Timer? _dismissTimer;

  static void show(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    bool isError = false,
    Duration duration = const Duration(milliseconds: 2400),
  }) {
    dismiss();
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    final tokens = VyroThemeTokens.of(context);
    final bottomInset = MediaQuery.of(context).padding.bottom;

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => Positioned(
        left: 20,
        right: 20,
        bottom: VyroDimensions.navigationHeight + bottomInset + 14,
        child: Material(
          color: Colors.transparent,
          child: Dismissible(
            key: UniqueKey(),
            direction: DismissDirection.horizontal,
            onDismissed: (_) => dismiss(),
            child: GestureDetector(
              onTap: onAction != null
                  ? () {
                      dismiss();
                      onAction();
                    }
                  : dismiss,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: VyroDimensions.radiusMedium,
                  border: Border.all(
                    color: isError
                        ? tokens.error.withValues(alpha: 0.55)
                        : tokens.border,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: VyroColors.black.withValues(alpha: 0.24),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Icon(
                      isError
                          ? Icons.error_outline_rounded
                          : Icons.check_circle_outline_rounded,
                      size: 18,
                      color: isError ? tokens.error : tokens.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        message,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: VyroTypography.bodySmall.copyWith(
                          color: tokens.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (actionLabel != null && onAction != null) ...[
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.primary.withValues(alpha: 0.14),
                          borderRadius: VyroDimensions.radiusFull,
                        ),
                        child: Text(
                          actionLabel,
                          style: VyroTypography.label.copyWith(
                            color: tokens.primary,
                            fontSize: 12,
                          ),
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

    _activeEntry = entry;
    overlay.insert(entry);
    _dismissTimer = Timer(duration, dismiss);
  }

  static void dismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    try {
      _activeEntry?.remove();
    } catch (_) {}
    _activeEntry = null;
  }
}
