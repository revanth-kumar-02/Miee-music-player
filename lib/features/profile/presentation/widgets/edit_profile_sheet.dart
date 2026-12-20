import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../shared/widgets/artist_avatar.dart';
import '../../../../shared/widgets/profile_avatar.dart';
import '../../../auth/providers/auth_providers.dart';
import '../../../onboarding/domain/artist_model.dart';
import '../../../onboarding/providers/onboarding_providers.dart';
import '../../data/profile_image_service.dart';
import '../../domain/profile_model.dart';
import '../../domain/user_profile.dart';
import '../profile_controller.dart';
import '../../providers/profile_providers.dart';

/// Opens the Miee Edit Profile modal bottom sheet matching the light-mode
/// reference design, backed by Riverpod, ProfileController, artistRepositoryProvider,
/// and Supabase user profile persistence.
Future<void> showMieeEditProfileSheet({
  required BuildContext context,
  required WidgetRef ref,
  required ProfileModel profile,
  required ProfileController notifier,
  required VoidCallback onEditPhoto,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss edit profile',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return _EditProfileSheetHost(
        profile: profile,
        notifier: notifier,
        onEditPhoto: () {
          Navigator.of(dialogContext).pop();
          onEditPhoto();
        },
      );
    },
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return Stack(
        children: [
          // Subtle dimmed & blurred background
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(dialogContext).pop(),
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: 6.0 * curved.value,
                  sigmaY: 6.0 * curved.value,
                ),
                child: Container(
                  color: Colors.black.withValues(alpha: 0.28 * curved.value),
                ),
              ),
            ),
          ),
          // Slide-up bottom sheet
          Align(
            alignment: Alignment.bottomCenter,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          ),
        ],
      );
    },
  );
}

class _EditProfileSheetHost extends ConsumerStatefulWidget {
  final ProfileModel profile;
  final ProfileController notifier;
  final VoidCallback onEditPhoto;

  const _EditProfileSheetHost({
    required this.profile,
    required this.notifier,
    required this.onEditPhoto,
  });

  @override
  ConsumerState<_EditProfileSheetHost> createState() =>
      _EditProfileSheetHostState();
}

class _EditProfileSheetHostState extends ConsumerState<_EditProfileSheetHost> {
  // Exact reference light-theme color specifications
  static const Color _sheetBg = Color(0xFFFFFFFF);
  static const Color _primaryText = Color(0xFF111827);
  static const Color _secondaryText = Color(0xFF687386);
  static const Color _labelText = Color(0xFF4B5563);
  static const Color _inputBg = Color(0xFFF0F1F4);
  static const Color _inputBorder = Color(0xFFD5D8E0);
  static const Color _selectedChipBg = Color(0xFFE1ECFF);
  static const Color _primaryCobalt = Color(0xFF2160E8);
  static const Color _unselectedChipBg = Color(0xFFFFFFFF);
  static const Color _handleColor = Color(0xFFC5C9D2);
  static const Color _closeBg = Color(0xFFF0F1F4);

  static const List<String> _presetGenres = <String>[
    'Acoustic',
    'Film Score',
    'Indie',
    'Pop',
    'Hip-Hop',
  ];

  late final TextEditingController _nameController;
  late final TextEditingController _usernameController;
  late final TextEditingController _artistSearchController;

  late final Set<String> _selectedGenres;
  late final List<String> _displayedGenres;
  late List<ArtistSummary> _selectedArtists;

  List<ArtistModel> _searchResults = const [];
  Timer? _searchDebounce;
  bool _isSearchingArtists = false;
  int _searchToken = 0;

  String? _nameError;
  bool _isSaving = false;
  double _dragOffset = 0.0;

  @override
  void initState() {
    super.initState();
    final p = widget.profile;

    _nameController = TextEditingController(text: p.displayName);
    final rawUsername = (p.username ?? '').trim();
    _usernameController = TextEditingController(
      text: rawUsername.startsWith('@')
          ? rawUsername.substring(1).trim()
          : rawUsername,
    );
    _artistSearchController = TextEditingController();

    // Parse actual saved genres strictly from profile data (never force defaults)
    final savedGenres = p.favoriteGenre
        .split(',')
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty && g.toLowerCase() != 'unknown')
        .toList();

