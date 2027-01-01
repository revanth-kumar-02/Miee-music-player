import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/sync/supabase_config.dart';
import '../../features/auth/domain/auth_redirect_config.dart';
import '../../features/auth/presentation/login_page.dart';
import '../../features/auth/presentation/register_page.dart';
import '../../features/auth/presentation/reset_password_page.dart';
import '../../features/auth/presentation/verify_email_page.dart';
import '../../features/auth/providers/auth_providers.dart';
import '../../features/onboarding/presentation/artist_selection_page.dart';
import '../../features/profile/providers/profile_providers.dart';
import '../../features/splash/presentation/splash_page.dart';
import '../../features/welcome/presentation/welcome_page.dart';
import '../../features/home/presentation/home_page.dart';
import '../../features/search/presentation/search_page.dart';
import '../../features/recommendations/domain/discover_category.dart';
import '../../features/recommendations/presentation/discover_feed_page.dart';
import '../../features/player/presentation/player_page.dart';
import '../../features/lyrics/presentation/immersive_lyrics_page.dart';
import '../../features/queue/presentation/queue_page.dart';
import '../../features/settings/presentation/settings_page.dart';
import '../../features/settings/presentation/favourite_artists_page.dart';
import '../../features/about/presentation/miee_dedication_page.dart';
import '../../features/playlists/presentation/playlist_detail_page.dart';
import '../../features/playlists/presentation/online_playlist_detail_page.dart';
import '../../features/search/domain/online_playlist.dart';
import '../../features/playlists/presentation/playlists_page.dart';
import '../../features/playlists/presentation/local_songs_page.dart';
import '../../features/playlists/presentation/liked_songs_page.dart';
import '../../features/profile/presentation/profile_page.dart';
import '../../features/social/domain/social_models.dart';
import '../../features/social/presentation/add_friend_page.dart';
import '../../features/social/presentation/friend_profile_page.dart';
import '../../features/social/presentation/friends_page.dart';
import '../../features/library/presentation/albums_page.dart';
import '../../features/library/presentation/album_detail_page.dart';
import '../../features/library/presentation/artists_page.dart';
import '../../features/library/presentation/artist_detail_page.dart';
import '../../features/library/presentation/genres_page.dart';
import '../../features/library/presentation/genre_detail_page.dart';
import '../../features/rooms/presentation/room_landing_page.dart';
import '../../features/rooms/presentation/create_room_page.dart';
import '../../features/rooms/presentation/join_room_page.dart';
import '../../features/rooms/presentation/active_room_page.dart';
import '../../features/wrapped/presentation/wrapped_story_page.dart';
import '../../features/wrapped/providers/wrapped_providers.dart';
import '../../features/desktop/presentation/desktop_shell.dart';
import '../../features/desktop/presentation/views/desktop_session_history_view.dart';
import '../../features/desktop/presentation/views/desktop_settings_view.dart';
import '../../features/desktop/presentation/views/studio_now_spinning_view.dart';
import '../../features/legal/presentation/legal_document_page.dart';
import '../../shared/widgets/main_app_shell.dart';

bool _isDesktopShellTarget(BuildContext context) {
  final isNativeDesktop = !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);
  if (isNativeDesktop) return true;
  if (!kIsWeb) return false;
  return (MediaQuery.maybeSizeOf(context)?.width ?? 0) >= 960;
}

/// Listens to authentication and profile state to trigger router re-evaluation.
class AppRouterNotifier extends ChangeNotifier {
  final Ref _ref;

  AppRouterNotifier(this._ref) {
    _ref.listen(authStateChangesProvider, (_, __) => notifyListeners());
    _ref.listen(currentAuthUserProvider, (_, __) => notifyListeners());
    _ref.listen(userProfileNotifierProvider, (_, __) => notifyListeners());
    _ref.listen(guestModeProvider, (_, __) => notifyListeners());
    _ref.listen(passwordRecoveryProvider, (_, __) => notifyListeners());
    _ref.listen(emailVerificationProvider, (_, __) => notifyListeners());
  }

