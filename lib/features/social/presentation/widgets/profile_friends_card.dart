import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../shared/widgets/profile_avatar.dart';
import '../../providers/social_providers.dart';

/// Compact Friends summary card rendered inside ProfilePage below
/// Listening Statistics and before Quick Actions.
class ProfileFriendsCard extends ConsumerWidget {
  const ProfileFriendsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    // Activate realtime listeners & playback activity publisher cleanly.
    ref.watch(socialRealtimeProvider);
    ref.watch(socialPlaybackPublisherProvider);

    final friendsAsync = ref.watch(friendsListProvider);
    final friends = friendsAsync.valueOrNull ?? const [];
    final pendingIncoming = ref.watch(incomingFriendRequestCountProvider);
    final unreadNotifs = ref.watch(unreadSocialNotificationsCountProvider);
    final totalBadge = pendingIncoming + unreadNotifs;

    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.push('/friends'),
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              friends.length == 1
                                  ? '1 Friend'
                                  : '${friends.length} Friends',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: c.textPrimary,
                              ),
                            ),
                            if (totalBadge > 0) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: c.accentCobalt,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  pendingIncoming > 0
                                      ? '$pendingIncoming request${pendingIncoming == 1 ? '' : 's'}'
                                      : '$unreadNotifs new',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          friends.isEmpty
                              ? 'Find friends on Miee to share what you play'
                              : 'See live listening activity and invite to rooms',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (friends.isNotEmpty)
                    SizedBox(
                      height: 34,
                      width: (friends.take(3).length * 22.0) + 12,
                      child: Stack(
                        children: [
                          for (int i = 0; i < friends.take(3).length; i++)
                            Positioned(
                              right: i * 20.0,
                              child: Container(
                                padding: const EdgeInsets.all(1.5),
                                decoration: BoxDecoration(
                                  color: c.backgroundPrimary,
                                  shape: BoxShape.circle,
                                ),
                                child: ProfileAvatar(
                                  imageUrl: friends[i].avatarUrl,
                                  fallbackInitials: friends[i].displayName,
                                  size: 30,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => context.push('/friends'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.textPrimary,
                        side: BorderSide(color: c.borderSubtle),
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      child: const Text(
                        'View All',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => context.push('/friends/add'),
                      icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                      label: const Text(
                        'Add Friend',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: c.accentCobalt,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
