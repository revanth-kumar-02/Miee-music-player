import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_typography.dart';
import '../../domain/radio_models.dart';
import '../../providers/radio_providers.dart';

/// Compact indicator shown in the Playing Queue when a Song or Artist Radio
/// session is active, allowing the user to end the radio session cleanly.
class RadioSessionBanner extends ConsumerWidget {
  const RadioSessionBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final radioState = ref.watch(radioSessionProvider);
    final seed = radioState.seed;
    if (seed == null || radioState.status == RadioSessionStatus.idle) {
      return const SizedBox.shrink();
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: context.colors.accentCobalt.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: context.colors.accentCobalt.withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.radio_rounded,
            size: 18,
            color: context.colors.accentCobalt,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  seed.displayLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyMedium.copyWith(
                    color: context.colors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  radioState.isBusy
                      ? 'Finding matching tracks...'
                      : (radioState.errorMessage ?? 'Playing similar music'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodySmall.copyWith(
                    color: context.colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (radioState.isBusy)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: context.colors.accentCobalt,
                ),
              ),
            ),
          TextButton(
            onPressed: () => ref.read(radioSessionProvider.notifier).endRadio(),
            child: const Text('End'),
          ),
        ],
      ),
    );
  }
}
