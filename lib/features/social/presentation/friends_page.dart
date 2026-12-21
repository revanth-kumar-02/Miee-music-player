import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../shared/widgets/profile_avatar.dart';
import '../../rooms/providers/room_providers.dart';
import '../domain/social_models.dart';
import '../providers/social_providers.dart';

/// Main Friends screen reached from Profile -> Friends.
/// Tabs: Friends | Requests | Notifications
class FriendsPage extends ConsumerStatefulWidget {
  final int initialTabIndex;
  final String? highlightRequestId;

  const FriendsPage({
    super.key,
    this.initialTabIndex = 0,
    this.highlightRequestId,
  });

  @override
  ConsumerState<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends ConsumerState<FriendsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 2),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _refreshAll() {
    ref.invalidate(friendsListProvider);
    ref.invalidate(friendRequestsProvider);
    ref.invalidate(socialNotificationsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    ref.watch(socialRealtimeProvider);

    final incomingCount = ref.watch(incomingFriendRequestCountProvider);
    final unreadNotifs = ref.watch(unreadSocialNotificationsCountProvider);

    return Scaffold(
      backgroundColor: c.backgroundPrimary,
      appBar: AppBar(
        backgroundColor: c.backgroundPrimary,
        elevation: 0,
        title: Text(
          'Friends',
          style: TextStyle(
            color: c.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Add Friend',
            icon: Icon(Icons.person_add_alt_1_rounded, color: c.accentCobalt),
            onPressed: () => context.push('/friends/add'),
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: Icon(Icons.refresh_rounded, color: c.textSecondary),
            onPressed: _refreshAll,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          labelColor: c.accentCobalt,
          unselectedLabelColor: c.textSecondary,
          indicatorColor: c.accentCobalt,
          tabs: [
            const Tab(text: 'Friends'),
            Tab(
              text: incomingCount > 0 ? 'Requests ($incomingCount)' : 'Requests',
            ),
            Tab(
              text: unreadNotifs > 0 ? 'Inbox ($unreadNotifs)' : 'Inbox',
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _AcceptedFriendsTab(onRefresh: _refreshAll),
          _RequestsTab(
            onRefresh: _refreshAll,
            highlightRequestId: widget.highlightRequestId,
          ),
          _NotificationsTab(onRefresh: _refreshAll),
        ],
      ),
    );
  }
}

class _AcceptedFriendsTab extends ConsumerWidget {
  final VoidCallback onRefresh;

  const _AcceptedFriendsTab({required this.onRefresh});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final friendsAsync = ref.watch(friendsListProvider);

    return friendsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => _ErrorState(
        message: 'Could not load friends.',
        onRetry: onRefresh,
      ),
      data: (friends) {
        if (friends.isEmpty) {
          return _EmptyState(
            icon: Icons.people_outline_rounded,
            title: 'No friends yet',
            subtitle: 'Search by username to add your friends on Miee.',
            actionLabel: 'Add Friend',
            onAction: () => context.push('/friends/add'),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
          itemCount: friends.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (_, idx) {
            final f = friends[idx];
            return Card(
              elevation: 0,
              color: c.surfaceCard,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: c.borderSubtle),
              ),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                leading: ProfileAvatar(
                  imageUrl: f.avatarUrl,
                  fallbackInitials: f.displayName,
                  size: 44,
                ),
                title: Text(
                  f.displayName,
                  style: TextStyle(
                    color: c.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  f.username != null && f.username!.isNotEmpty
                      ? '@${f.username}'
                      : (f.shareListeningActivity
                          ? 'Sharing activity'
                          : 'Activity private'),
                  style: TextStyle(color: c.textSecondary, fontSize: 12.5),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: c.textSecondary,
                ),
                onTap: () => context.push(
                  '/friends/${f.friendId}',
                  extra: f,
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _RequestsTab extends ConsumerStatefulWidget {
  final VoidCallback onRefresh;
  final String? highlightRequestId;

  const _RequestsTab({
    required this.onRefresh,
    this.highlightRequestId,
  });

  @override
  ConsumerState<_RequestsTab> createState() => _RequestsTabState();
}

class _RequestsTabState extends ConsumerState<_RequestsTab> {
  final Set<String> _busyRequestIds = <String>{};

  Future<void> _respond(
    BuildContext context,
    String requestId,
    String action,
  ) async {
    if (!_busyRequestIds.add(requestId)) return;
    setState(() {});
    try {
      await ref.read(socialRepositoryProvider).respondFriendRequest(
            requestId: requestId,
            action: action,
          );
      widget.onRefresh();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busyRequestIds.remove(requestId);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final reqsAsync = ref.watch(friendRequestsProvider);
    final onRefresh = widget.onRefresh;
    final highlightId = widget.highlightRequestId;

    return reqsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, __) => _ErrorState(
        message: 'Could not load friend requests.',
        onRetry: onRefresh,
      ),
      data: (requests) {
        final incoming = requests.where((r) => r.isIncoming).toList();
        final outgoing = requests.where((r) => !r.isIncoming).toList();

        if (incoming.isEmpty && outgoing.isEmpty) {
          return const _EmptyState(
            icon: Icons.mark_email_read_outlined,
            title: 'No pending requests',
            subtitle: 'Incoming and outgoing friend requests appear here.',
          );
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
          children: [
            if (incoming.isNotEmpty) ...[
              Text(
                'Incoming',
                style: TextStyle(
                  color: c.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              ...incoming.map(
                (req) {
                  final isHighlighted =
                      highlightId != null && highlightId == req.id;
                  final isBusy = _busyRequestIds.contains(req.id);
                  return Card(
                    elevation: 0,
                    color: isHighlighted ? c.accentSubtleBg : c.surfaceCard,
                    margin: const EdgeInsets.only(bottom: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: isHighlighted ? c.accentCobalt : c.borderSubtle,
                        width: isHighlighted ? 1.5 : 1.0,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          ProfileAvatar(
                            imageUrl: req.otherAvatarUrl,
                            fallbackInitials: req.otherDisplayName,
                            size: 42,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  req.otherDisplayName,
                                  style: TextStyle(
                                    color: c.textPrimary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (req.otherUsername != null)
                                  Text(
                                    '@${req.otherUsername}',
                                    style: TextStyle(
                                      color: c.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: isBusy
                                ? null
                                : () => _respond(context, req.id, 'decline'),
                            child: Text(
                              'Decline',
                              style: TextStyle(color: c.textSecondary),
                            ),
                          ),
                          const SizedBox(width: 4),
                          ElevatedButton(
                            onPressed: isBusy
                                ? null
                                : () => _respond(context, req.id, 'accept'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: c.accentCobalt,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: const StadiumBorder(),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                            ),
                            child: const Text('Accept'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
            ],
            if (outgoing.isNotEmpty) ...[
              Text(
                'Sent',
                style: TextStyle(
                  color: c.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              ...outgoing.map(
                (req) => Card(
                  elevation: 0,
                  color: c.surfaceCard,
                  margin: const EdgeInsets.only(bottom: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: c.borderSubtle),
                  ),
                  child: ListTile(
                    leading: ProfileAvatar(
                      imageUrl: req.otherAvatarUrl,
                      fallbackInitials: req.otherDisplayName,
                      size: 40,
                    ),
                    title: Text(
                      req.otherDisplayName,
                      style: TextStyle(
                        color: c.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      'Pending · ${formatRelativeSocialTime(req.createdAt)}',
                      style: TextStyle(color: c.textSecondary, fontSize: 12),
                    ),
                    trailing: TextButton(
                      onPressed: _busyRequestIds.contains(req.id)
                          ? null
                          : () => _respond(context, req.id, 'cancel'),
                      child: const Text('Cancel'),
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _NotificationsTab extends ConsumerWidget {
  final VoidCallback onRefresh;

  const _NotificationsTab({required this.onRefresh});

  Future<void> _handleRoomInviteAccept(
    BuildContext context,
    WidgetRef ref,
    SocialNotificationItem item,
  ) async {
    try {
      final repo = ref.read(socialRepositoryProvider);
      final res = await repo.respondRoomInvitation(
        invitationId: item.entityId,
        action: 'accept',
      );
      await repo.markNotificationRead(item.id);
      final joinCode = res['join_code']?.toString();
      if (joinCode != null && joinCode.isNotEmpty) {
        await ref.read(roomControllerProvider.notifier).joinRoom(joinCode);
        final activeRoom = ref.read(roomControllerProvider).activeRoom;
        if (activeRoom != null && context.mounted) {
          await context.push('/rooms/active');
          return;
        }
      }
      onRefresh();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final notifsAsync = ref.watch(socialNotificationsProvider);

    return notifsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, __) => _ErrorState(
        message: 'Could not load notifications.',
        onRetry: onRefresh,
      ),
      data: (items) {
        if (items.isEmpty) {
          return const _EmptyState(
            icon: Icons.notifications_none_rounded,
            title: 'You’re all caught up',
            subtitle: 'Friend requests and room invites will show up here.',
          );
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
          children: [
            if (items.any((n) => !n.isRead))
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () async {
                    await ref
                        .read(socialRepositoryProvider)
                        .markAllNotificationsRead();
                    onRefresh();
                  },
                  child: const Text('Mark all read'),
                ),
              ),
            ...items.map((item) {
              final repo = ref.read(socialRepositoryProvider);
              return Card(
                elevation: 0,
                color: item.isRead
                    ? c.surfaceCard
                    : c.accentCobalt.withValues(alpha: 0.08),
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: item.isRead
                        ? c.borderSubtle
                        : c.accentCobalt.withValues(alpha: 0.35),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            item.eventType == 'room_invitation_received'
                                ? Icons.groups_rounded
                                : item.eventType == 'friend_request_accepted'
                                    ? Icons.check_circle_outline_rounded
                                    : Icons.person_add_alt_1_rounded,
                            size: 20,
                            color: c.accentCobalt,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.title,
                              style: TextStyle(
                                color: c.textPrimary,
                                fontWeight: item.isRead
                                    ? FontWeight.w500
                                    : FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                          Text(
                            formatRelativeSocialTime(item.createdAt),
                            style: TextStyle(
                              color: c.textSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                      if (item.body.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          item.body,
                          style: TextStyle(
                            color: c.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (item.eventType == 'friend_request_received') ...[
                            ElevatedButton(
                              onPressed: () async {
                                await repo.respondFriendRequest(
                                  requestId: item.entityId,
                                  action: 'accept',
                                );
                                await repo.markNotificationRead(item.id);
                                onRefresh();
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: c.accentCobalt,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: const StadiumBorder(),
                                visualDensity: VisualDensity.compact,
                              ),
                              child: const Text('Accept'),
                            ),
                            OutlinedButton(
                              onPressed: () async {
                                await repo.respondFriendRequest(
                                  requestId: item.entityId,
                                  action: 'decline',
                                );
                                await repo.markNotificationRead(item.id);
                                onRefresh();
                              },
                              style: OutlinedButton.styleFrom(
                                shape: const StadiumBorder(),
                                visualDensity: VisualDensity.compact,
                              ),
                              child: const Text('Decline'),
                            ),
                          ] else if (item.eventType ==
                              'friend_request_accepted') ...[
                            OutlinedButton(
                              onPressed: () async {
                                await repo.markNotificationRead(item.id);
                                onRefresh();
                                if (context.mounted) {
                                  await context.push('/friends/${item.actorId}');
                                }
                              },
                              style: OutlinedButton.styleFrom(
                                shape: const StadiumBorder(),
                                visualDensity: VisualDensity.compact,
                              ),
                              child: const Text('Open Profile'),
                            ),
                          ] else if (item.eventType ==
                              'room_invitation_received') ...[
                            ElevatedButton(
                              onPressed: () =>
                                  _handleRoomInviteAccept(context, ref, item),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: c.accentCobalt,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: const StadiumBorder(),
                                visualDensity: VisualDensity.compact,
                              ),
                              child: const Text('Join Room'),
                            ),
                            TextButton(
                              onPressed: () async {
                                await repo.respondRoomInvitation(
                                  invitationId: item.entityId,
                                  action: 'decline',
                                );
                                await repo.markNotificationRead(item.id);
                                onRefresh();
                              },
                              child: const Text('Dismiss'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        );
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: c.textSecondary.withValues(alpha: 0.6)),
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(
                color: c.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.textSecondary, fontSize: 13),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: onAction,
                style: ElevatedButton.styleFrom(
                  backgroundColor: c.accentCobalt,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: const StadiumBorder(),
                ),
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, style: TextStyle(color: c.textSecondary)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