  String? redirect(BuildContext context, GoRouterState state) {
    final location = state.matchedLocation;
    final incomingUri = state.uri;
    final isGoingToSplash = location == '/';
    final isGoingToWelcome = location == '/welcome';
    final isGoingToLogin = location == '/login';
    final isGoingToRegister = location == '/register';
    final isGoingToResetPassword = location == '/reset-password';
    final isGoingToVerifyEmail = location == '/verify-email';
    final isGoingToOnboarding = location == '/onboarding';

    // 0. Distinguish password recovery vs email verification deep links strictly
    // (supports both cold-start and foreground callbacks).
    final deepLinkKind = AuthRedirectConfig.classifyAuthDeepLink(incomingUri);
    if (deepLinkKind == AuthDeepLinkKind.passwordRecovery) {
      _ref
          .read(passwordRecoveryProvider.notifier)
          .handleIncomingRecoveryUri(incomingUri);
      return '/reset-password';
    }
    if (deepLinkKind == AuthDeepLinkKind.emailVerification) {
      _ref
          .read(emailVerificationProvider.notifier)
          .handleIncomingVerificationUri(incomingUri);
      return '/verify-email';
    }

    // 0b. Keep users inside /reset-password whenever recovery flow is active
    // so authenticated routes are never exposed before recovery finishes.
    final recoveryState = _ref.read(passwordRecoveryProvider);
    if (recoveryState.isFlowActive) {
      return isGoingToResetPassword ? null : '/reset-password';
    }

    // 0c. Keep users inside /verify-email while verification flow is active.
    final verifyState = _ref.read(emailVerificationProvider);
    if (verifyState.isFlowActive && !verifyState.isVerified) {
      return isGoingToVerifyEmail ? null : '/verify-email';
    }

    // 1. Allow splash screen to execute its entry branding
    if (isGoingToSplash) return null;

    // 2. Allow guest mode access (guests can also navigate to /login or /register)
    final isGuest = _ref.read(guestModeProvider);
    if (isGuest) {
      return isGoingToResetPassword ? '/login' : null;
    }

    final authUser = _ref.read(currentAuthUserProvider);

    // 3. Unauthenticated user: restrict access to /login and /register
    // If Supabase is not configured, allow guest access to all music features
    if (authUser == null) {
      if (!SupabaseConfig.hasActiveSupabase) {
        return isGoingToResetPassword ? '/login' : null;
      }
      if (isGoingToResetPassword) {
        return '/login';
      }
      if (isGoingToWelcome ||
          isGoingToLogin ||
          isGoingToRegister ||
          isGoingToOnboarding) {
        return null;
      }
      return '/login';
    }

    // 4. Authenticated user hitting /reset-password without active recovery state
    if (isGoingToResetPassword) {
      return '/home';
    }

    // 3. Authenticated user: verify onboarding status
    final profileState = _ref.read(userProfileNotifierProvider);

    // If profile is still loading from database/cache, do not redirect prematurely
    if (profileState.isLoading && profileState.profile == null) {
      return null;
    }

    final profile = profileState.profile;
    final isOnboardingCompleted = profile?.onboardingCompleted ?? false;

    // Incomplete onboarding: must complete artist selection before entering Home
    if (!isOnboardingCompleted) {
      if (isGoingToOnboarding) return null;
      return '/onboarding';
    }

    // Completed onboarding: prevent navigating back to login, register, onboarding, or splash
    if (isGoingToWelcome ||
        isGoingToLogin ||
        isGoingToRegister ||
        isGoingToOnboarding) {
      return '/home';
    }

    // Allow normal destination inside the app
    return null;
  }
}

final GlobalKey<NavigatorState> rootNavigatorKey =
    GlobalKey<NavigatorState>(debugLabel: 'root');
final GlobalKey<NavigatorState> shellNavigatorKey =
    GlobalKey<NavigatorState>(debugLabel: 'shell');

final appRouterNotifierProvider = Provider<AppRouterNotifier>((ref) {
  return AppRouterNotifier(ref);
});

