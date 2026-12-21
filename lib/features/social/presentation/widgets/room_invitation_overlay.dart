import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/router/app_router.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../shared/widgets/miee_brand_header.dart';
import '../../../../shared/widgets/profile_avatar.dart';
import '../../domain/room_invitation_overlay_model.dart';
import '../../providers/room_invitation_overlay_provider.dart';

/// Global overlay host mounted inside `MieeApp.builder` so incoming foreground
/// room invitations appear above whichever screen is currently visible.
class RoomInvitationOverlayHost extends ConsumerWidget {
  const RoomInvitationOverlayHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(roomInvitationOverlayProvider);
    final invitation = state.current;
    if (invitation == null) return const SizedBox.shrink();

    final c = context.colors;
    final notifier = ref.read(roomInvitationOverlayProvider.notifier);

    return Positioned.fill(
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Dimmed, blurred scrim behind the invitation card.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: state.isBusy ? null : notifier.dismissCurrent,
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: ColoredBox(color: c.scrim),
                ),
              ),
            ),
            SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: RoomInvitationCard(
                    invitation: invitation,
                    isJoining: state.isJoining,
                    isDeclining: state.isDeclining,
                    errorMessage: state.errorMessage,
                    queuedCount: state.queue.length,
                    onDismiss: notifier.dismissCurrent,
                    onDecline: () async {
                      await notifier.declineCurrent();
                    },
                    onJoin: () async {
                      final joined = await notifier.joinCurrent();
                      if (joined) {
                        await ref.read(appRouterProvider).push('/rooms/active');
                      }
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Theme-aware Miee Jam invitation card (~1.1:1 width-to-height target ratio,
/// 84–88% screen width, strictly using Miee Nordic Cobalt semantic colors).
class RoomInvitationCard extends StatelessWidget {
  final RoomInvitationDetails invitation;
  final bool isJoining;
  final bool isDeclining;
  final String? errorMessage;
  final int queuedCount;
  final VoidCallback onJoin;
  final VoidCallback onDecline;
  final VoidCallback onDismiss;
  final DateTime? now;

  const RoomInvitationCard({
    super.key,
    required this.invitation,
    required this.onJoin,
    required this.onDecline,
    required this.onDismiss,
    this.isJoining = false,
    this.isDeclining = false,
    this.errorMessage,
    this.queuedCount = 0,
    this.now,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final media = MediaQuery.of(context);
    final screenW = media.size.width;
    final screenH = media.size.height;

    // 86% of available screen width, clamped safely for narrow phones & tablets.
    final cardWidth = (screenW * 0.86).clamp(260.0, 420.0).toDouble();
    // Target ~1.1:1 width-to-height ratio while never overflowing shorter screens.
    final targetHeight = cardWidth / 1.1;
    final maxSafeHeight =
        (screenH - media.padding.vertical - 48.0).clamp(240.0, 680.0);
    final effectiveMinHeight =
        targetHeight <= maxSafeHeight ? targetHeight : 0.0;

    final isBusy = isJoining || isDeclining;
    final unavailableReason =
        invitation.unavailableReasonAt(now ?? DateTime.now().toUtc());
    final canJoin = unavailableReason == null;
    final bannerText = errorMessage ?? unavailableReason;

    return Container(
      width: cardWidth,
      constraints: BoxConstraints(
        minHeight: effectiveMinHeight,
        maxHeight: maxSafeHeight,
      ),
      decoration: BoxDecoration(
        color: c.surfaceElevated,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: c.borderSubtle, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black
                .withValues(alpha: context.isDarkMode ? 0.45 : 0.14),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 1. Miee branding / app identity
                MieeWordmarkDot(
                  fontSize: 18,
                  textColor: c.textPrimary,
                  dotColor: c.accentCobalt,
                  fontWeight: FontWeight.w800,
                ),
                const SizedBox(height: 10),

                // 2. Compact room/group icon badge
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: c.accentSubtleBg,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: c.accentCobalt.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Icon(
                    Icons.groups_rounded,
                    size: 22,
                    color: c.accentCobalt,
                  ),
                ),
                const SizedBox(height: 8),

                // 3. "Room Invitation" label
                Text(
                  'Room Invitation',
                  style: TextStyle(
                    color: c.accentTint,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 4),

                // 4. Main heading
                Text(
                  "You've been invited to a Miee Jam",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 4),

                // 5. Short description
                Text(
                  'Listen together in a real-time room.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: c.textSecondary,
                    fontSize: 12.5,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 12),

                // 6. Inviter information
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: c.surfaceInput,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: c.borderLight),
                  ),
                  child: Row(
                    children: [
                      ProfileAvatar(
                        imageUrl: invitation.hostAvatarUrl,
                        fallbackInitials: invitation.hostDisplayName,
                        size: 34,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              invitation.hostDisplayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              invitation.inviterContext,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.textSecondary,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),

                // 7. Room preview
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: c.surfaceCard,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: c.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      _SquareArtworkThumb(
                        imageUrl: invitation.roomArtworkUrl,
                        size: 38,
                        fallbackIcon: Icons.radio_rounded,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              invitation.roomName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Wrap(
                              spacing: 8,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (invitation.listenerCount != null)
                                  Text(
                                    '${invitation.listenerCount} listener${invitation.listenerCount == 1 ? '' : 's'}',
                                    style: TextStyle(
                                      color: c.textSecondary,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                if (invitation.isLive)
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: c.accentCobalt,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Live',
                                        style: TextStyle(
                                          color: c.accentTint,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // 8. Now Playing preview (only when actual room state provides it)
                if (invitation.hasNowPlaying) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: c.surfaceInput,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: c.borderLight),
                    ),
                    child: Row(
                      children: [
                        _SquareArtworkThumb(
                          imageUrl: invitation.currentTrackArtworkUrl,
                          size: 34,
                          fallbackIcon: Icons.music_note_rounded,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                invitation.currentTrackTitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.textPrimary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (invitation.currentTrackArtist != null &&
                                  invitation.currentTrackArtist!
                                      .trim()
                                      .isNotEmpty)
                                Text(
                                  invitation.currentTrackArtist!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: c.textSecondary,
                                    fontSize: 11.5,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (invitation.isTrackPlaying != null) ...[
                          const SizedBox(width: 8),
                          Icon(
                            invitation.isTrackPlaying!
                                ? Icons.equalizer_rounded
                                : Icons.pause_rounded,
                            size: 16,
                            color: c.accentTint,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],

                if (bannerText != null && bannerText.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: c.errorContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      bannerText,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.error,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 12),

                // 9. Primary full-width "Join Room" button
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: ElevatedButton(
                    onPressed: (!canJoin || isBusy) ? null : onJoin,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: c.accentCobalt,
                      foregroundColor: c.onPrimary,
                      disabledBackgroundColor: c.surfaceInput,
                      disabledForegroundColor: c.textMuted,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: isJoining
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: c.onPrimary,
                            ),
                          )
                        : const Text(
                            'Join Room',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 6),

                // 10. Secondary "Decline" button
                SizedBox(
                  width: double.infinity,
                  height: 40,
                  child: TextButton(
                    onPressed: isBusy ? null : onDecline,
                    style: TextButton.styleFrom(
                      foregroundColor: c.textSecondary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: isDeclining
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: c.textSecondary,
                            ),
                          )
                        : const Text(
                            'Decline',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ),
                if (queuedCount > 0) ...[
                  const SizedBox(height: 2),
                  Text(
                    '+$queuedCount more invitation${queuedCount == 1 ? '' : 's'} waiting',
                    style: TextStyle(
                      color: c.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Subtle top-right close icon for visual dismissal without declining.
          Positioned(
            top: 8,
            right: 8,
            child: IconButton(
              tooltip: 'Close',
              icon: Icon(Icons.close_rounded, size: 18, color: c.textSecondary),
              onPressed: isBusy ? null : onDismiss,
              visualDensity: VisualDensity.compact,
            ),
          ),
        ],
      ),
    );
  }
}

class _SquareArtworkThumb extends StatelessWidget {
  final String? imageUrl;
  final double size;
  final IconData fallbackIcon;

  const _SquareArtworkThumb({
    required this.imageUrl,
    required this.size,
    required this.fallbackIcon,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final url = imageUrl?.trim();
    if (url != null &&
        (url.startsWith('http://') || url.startsWith('https://'))) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.network(
          url,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _fallback(c),
        ),
      );
    }
    return _fallback(c);
  }

  Widget _fallback(MieeSemanticColors c) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.accentSubtleBg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(fallbackIcon, size: size * 0.5, color: c.accentCobalt),
    );
  }
}
