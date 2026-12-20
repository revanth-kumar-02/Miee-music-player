import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../shared/widgets/profile_avatar.dart';
import '../../providers/social_providers.dart';

/// Host-only modal sheet allowing a room host to invite accepted friends.
class InviteFriendsSheet extends ConsumerStatefulWidget {
  final String roomId;
  final String roomName;

  const InviteFriendsSheet({
    super.key,
    required this.roomId,
    required this.roomName,
  });

  static Future<void> show(
    BuildContext context, {
    required String roomId,
    required String roomName,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => InviteFriendsSheet(roomId: roomId, roomName: roomName),
    );
  }

  @override
  ConsumerState<InviteFriendsSheet> createState() => _InviteFriendsSheetState();
}

class _InviteFriendsSheetState extends ConsumerState<InviteFriendsSheet> {
  final Set<String> _selectedIds = <String>{};
  bool _isSending = false;

  Future<void> _sendInvites() async {
    if (_selectedIds.isEmpty || _isSending) return;
    setState(() => _isSending = true);
    final repo = ref.read(socialRepositoryProvider);
    int sent = 0;
    String? lastError;

    for (final friendId in _selectedIds) {
      try {
        await repo.sendRoomInvitation(
          roomId: widget.roomId,
          recipientId: friendId,
        );
        sent++;
      } catch (e) {
        lastError = e.toString();
      }
    }

    if (!mounted) return;
    setState(() => _isSending = false);
    Navigator.of(context).pop();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          sent > 0
              ? 'Invited $sent friend${sent == 1 ? '' : 's'} to ${widget.roomName}'
              : (lastError ?? 'Could not send invitations.'),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final friendsAsync = ref.watch(friendsListProvider);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.72,
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      decoration: BoxDecoration(
        color: c.surfaceElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: c.textSecondary.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Invite Friends',
            style: TextStyle(
              color: c.textPrimary,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Select accepted friends to invite into "${widget.roomName}".',
            style: TextStyle(color: c.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 14),
          Flexible(
            child: friendsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, __) => Center(
                child: Text(
                  'Could not load friends.',
                  style: TextStyle(color: c.textSecondary),
                ),
              ),
              data: (friends) {
                if (friends.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'No accepted friends yet. Add friends from Profile first.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: c.textSecondary),
                      ),
                    ),
                  );
                }

                return ListView.builder(
                  shrinkWrap: true,
                  itemCount: friends.length,
                  itemBuilder: (_, idx) {
                    final f = friends[idx];
                    final selected = _selectedIds.contains(f.friendId);
                    return CheckboxListTile(
                      value: selected,
                      activeColor: c.accentCobalt,
                      onChanged: (v) {
                        setState(() {
                          if (v == true) {
                            _selectedIds.add(f.friendId);
                          } else {
                            _selectedIds.remove(f.friendId);
                          }
                        });
                      },
                      secondary: ProfileAvatar(
                        imageUrl: f.avatarUrl,
                        fallbackInitials: f.displayName,
                        size: 38,
                      ),
                      title: Text(
                        f.displayName,
                        style: TextStyle(
                          color: c.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: f.username != null && f.username!.isNotEmpty
                          ? Text(
                              '@${f.username}',
                              style: TextStyle(color: c.textSecondary),
                            )
                          : null,
                    );
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed:
                  (_selectedIds.isEmpty || _isSending) ? null : _sendInvites,
              style: ElevatedButton.styleFrom(
                backgroundColor: c.accentCobalt,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: const StadiumBorder(),
              ),
              child: _isSending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      _selectedIds.isEmpty
                          ? 'Select friends to invite'
                          : 'Send ${_selectedIds.length} invite${_selectedIds.length == 1 ? '' : 's'}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
