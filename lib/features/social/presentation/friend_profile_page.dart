import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../shared/widgets/profile_avatar.dart';
import '../../artwork/presentation/miee_artwork_image.dart';
import '../domain/social_models.dart';
import '../providers/social_providers.dart';

/// Friend profile screen showing server-enforced Currently Playing and
/// limited Recently Played tracks. Never exposes private history or stats.
class FriendProfilePage extends ConsumerWidget {
  final String friendId;
  final FriendSummary? initialFriend;

  const FriendProfilePage({
    super.key,
    required this.friendId,
    this.initialFriend,
  });

  Future<void> _confirmRemove(
    BuildContext context,
    WidgetRef ref,
    String displayName,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove friend?'),
        content: Text(
          'You will stop seeing $displayName’s listening activity and room invites.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(socialRepositoryProvider).removeFriend(friendId);
    ref.invalidate(friendsListProvider);
    if (context.mounted) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final friends = ref.watch(friendsListProvider).valueOrNull ?? const [];
    final friend = initialFriend ??
        friends.where((f) => f.friendId == friendId).firstOrNull;
    final activityAsync = ref.watch(friendActivityProvider(friendId));

    final displayName = friend?.displayName ?? 'Miee Friend';
    final username = friend?.username;

    return Scaffold(
      backgroundColor: c.backgroundPrimary,
      appBar: AppBar(
        backgroundColor: c.backgroundPrimary,
        elevation: 0,
        title: Text(
          displayName,
          style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh activity',
            icon: Icon(Icons.refresh_rounded, color: c.textSecondary),
            onPressed: () => ref.invalidate(friendActivityProvider(friendId)),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'remove') _confirmRemove(context, ref, displayName);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'remove',
                child: Text(
                  'Remove friend',
                  style: TextStyle(color: Colors.redAccent),
                ),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
        children: [
          // Identity header
          Center(
            child: Column(
              children: [
                ProfileAvatar(
                  imageUrl: friend?.avatarUrl ?? '',
                  fallbackInitials: displayName,
                  size: 84,
                ),
                const SizedBox(height: 12),
                Text(
                  displayName,
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (username != null && username.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    '@$username',
                    style: TextStyle(color: c.textSecondary, fontSize: 14),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 24),

          activityAsync.when(
            loading: () => const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: CircularProgressIndicator(),
              ),
            ),
            error: (_, __) => Card(
              elevation: 0,
              color: c.surfaceCard,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Icon(Icons.lock_outline_rounded,
                        size: 32, color: c.textSecondary),
                    const SizedBox(height: 8),
                    Text(
                      'Listening activity is unavailable.',
                      style: TextStyle(
                        color: c.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: () =>
                          ref.invalidate(friendActivityProvider(friendId)),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
            data: (activity) {
              if (!activity.sharingEnabled) {
                return Card(
                  elevation: 0,
                  color: c.surfaceCard,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: c.borderSubtle),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Icon(
                          Icons.visibility_off_outlined,
                          size: 32,
                          color: c.textSecondary,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Listening activity is private',
                          style: TextStyle(
                            color: c.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '$displayName has turned off activity sharing.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: c.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }

              final np = activity.nowPlaying;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Currently Playing',
                    style: TextStyle(
                      color: c.accentCobalt,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    elevation: 0,
                    color: c.surfaceCard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: c.borderSubtle),
                    ),
                    child: np == null
                        ? Padding(
                            padding: const EdgeInsets.all(18),
                            child: Text(
                              'Not playing anything right now.',
                              style: TextStyle(
                                color: c.textSecondary,
                                fontSize: 13.5,
                              ),
                            ),
                          )
                        : ListTile(
                            contentPadding: const EdgeInsets.all(12),
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: MieeArtworkImage(
                                explicitUrl: np.imageUrl,
                                width: 52,
                                height: 52,
                              ),
                            ),
                            title: Text(
                              np.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              np.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: c.textSecondary),
                            ),
                            trailing: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: np.isPlaying
                                    ? c.accentCobalt.withValues(alpha: 0.14)
                                    : c.surfaceInput,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                np.isPlaying ? 'Playing' : 'Paused',
                                style: TextStyle(
                                  color: np.isPlaying
                                      ? c.accentCobalt
                                      : c.textSecondary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                  ),

                  const SizedBox(height: 22),

                  Text(
                    'Recently Played',
                    style: TextStyle(
                      color: c.accentCobalt,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (activity.recentTracks.isEmpty)
                    Card(
                      elevation: 0,
                      color: c.surfaceCard,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: c.borderSubtle),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Text(
                          'No recent tracks shared yet.',
                          style: TextStyle(
                            color: c.textSecondary,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    )
                  else
                    Card(
                      elevation: 0,
                      color: c.surfaceCard,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: c.borderSubtle),
                      ),
                      child: Column(
                        children: [
                          for (int i = 0; i < activity.recentTracks.length; i++) ...[
                            if (i > 0)
                              Divider(height: 1, color: c.borderSubtle),
                            ListTile(
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: MieeArtworkImage(
                                  explicitUrl: activity.recentTracks[i].imageUrl,
                                  width: 44,
                                  height: 44,
                                ),
                              ),
                              title: Text(
                                activity.recentTracks[i].title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Text(
                                activity.recentTracks[i].artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.textSecondary,
                                  fontSize: 12.5,
                                ),
                              ),
                              trailing: Text(
                                formatRelativeSocialTime(
                                  activity.recentTracks[i].playedAt,
                                ),
                                style: TextStyle(
                                  color: c.textSecondary,
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