final appRouterProvider = Provider<GoRouter>((ref) {
  final notifier = ref.watch(appRouterNotifierProvider);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    refreshListenable: notifier,
    redirect: notifier.redirect,
    routes: [
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '/',
        builder: (context, state) => const SplashPage(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '/welcome',
        builder: (context, state) => const WelcomePage(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '/login',
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: const LoginPage(),
          transitionDuration: const Duration(milliseconds: 380),
          reverseTransitionDuration: const Duration(milliseconds: 280),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0.0, 0.035),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              ),
            );
          },
        ),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '/register',
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: const RegisterPage(),
          transitionDuration: const Duration(milliseconds: 420),
          reverseTransitionDuration: const Duration(milliseconds: 300),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0.0, 0.04),
                  end: Offset.zero,
                ).animate(curved),
                child: ScaleTransition(
                  scale: Tween<double>(
                    begin: 0.985,
                    end: 1.0,
                  ).animate(curved),
                  child: child,
                ),
              ),
            );
          },
        ),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '/onboarding',
        builder: (context, state) => const ArtistSelectionPage(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '/reset-password',
        builder: (context, state) => const ResetPasswordPage(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '/verify-email',
        builder: (context, state) => const VerifyEmailPage(),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '/player',
        redirect: (context, state) =>
            _isDesktopShellTarget(context) ? '/now-playing' : null,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: const PlayerPage(),
          transitionDuration: const Duration(milliseconds: 400),
          reverseTransitionDuration: const Duration(milliseconds: 350),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return SlideTransition(
              position: animation.drive(
                Tween<Offset>(
                  begin: const Offset(0.0, 1.0),
                  end: Offset.zero,
                ).chain(CurveTween(curve: Curves.easeOutCubic)),
              ),
              child: child,
            );
          },
        ),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '/lyrics',
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: const ImmersiveLyricsPage(),
          transitionDuration: const Duration(milliseconds: 300),
          reverseTransitionDuration: const Duration(milliseconds: 250),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(
              opacity: CurvedAnimation(
                parent: animation,
                curve: Curves.easeOutCubic,
              ),
              child: child,
            );
          },
        ),
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '/queue',
        redirect: (context, state) =>
            _isDesktopShellTarget(context) ? '/now-playing' : null,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: const QueuePage(),
          transitionDuration: const Duration(milliseconds: 350),
          reverseTransitionDuration: const Duration(milliseconds: 300),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return SlideTransition(
              position: animation.drive(
                Tween<Offset>(
                  begin: const Offset(1.0, 0.0),
                  end: Offset.zero,
                ).chain(CurveTween(curve: Curves.easeOutCubic)),
              ),
              child: child,
            );
          },
        ),
      ),
      ShellRoute(
        navigatorKey: shellNavigatorKey,
        builder: (context, state, child) {
          if (_isDesktopShellTarget(context)) {
            return DesktopShell(
              currentPath: state.uri.path,
              child: child,
            );
          }
          final path = state.uri.path;
          if (path == '/favourite-artists' ||
              path == '/about-miee' ||
              path == '/legal') {
            return child;
          }
          return MainAppShell(child: child);
        },
        routes: [
          GoRoute(
            path: '/home',
            builder: (context, state) => const HomePage(),
          ),
          GoRoute(
            path: '/search',
            builder: (context, state) => const SearchPage(),
          ),
          GoRoute(
            path: '/discover/:category',
            builder: (context, state) {
              final id = state.pathParameters['category'] ?? 'charts';
              return DiscoverFeedPage(
                category: DiscoverCategory.fromId(id),
              );
            },
          ),
          GoRoute(
            path: '/playlists',
            pageBuilder: (context, state) => CustomTransitionPage<void>(
              key: state.pageKey,
              child: const PlaylistsPage(),
              transitionDuration: const Duration(milliseconds: 350),
              reverseTransitionDuration: const Duration(milliseconds: 300),
              transitionsBuilder:
                  (context, animation, secondaryAnimation, child) {
                return SlideTransition(
                  position: animation.drive(
                    Tween<Offset>(
                      begin: const Offset(1.0, 0.0),
                      end: Offset.zero,
                    ).chain(CurveTween(curve: Curves.easeOutCubic)),
                  ),
                  child: child,
                );
              },
            ),
          ),
          GoRoute(
            path: '/local-songs',
            redirect: (context, state) {
              if (kIsWeb) return '/playlists';
              return null;
            },
            pageBuilder: (context, state) => CustomTransitionPage<void>(
              key: state.pageKey,
              child: const LocalSongsPage(),
              transitionDuration: const Duration(milliseconds: 350),
              reverseTransitionDuration: const Duration(milliseconds: 300),
              transitionsBuilder:
                  (context, animation, secondaryAnimation, child) {
                return SlideTransition(
                  position: animation.drive(
                    Tween<Offset>(
                      begin: const Offset(1.0, 0.0),
                      end: Offset.zero,
                    ).chain(CurveTween(curve: Curves.easeOutCubic)),
                  ),
                  child: child,
                );
              },
            ),
          ),
          GoRoute(
            path: '/liked-songs',
            pageBuilder: (context, state) => CustomTransitionPage<void>(
              key: state.pageKey,
              child: const LikedSongsPage(),
              transitionDuration: const Duration(milliseconds: 350),
              reverseTransitionDuration: const Duration(milliseconds: 300),
              transitionsBuilder:
                  (context, animation, secondaryAnimation, child) {
                return SlideTransition(
                  position: animation.drive(
                    Tween<Offset>(
                      begin: const Offset(1.0, 0.0),
                      end: Offset.zero,
                    ).chain(CurveTween(curve: Curves.easeOutCubic)),
                  ),
                  child: child,
                );
              },
            ),
          ),
          GoRoute(
            path: '/playlist/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              return CustomTransitionPage<void>(
                key: state.pageKey,
                child: PlaylistDetailPage(playlistId: id),
                transitionDuration: const Duration(milliseconds: 350),
                reverseTransitionDuration: const Duration(milliseconds: 300),
                transitionsBuilder:
                    (context, animation, secondaryAnimation, child) {
                  return SlideTransition(
                    position: animation.drive(
                      Tween<Offset>(
                        begin: const Offset(1.0, 0.0),
                        end: Offset.zero,
                      ).chain(CurveTween(curve: Curves.easeOutCubic)),
                    ),
                    child: child,
                  );
                },
              );
            },
          ),
          GoRoute(
            path: '/online-playlist/:id',
            pageBuilder: (context, state) {
              final id = state.pathParameters['id']!;
              final playlist = state.extra as OnlinePlaylist?;
              return CustomTransitionPage<void>(
                key: state.pageKey,
                child: OnlinePlaylistDetailPage(
                  playlistId: id,
                  initialPlaylist: playlist,
                ),
                transitionDuration: const Duration(milliseconds: 350),
                reverseTransitionDuration: const Duration(milliseconds: 300),
                transitionsBuilder:
                    (context, animation, secondaryAnimation, child) {
                  return SlideTransition(
                    position: animation.drive(
                      Tween<Offset>(
                        begin: const Offset(1.0, 0.0),
                        end: Offset.zero,
                      ).chain(CurveTween(curve: Curves.easeOutCubic)),
                    ),
                    child: child,
                  );
                },
              );
            },
          ),
          GoRoute(
            path: '/profile',
            pageBuilder: (context, state) => CustomTransitionPage<void>(
              key: state.pageKey,
              child: const ProfilePage(),
              transitionDuration: const Duration(milliseconds: 350),
              reverseTransitionDuration: const Duration(milliseconds: 300),
              transitionsBuilder:
                  (context, animation, secondaryAnimation, child) {
                return SlideTransition(
                  position: animation.drive(
                    Tween<Offset>(
                      begin: const Offset(1.0, 0.0),
                      end: Offset.zero,
                    ).chain(CurveTween(curve: Curves.easeOutCubic)),
                  ),
                  child: child,
                );
              },
            ),
          ),
          GoRoute(
            path: '/albums',
            builder: (context, state) => const AlbumsPage(),
          ),
          GoRoute(
            path: '/album/:id',
            builder: (context, state) {
              final id = state.pathParameters['id']!;
              return AlbumDetailPage(albumId: id);
            },
          ),
          GoRoute(
            path: '/artists',
            builder: (context, state) => const ArtistsPage(),
          ),
          GoRoute(
            path: '/artist/:id',
            builder: (context, state) {
              final id = state.pathParameters['id']!;
              return ArtistDetailPage(
                artistId: id,
                initialArtist: state.extra,
              );
            },
          ),
          GoRoute(
            path: '/genres',
            builder: (context, state) => const GenresPage(),
          ),
          GoRoute(
            path: '/genre/:id',
            builder: (context, state) {
              final id = state.pathParameters['id']!;
              return GenreDetailPage(genreId: id);
            },
          ),
          GoRoute(
            path: '/friends',
            builder: (context, state) {
              final tab =
                  int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
              final highlightRequestId = state.uri.queryParameters['requestId'];
              return FriendsPage(
                initialTabIndex: tab,
                highlightRequestId: highlightRequestId,
              );
            },
          ),
          GoRoute(
            path: '/friends/add',
            builder: (context, state) => const AddFriendPage(),
          ),
          GoRoute(
            path: '/friends/:id',
            builder: (context, state) {
              final id = state.pathParameters['id']!;
              final extra = state.extra;
              return FriendProfilePage(
                friendId: id,
                initialFriend: extra is FriendSummary ? extra : null,
              );
            },
          ),
          GoRoute(
            path: '/rooms',
            builder: (context, state) => const RoomLandingPage(),
          ),
          GoRoute(
            path: '/rooms/create',
            builder: (context, state) => const CreateRoomPage(),
          ),
          GoRoute(
            path: '/rooms/join',
            builder: (context, state) => const JoinRoomPage(),
          ),
          GoRoute(
            path: '/rooms/active',
            builder: (context, state) => const ActiveRoomPage(),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) {
              if (_isDesktopShellTarget(context)) {
                return NoTransitionPage<void>(
                  key: state.pageKey,
                  child: Builder(
                    builder: (ctx) => DesktopSettingsView(
                      onOpenCatalog: () => ctx.go('/home'),
                    ),
                  ),
                );
              }
              return CustomTransitionPage<void>(
                key: state.pageKey,
                child: const SettingsPage(),
                transitionDuration: const Duration(milliseconds: 350),
                reverseTransitionDuration: const Duration(milliseconds: 300),
                transitionsBuilder:
                    (context, animation, secondaryAnimation, child) {
                  return SlideTransition(
                    position: animation.drive(
                      Tween<Offset>(
                        begin: const Offset(1.0, 0.0),
                        end: Offset.zero,
                      ).chain(CurveTween(curve: Curves.easeOutCubic)),
                    ),
                    child: child,
                  );
                },
              );
            },
          ),
          GoRoute(
            path: '/favourite-artists',
            pageBuilder: (context, state) {
              if (_isDesktopShellTarget(context)) {
                return NoTransitionPage<void>(
                  key: state.pageKey,
                  child: const FavouriteArtistsPage(),
                );
              }
              return CustomTransitionPage<void>(
                key: state.pageKey,
                child: const FavouriteArtistsPage(),
                transitionDuration: const Duration(milliseconds: 350),
                reverseTransitionDuration: const Duration(milliseconds: 300),
                transitionsBuilder:
                    (context, animation, secondaryAnimation, child) {
                  return SlideTransition(
                    position: animation.drive(
                      Tween<Offset>(
                        begin: const Offset(1.0, 0.0),
                        end: Offset.zero,
                      ).chain(CurveTween(curve: Curves.easeOutCubic)),
                    ),
                    child: child,
                  );
                },
              );
            },
          ),
          GoRoute(
            path: '/about-miee',
            pageBuilder: (context, state) {
              if (_isDesktopShellTarget(context)) {
                return NoTransitionPage<void>(
                  key: state.pageKey,
                  child: const MieeDedicationPage(),
                );
              }
              return CustomTransitionPage<void>(
                key: state.pageKey,
                child: const MieeDedicationPage(),
                transitionDuration: const Duration(milliseconds: 350),
                reverseTransitionDuration: const Duration(milliseconds: 300),
                transitionsBuilder:
                    (context, animation, secondaryAnimation, child) {
                  return SlideTransition(
                    position: animation.drive(
                      Tween<Offset>(
                        begin: const Offset(1.0, 0.0),
                        end: Offset.zero,
                      ).chain(CurveTween(curve: Curves.easeOutCubic)),
                    ),
                    child: child,
                  );
                },
              );
            },
          ),
          GoRoute(
            path: '/legal',
            pageBuilder: (context, state) {
              final extraTab =
                  state.extra is LegalTab ? state.extra as LegalTab : null;
              final queryTab = switch (state.uri.queryParameters['tab']) {
                'terms' => LegalTab.termsOfService,
                'licenses' => LegalTab.licenses,
                'about' => LegalTab.about,
                'privacy' => LegalTab.privacyPolicy,
                _ => null,
              };
              final initialTab = extraTab ?? queryTab ?? LegalTab.privacyPolicy;
              final page = LegalDocumentPage(initialTab: initialTab);
              if (_isDesktopShellTarget(context)) {
                return NoTransitionPage<void>(
                  key: state.pageKey,
                  child: page,
                );
              }
              return CustomTransitionPage<void>(
                key: state.pageKey,
                child: page,
                transitionDuration: const Duration(milliseconds: 350),
                reverseTransitionDuration: const Duration(milliseconds: 300),
                transitionsBuilder:
                    (context, animation, secondaryAnimation, child) {
                  return SlideTransition(
                    position: animation.drive(
                      Tween<Offset>(
                        begin: const Offset(1.0, 0.0),
                        end: Offset.zero,
                      ).chain(CurveTween(curve: Curves.easeOutCubic)),
                    ),
                    child: child,
                  );
                },
              );
            },
          ),
          GoRoute(
            path: '/history',
            redirect: (context, state) =>
                !_isDesktopShellTarget(context) ? '/playlists' : null,
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: state.pageKey,
              child: const DesktopSessionHistoryView(),
            ),
          ),
          GoRoute(
            path: '/now-playing',
            redirect: (context, state) =>
                !_isDesktopShellTarget(context) ? '/player' : null,
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: state.pageKey,
              child: Builder(
                builder: (ctx) => StudioNowSpinningView(
                  onOpenCatalog: () => ctx.go('/home'),
                ),
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: '/wrapped',
        redirect: (context, state) {
          final isEligible = ref.read(wrappedEligibilityProvider).isEligible;
          if (!isEligible) {
            return '/home';
          }
          return null;
        },
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: const WrappedStoryPage(),
          transitionDuration: const Duration(milliseconds: 300),
          reverseTransitionDuration: const Duration(milliseconds: 250),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),
    ],
  );
});
