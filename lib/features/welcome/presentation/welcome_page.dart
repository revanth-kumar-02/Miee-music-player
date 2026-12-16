import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';

import '../../../core/storage/hive_boxes.dart';

/// Persists whether the user has completed the initial welcome screen.
class HasSeenWelcomeNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      if (Hive.isBoxOpen(HiveBoxes.preferences)) {
        return Hive.box<dynamic>(HiveBoxes.preferences).get(
              PreferenceKeys.hasSeenWelcome,
              defaultValue: false,
            ) as bool? ??
            false;
      }
    } catch (_) {}
    return false;
  }

  void markSeen() {
    state = true;
    try {
      if (Hive.isBoxOpen(HiveBoxes.preferences)) {
        Hive.box<dynamic>(HiveBoxes.preferences).put(
          PreferenceKeys.hasSeenWelcome,
          true,
        );
      }
    } catch (_) {}
  }
}

final hasSeenWelcomeProvider =
    NotifierProvider<HasSeenWelcomeNotifier, bool>(HasSeenWelcomeNotifier.new);

/// First-launch welcome screen introducing Miee and routing new users to sign up.
class WelcomePage extends ConsumerStatefulWidget {
  const WelcomePage({super.key});

  @override
  ConsumerState<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends ConsumerState<WelcomePage>
    with SingleTickerProviderStateMixin {
  static const Color _cobaltBlue = Color(0xFF214ED6);
  static const Color _inactiveIndicator = Color(0x7AFFFFFF);
  static const Color _secondaryText = Color(0xFFD6DAE4);
  static const String _backgroundAsset = 'assets/images/welcome_sunset_bg.jpg';

  late final AnimationController _entranceController;
  late final Animation<double> _bgScale;
  late final Animation<double> _contentOpacity;
  bool _hasStartedEntrance = false;
  bool _isNavigating = false;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    _bgScale = Tween<double>(begin: 1.035, end: 1.0).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: Curves.easeOutCubic,
      ),
    );
    _contentOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.0, 0.7, curve: Curves.easeOut),
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hasStartedEntrance) return;
    _hasStartedEntrance = true;

    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnimations) {
      _entranceController.value = 1.0;
    } else {
      _entranceController.forward();
    }
  }

  @override
  void dispose() {
    _entranceController.dispose();
    super.dispose();
  }

  void _onGetStarted() {
    if (_isNavigating) return;
    _isNavigating = true;
    ref.read(hasSeenWelcomeProvider.notifier).markSeen();
    context.go('/register');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF060E27),
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: ScaleTransition(
                scale: _bgScale,
                child: Image.asset(
                  _backgroundAsset,
                  fit: BoxFit.cover,
                  alignment: const Alignment(0.0, 0.12),
                  filterQuality: FilterQuality.high,
                ),
              ),
            ),
          ),
          const Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x66050B1F),
                      Color(0x2E060D24),
                      Color(0x00060D24),
                      Color(0x00040816),
                      Color(0x6B040816),
                    ],
                    stops: [0.0, 0.24, 0.44, 0.72, 1.0],
                  ),
                ),
              ),
            ),
          ),
          FadeTransition(
            opacity: _contentOpacity,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxWidth = constraints.maxWidth;
                final maxHeight = constraints.maxHeight;
                final headlineSize = (maxWidth * 0.106).clamp(34.0, 44.0);
                final subtextSize = (maxWidth * 0.039).clamp(14.0, 16.5);
                final headlineTopGap = (maxHeight * 0.046).clamp(24.0, 42.0);

                return SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: maxHeight),
                    child: SafeArea(
                      minimum: const EdgeInsets.fromLTRB(26, 20, 26, 24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const _WelcomeTopBar(
                                activeColor: _cobaltBlue,
                                inactiveColor: _inactiveIndicator,
                              ),
                              SizedBox(height: headlineTopGap),
                              _WelcomeHeadline(
                                fontSize: headlineSize,
                                accentColor: _cobaltBlue,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'A simple, personal and\ndistraction-free music experience.',
                                style: TextStyle(
                                  fontFamily: 'Satoshi',
                                  fontSize: subtextSize,
                                  fontWeight: FontWeight.w400,
                                  height: 1.38,
                                  letterSpacing: -0.1,
                                  color: _secondaryText,
                                ),
                              ),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _GetStartedButton(
                                  color: _cobaltBlue,
                                  onPressed: _onGetStarted,
                                ),
                                const SizedBox(height: 20),
                                const _WelcomeDots(
                                  activeColor: _cobaltBlue,
                                  inactiveColor: _inactiveIndicator,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _WelcomeTopBar extends StatelessWidget {
  const _WelcomeTopBar({
    required this.activeColor,
    required this.inactiveColor,
  });

  final Color activeColor;
  final Color inactiveColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Text(
          'Miee',
          style: TextStyle(
            fontFamily: 'Satoshi',
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            height: 1.1,
            color: Colors.white,
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (index) {
            final isActive = index == 0;
            return Container(
              width: 24,
              height: 5,
              margin: EdgeInsets.only(left: index == 0 ? 0 : 6),
              decoration: BoxDecoration(
                color: isActive ? activeColor : inactiveColor,
                borderRadius: BorderRadius.circular(3),
              ),
            );
          }),
        ),
      ],
    );
  }
}

class _WelcomeHeadline extends StatelessWidget {
  const _WelcomeHeadline({
    required this.fontSize,
    required this.accentColor,
  });

  final double fontSize;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final baseStyle = TextStyle(
      fontFamily: 'Satoshi',
      fontSize: fontSize,
      fontWeight: FontWeight.w900,
      height: 1.08,
      letterSpacing: -1.1,
      color: Colors.white,
    );

    return Align(
      alignment: Alignment.centerLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: RichText(
          text: TextSpan(
            style: baseStyle,
            children: [
              const TextSpan(text: 'Your '),
              TextSpan(
                text: 'Music,\n',
                style: TextStyle(color: accentColor),
              ),
              const TextSpan(text: 'Your Space.'),
            ],
          ),
        ),
      ),
    );
  }
}

class _GetStartedButton extends StatefulWidget {
  const _GetStartedButton({
    required this.color,
    required this.onPressed,
  });

  final Color color;
  final VoidCallback onPressed;

  @override
  State<_GetStartedButton> createState() => _GetStartedButtonState();
}

class _GetStartedButtonState extends State<_GetStartedButton> {
  bool _isPressed = false;

  void _setPressed(bool pressed) {
    if (_isPressed == pressed) return;
    setState(() => _isPressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: _isPressed ? 0.97 : 1.0,
      duration: const Duration(milliseconds: 100),
      curve: Curves.easeOut,
      child: Material(
        color: widget.color,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onPressed,
          onHighlightChanged: _setPressed,
          customBorder: const StadiumBorder(),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 30, vertical: 15),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Get Started',
                  style: TextStyle(
                    fontFamily: 'Satoshi',
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: Colors.white,
                  ),
                ),
                SizedBox(width: 14),
                Icon(
                  Icons.arrow_forward_rounded,
                  size: 19,
                  color: Colors.white,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WelcomeDots extends StatelessWidget {
  const _WelcomeDots({
    required this.activeColor,
    required this.inactiveColor,
  });

  final Color activeColor;
  final Color inactiveColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(3, (index) {
        final isActive = index == 0;
        return Container(
          width: 8,
          height: 8,
          margin: EdgeInsets.only(left: index == 0 ? 0 : 10),
          decoration: BoxDecoration(
            color: isActive ? activeColor : inactiveColor,
            shape: BoxShape.circle,
          ),
        );
      }),
    );
  }
}