    _selectedGenres = <String>{...savedGenres};
    _displayedGenres = <String>[
      ..._presetGenres,
      for (final g in savedGenres)
        if (!_presetGenres.any((pre) => pre.toLowerCase() == g.toLowerCase()))
          g,
    ];

    // Pre-populate actual saved favorite artists from userProfileNotifierProvider
    final existingUserProfile = ref.read(userProfileNotifierProvider).profile;
    _selectedArtists = existingUserProfile != null
        ? List<ArtistSummary>.from(existingUserProfile.selectedArtists)
        : <ArtistSummary>[];
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _nameController.dispose();
    _usernameController.dispose();
    _artistSearchController.dispose();
    super.dispose();
  }

  void _onArtistSearchChanged(String query) {
    _searchDebounce?.cancel();
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      _searchToken++;
      setState(() {
        _searchResults = const [];
        _isSearchingArtists = false;
      });
      return;
    }

    final token = ++_searchToken;
    setState(() => _isSearchingArtists = true);

    _searchDebounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final repo = ref.read(artistRepositoryProvider);
        final results = await repo.searchArtists(trimmed);
        if (!mounted || token != _searchToken) return;
        setState(() {
          _searchResults = results;
          _isSearchingArtists = false;
        });
      } catch (_) {
        if (!mounted || token != _searchToken) return;
        setState(() {
          _searchResults = const [];
          _isSearchingArtists = false;
        });
      }
    });
  }

  void _addArtist(ArtistModel artist) {
    final exists = _selectedArtists.any((a) => a.id == artist.id);
    if (exists) {
      _artistSearchController.clear();
      setState(() => _searchResults = const []);
      return;
    }
    if (_selectedArtists.length >= 5) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('You can select up to 5 favorite artists.'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    setState(() {
      _selectedArtists.add(artist.toSummary());
      _artistSearchController.clear();
      _searchResults = const [];
    });
  }

  void _removeArtist(ArtistSummary artist) {
    setState(() {
      _selectedArtists.removeWhere((a) => a.id == artist.id);
    });
  }

  void _toggleGenre(String genre) {
    setState(() {
      final existing = _selectedGenres.cast<String?>().firstWhere(
            (g) => g?.toLowerCase() == genre.toLowerCase(),
            orElse: () => null,
          );
      if (existing != null) {
        _selectedGenres.remove(existing);
      } else {
        _selectedGenres.add(genre);
      }
    });
  }

  Future<void> _saveChanges() async {
    final trimmedName = _nameController.text.trim();
    if (trimmedName.isEmpty) {
      setState(() => _nameError = 'Display name is required');
      return;
    }

    final rawUsername = _usernameController.text.trim();
    final cleanUsername = rawUsername.startsWith('@')
        ? rawUsername.substring(1).trim()
        : rawUsername;

    final genreString = _selectedGenres.isNotEmpty
        ? _selectedGenres.join(', ')
        : 'Unknown';
    final primaryArtist = _selectedArtists.isNotEmpty
        ? _selectedArtists.first.name
        : 'Unknown Artist';

    setState(() => _isSaving = true);

    try {
      // 1. Update local ProfileController
      await widget.notifier.updateProfile(
        displayName: trimmedName,
        username: cleanUsername.isEmpty ? null : cleanUsername,
        profilePicturePath: widget.profile.profilePicturePath,
        favoriteGenre: genreString,
        favoriteArtist: primaryArtist,
      );

      // 2. Persist favorite artists & displayName to existing UserProfile store
      final user = ref.read(currentAuthUserProvider);
      final existingUserProfile = ref.read(userProfileNotifierProvider).profile;

      if (existingUserProfile != null || _selectedArtists.isNotEmpty) {
        final updatedUserProfile = (existingUserProfile ??
                UserProfile.initial(
                  uid: user?.uid ?? 'guest',
                  email: user?.email ?? '',
                  displayName: trimmedName,
                ))
            .copyWith(
          displayName: trimmedName,
          selectedArtists: _selectedArtists,
          selectedArtistIds: _selectedArtists.map((a) => a.id).toList(),
        );

        if (user == null) {
          await ref
              .read(userProfileNotifierProvider.notifier)
              .saveGuestProfileLocally(updatedUserProfile);
        } else {
          final repo = ref.read(userProfileRepositoryProvider);
          await repo.saveUserProfile(updatedUserProfile);
          ref
              .read(userProfileNotifierProvider.notifier)
              .updateProfileLocally(updatedUserProfile);
        }
      }

      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text('Could not save profile: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  InputDecoration _inputDecoration({
    required String hint,
    required Widget prefixIcon,
    String? errorText,
  }) {
    return InputDecoration(
      hintText: hint,
      errorText: errorText,
      filled: true,
      fillColor: _inputBg,
      prefixIcon: prefixIcon,
      prefixIconConstraints: const BoxConstraints(minWidth: 46, minHeight: 46),
      hintStyle: const TextStyle(
        color: _secondaryText,
        fontSize: 15,
        fontWeight: FontWeight.w400,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _inputBorder, width: 1.0),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _inputBorder, width: 1.0),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _primaryCobalt, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFDC2626), width: 1.2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFDC2626), width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screenHeight = media.size.height;
    final screenWidth = media.size.width;
    final bottomInset = media.viewInsets.bottom;
    final safeBottom = media.padding.bottom;

    // Responsive avatar diameter matching ~175px on a 928px-wide canvas (~18.8%)
    final avatarSize = (screenWidth * 0.19).clamp(68.0, 92.0);
    final editBadgeSize = (avatarSize * 0.34).clamp(26.0, 32.0);

    // Resolve actual user avatar image
    final localProfile = ref.watch(profileProvider);
    final cloudProfile = ref.watch(currentUserProfileProvider);
    final authUser = ref.watch(currentAuthUserProvider);
    final isGuest = ref.watch(guestModeProvider) || authUser == null;
    final resolvedAvatarUrl = ProfileImageService.pickPreferredAvatarReference(
      isGuest: isGuest,
      cloudAvatarUrl: cloudProfile?.avatarUrl,
      localProfilePicturePath: localProfile.profilePicturePath,
      authPhotoUrl: authUser?.photoUrl,
    );

    final previewName = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : widget.profile.displayName;
    final rawPreviewUser = _usernameController.text.trim();
    final previewUser = rawPreviewUser.startsWith('@')
        ? rawPreviewUser.substring(1).trim()
        : rawPreviewUser;

    final maxSheetHeight = screenHeight * 0.90;
    final minSheetHeight = screenHeight * 0.85;

    return Material(
      color: Colors.transparent,
      child: Transform.translate(
        offset: Offset(0, _dragOffset),
        child: Container(
          constraints: BoxConstraints(
            minHeight: bottomInset > 0 ? 0 : minSheetHeight,
            maxHeight: (maxSheetHeight - bottomInset).clamp(
              320.0,
              maxSheetHeight,
            ),
          ),
          margin: EdgeInsets.only(bottom: bottomInset),
          decoration: const BoxDecoration(
            color: _sheetBg,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.max,
            children: [
              // Drag handle area (supports pull-down dismissal)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: (details) {
                  if (details.delta.dy > 0 || _dragOffset > 0) {
                    setState(() {
                      _dragOffset = (_dragOffset + details.delta.dy)
                          .clamp(0.0, 260.0);
                    });
                  }
                },
                onVerticalDragEnd: (details) {
                  if (_dragOffset > 100 ||
                      (details.primaryVelocity ?? 0) > 650) {
                    Navigator.of(context).pop();
                  } else {
                    setState(() => _dragOffset = 0.0);
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 8),
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: _handleColor,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                ),
              ),

              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 6, 18, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Edit profile',
                            style: TextStyle(
                              color: _primaryText,
                              fontSize: 25,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.5,
                              height: 1.15,
                            ),
                          ),
                          SizedBox(height: 5),
                          Text(
                            'Personalize your Miee listener identity',
                            style: TextStyle(
                              color: _secondaryText,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Semantics(
                      button: true,
                      label: 'Close',
                      child: InkWell(
                        onTap: () => Navigator.of(context).pop(),
                        customBorder: const CircleBorder(),
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: const BoxDecoration(
                            color: _closeBg,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: _labelText,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              // Scrollable body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Profile Identity Row (Avatar + overlapping cobalt edit button + name/@handle)
                      Row(
                        children: [
                          SizedBox(
                            width: avatarSize + 4,
                            height: avatarSize + 4,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                ProfileAvatar(
                                  imageUrl: resolvedAvatarUrl,
                                  fallbackInitials: previewName,
                                  size: avatarSize,
                                ),
                                Positioned(
                                  right: 0,
                                  bottom: 0,
                                  child: Semantics(
                                    button: true,
                                    label: 'Change profile photo',
                                    child: GestureDetector(
                                      onTap: widget.onEditPhoto,
                                      child: Container(
                                        width: editBadgeSize,
                                        height: editBadgeSize,
                                        decoration: BoxDecoration(
                                          color: _primaryCobalt,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: _sheetBg,
                                            width: 2.5,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.edit_rounded,
                                          color: Colors.white,
                                          size: 14,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 18),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  previewName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: _primaryText,
                                    fontSize: 21,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  previewUser.isNotEmpty
                                      ? '@$previewUser'
                                      : 'Add a username',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: _secondaryText,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 22),

                      // Display name field
                      const Text(
                        'Display name',
                        style: TextStyle(
                          color: _labelText,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 7),
                      TextField(
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        style: const TextStyle(
                          color: _primaryText,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                        ),
                        onChanged: (_) {
                          setState(() {
                            if (_nameError != null &&
                                _nameController.text.trim().isNotEmpty) {
                              _nameError = null;
                            }
                          });
                        },
                        decoration: _inputDecoration(
                          hint: 'Enter your display name',
                          errorText: _nameError,
                          prefixIcon: const Icon(
                            Icons.person_outline_rounded,
                            size: 20,
                            color: _secondaryText,
                          ),
                        ),
                      ),

                      const SizedBox(height: 16),

                      // Username field
                      const Text(
                        'Username',
                        style: TextStyle(
                          color: _labelText,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 7),
                      TextField(
                        controller: _usernameController,
                        autocorrect: false,
                        style: const TextStyle(
                          color: _primaryText,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                        ),
                        onChanged: (_) => setState(() {}),
                        decoration: _inputDecoration(
                          hint: 'username',
                          prefixIcon: const Center(
                            widthFactor: 1,
                            child: Text(
                              '@',
                              style: TextStyle(
                                color: _secondaryText,
                                fontSize: 18,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(height: 22),

                      // Favorite genres header
                      const Row(
                        children: [
                          Icon(
                            Icons.music_note_outlined,
                            size: 20,
                            color: _labelText,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Favorite genres',
                              style: TextStyle(
                                color: _primaryText,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            'Select one or more',
                            style: TextStyle(
                              color: _secondaryText,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 12),

                      // Genre chips
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: _displayedGenres.map((genre) {
                          final isSelected = _selectedGenres.any(
                            (g) => g.toLowerCase() == genre.toLowerCase(),
                          );
                          return InkWell(
                            onTap: () => _toggleGenre(genre),
                            borderRadius: BorderRadius.circular(99),
                            child: Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: isSelected ? 14 : 18,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? _selectedChipBg
                                    : _unselectedChipBg,
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(
                                  color: isSelected
                                      ? const Color(0xFFCEDFFF)
                                      : _inputBorder,
                                  width: 1.0,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (isSelected) ...[
                                    const Icon(
                                      Icons.check_rounded,
                                      size: 16,
                                      color: _primaryCobalt,
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Text(
                                    genre,
                                    style: TextStyle(
                                      color: isSelected
                                          ? _primaryCobalt
                                          : _primaryText,
                                      fontSize: 14,
                                      fontWeight: isSelected
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),

                      const SizedBox(height: 24),

                      // Favorite artists header
                      const Row(
                        children: [
                          Icon(
                            Icons.groups_outlined,
                            size: 20,
                            color: _labelText,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Favorite artists',
                              style: TextStyle(
                                color: _primaryText,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            'Add the artists you love',
                            style: TextStyle(
                              color: _secondaryText,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 12),

                      // Artist search field
                      TextField(
                        controller: _artistSearchController,
                        onChanged: _onArtistSearchChanged,
                        style: const TextStyle(
                          color: _primaryText,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                        decoration: _inputDecoration(
                          hint: 'Search artists...',
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 21,
                            color: _secondaryText,
                          ),
                        ).copyWith(
                          suffixIcon: _isSearchingArtists
                              ? const Padding(
                                  padding: EdgeInsets.all(14),
                                  child: SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: _primaryCobalt,
                                    ),
                                  ),
                                )
                              : (_artistSearchController.text.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                        color: _secondaryText,
                                      ),
                                      onPressed: () {
                                        _artistSearchController.clear();
                                        _onArtistSearchChanged('');
                                      },
                                    )
                                  : null),
                        ),
                      ),

                      // Live artist search results
                      if (_searchResults.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Container(
                          constraints: const BoxConstraints(maxHeight: 190),
                          decoration: BoxDecoration(
                            color: _sheetBg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: _inputBorder),
                          ),
                          child: ListView.separated(
                            shrinkWrap: true,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            itemCount: _searchResults.take(8).length,
                            separatorBuilder: (_, __) => const Divider(
                              height: 1,
                              color: Color(0xFFECEEF2),
                            ),
                            itemBuilder: (_, idx) {
                              final artist = _searchResults[idx];
                              final alreadyAdded = _selectedArtists
                                  .any((a) => a.id == artist.id);
                              return ListTile(
                                dense: true,
                                leading: ArtistAvatar(
                                  name: artist.name,
                                  imageUrl: artist.imageUrl,
                                  radius: 17,
                                ),
                                title: Text(
                                  artist.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: _primaryText,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                trailing: Icon(
                                  alreadyAdded
                                      ? Icons.check_circle_rounded
                                      : Icons.add_circle_outline_rounded,
                                  size: 20,
                                  color: alreadyAdded
                                      ? _primaryCobalt
                                      : _secondaryText,
                                ),
                                onTap: () => _addArtist(artist),
                              );
                            },
                          ),
                        ),
                      ],

                      // Selected artist chips
                      if (_selectedArtists.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: _selectedArtists.map((artist) {
                            return Container(
                              padding: const EdgeInsets.fromLTRB(5, 4, 10, 4),
                              decoration: BoxDecoration(
                                color: _unselectedChipBg,
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(
                                  color: _inputBorder,
                                  width: 1.0,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ArtistAvatar(
                                    name: artist.name,
                                    imageUrl: artist.imageUrl,
                                    radius: 14,
                                  ),
                                  const SizedBox(width: 8),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 160,
                                    ),
                                    child: Text(
                                      artist.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: _primaryText,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  InkWell(
                                    onTap: () => _removeArtist(artist),
                                    customBorder: const CircleBorder(),
                                    child: const Padding(
                                      padding: EdgeInsets.all(2),
                                      child: Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                        color: _secondaryText,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ],

                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),

              // Pinned Save Changes Button
              Padding(
                padding: EdgeInsets.fromLTRB(
                  22,
                  10,
                  22,
                  (safeBottom > 0 ? safeBottom : 14) + 6,
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: _isSaving ? null : _saveChanges,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _primaryCobalt,
                      disabledBackgroundColor:
                          _primaryCobalt.withValues(alpha: 0.6),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Colors.white,
                            ),
                          )
                        : const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.check_rounded, size: 21),
                              SizedBox(width: 8),
                              Text(
                                'Save Changes',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.1,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
