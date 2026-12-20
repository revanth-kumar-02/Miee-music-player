import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_colors.dart';
import '../../../shared/widgets/profile_avatar.dart';
import '../domain/social_models.dart';
import '../providers/social_providers.dart';

/// Debounced, paginated username discovery screen backed by `search_miee_users`.
/// Never exposes email addresses or private account details.
class AddFriendPage extends ConsumerStatefulWidget {
  const AddFriendPage({super.key});

  @override
  ConsumerState<AddFriendPage> createState() => _AddFriendPageState();
}

class _AddFriendPageState extends ConsumerState<AddFriendPage> {
  static const int _pageSize = 20;

  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  List<SocialUserResult> _results = [];
  bool _isLoading = false;
  bool _hasMore = false;
  String? _error;
  int _offset = 0;
  int _requestToken = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _results = [];
        _hasMore = false;
        _error = null;
        _isLoading = false;
        _offset = 0;
      });
      return;
    }

    _debounce = Timer(const Duration(milliseconds: 300), () {
      _runSearch(trimmed, reset: true);
    });
  }

  Future<void> _runSearch(String query, {required bool reset}) async {
    final token = ++_requestToken;
    final nextOffset = reset ? 0 : _offset;

    setState(() {
      _isLoading = true;
      _error = null;
      if (reset) _results = [];
    });

    try {
      final page = await ref.read(socialRepositoryProvider).searchUsers(
            query: query,
            limit: _pageSize,
            offset: nextOffset,
          );
      if (!mounted || token != _requestToken) return;
      setState(() {
        _results = reset ? page : [..._results, ...page];
        _offset = nextOffset + page.length;
        _hasMore = page.length == _pageSize;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _error = 'Search failed. Please try again.';
        _isLoading = false;
      });
    }
  }

  Future<void> _sendRequest(SocialUserResult user) async {
    try {
      final res =
          await ref.read(socialRepositoryProvider).sendFriendRequest(user.id);
      final status = res['status']?.toString();
      final reqId = res['request_id']?.toString();
      if (!mounted) return;
      setState(() {
        _results = _results.map((item) {
          if (item.id != user.id) return item;
          if (status == 'accepted' || status == 'already_friends') {
            return item.copyWith(
              relation: FriendshipRelation.accepted,
              clearRequestId: true,
            );
          }
          return item.copyWith(
            relation: FriendshipRelation.pendingOutgoing,
            requestId: reqId,
          );
        }).toList();
      });
      ref.invalidate(friendRequestsProvider);
      ref.invalidate(friendsListProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    }
  }

  Future<void> _acceptIncoming(SocialUserResult user) async {
    if (user.requestId == null) return;
    try {
      await ref.read(socialRepositoryProvider).respondFriendRequest(
            requestId: user.requestId!,
            action: 'accept',
          );
      if (!mounted) return;
      setState(() {
        _results = _results
            .map((item) => item.id == user.id
                ? item.copyWith(
                    relation: FriendshipRelation.accepted,
                    clearRequestId: true,
                  )
                : item)
            .toList();
      });
      ref.invalidate(friendRequestsProvider);
      ref.invalidate(friendsListProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return Scaffold(
      backgroundColor: c.backgroundPrimary,
      appBar: AppBar(
        backgroundColor: c.backgroundPrimary,
        elevation: 0,
        title: Text(
          'Add Friend',
          style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              controller: _searchController,
              autofocus: true,
              onChanged: _onQueryChanged,
              style: TextStyle(color: c.textPrimary),
              decoration: InputDecoration(
                hintText: 'Search by username or name…',
                hintStyle: TextStyle(color: c.textSecondary),
                prefixIcon: Icon(Icons.search_rounded, color: c.textSecondary),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          _onQueryChanged('');
                        },
                      )
                    : null,
                filled: true,
                fillColor: c.surfaceInput,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: c.borderSubtle),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: c.borderSubtle),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: c.accentCobalt, width: 1.5),
                ),
              ),
            ),
          ),
          Expanded(
            child: _buildBody(context),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = context.colors;

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: TextStyle(color: c.textSecondary)),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () =>
                  _runSearch(_searchController.text.trim(), reset: true),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    if (_searchController.text.trim().isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            'Search registered Miee users by username to send a friend request.',
            textAlign: TextAlign.center,
            style: TextStyle(color: c.textSecondary, fontSize: 13.5),
          ),
        ),
      );
    }

    if (_isLoading && _results.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_results.isEmpty) {
      return Center(
        child: Text(
          'No users found for "${_searchController.text.trim()}".',
          style: TextStyle(color: c.textSecondary),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
      itemCount: _results.length + (_hasMore ? 1 : 0),
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, idx) {
        if (idx == _results.length) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: OutlinedButton(
                onPressed: _isLoading
                    ? null
                    : () => _runSearch(
                          _searchController.text.trim(),
                          reset: false,
                        ),
                child: _isLoading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Load more'),
              ),
            ),
          );
        }

        final user = _results[idx];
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
              imageUrl: user.avatarUrl,
              fallbackInitials: user.displayName,
              size: 42,
            ),
            title: Text(
              user.displayName,
              style: TextStyle(
                color: c.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: user.username != null && user.username!.isNotEmpty
                ? Text(
                    '@${user.username}',
                    style: TextStyle(color: c.textSecondary, fontSize: 12.5),
                  )
                : null,
            trailing: _buildAction(context, user),
          ),
        );
      },
    );
  }

  Widget _buildAction(BuildContext context, SocialUserResult user) {
    final c = context.colors;
    switch (user.relation) {
      case FriendshipRelation.accepted:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: c.accentCobalt.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(
            'Friends',
            style: TextStyle(
              color: c.accentCobalt,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      case FriendshipRelation.pendingOutgoing:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: c.surfaceInput,
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(
            'Pending',
            style: TextStyle(
              color: c.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      case FriendshipRelation.pendingIncoming:
        return ElevatedButton(
          onPressed: () => _acceptIncoming(user),
          style: ElevatedButton.styleFrom(
            backgroundColor: c.accentCobalt,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: const StadiumBorder(),
            visualDensity: VisualDensity.compact,
          ),
          child: const Text('Accept'),
        );
      case FriendshipRelation.none:
        return ElevatedButton(
          onPressed: () => _sendRequest(user),
          style: ElevatedButton.styleFrom(
            backgroundColor: c.accentCobalt,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: const StadiumBorder(),
            visualDensity: VisualDensity.compact,
          ),
          child: const Text('Add Friend'),
        );
    }
  }
}
