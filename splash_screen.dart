import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'home_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const int _durationMs = 1800;
  static const Color _lavender = Color(0xFFC4B5FD);
  static const Color _purple = Color(0xFFA855F7);

  late final AnimationController _controller;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: _durationMs),
    )
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _openHome();
        }
      })
      ..forward();
  }

  void _openHome() {
    if (_navigated || !mounted) return;
    _navigated = true;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 450),
        pageBuilder: (_, __, ___) => const HomeScreen(),
        transitionsBuilder: (_, animation, __, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: child,
          );
        },
      ),
    );
  }

  double _easeOutBack(double x) {
    const double c1 = 1.70158;
    const double c3 = c1 + 1.0;
    final double t = x - 1.0;
    return 1.0 + c3 * t * t * t + c1 * t * t;
  }

  double _easeOutCubic(double x) {
    final double inv = 1.0 - x;
    return 1.0 - inv * inv * inv;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final double p = _controller.value;
          final double elapsedMs = p * _durationMs;
          final double tSec = elapsedMs / 1000.0;

          final double logoIn = (elapsedMs / 620.0).clamp(0.0, 1.0);
          final double logoFade =
              _easeOutCubic((elapsedMs / 420.0).clamp(0.0, 1.0));
          final double logoScaleBase = 0.72 + 0.28 * _easeOutBack(logoIn);
          final double breath = 1.0 + 0.03 * math.sin(tSec * 3.4);
          final double logoScale =
              logoScaleBase * (p > 0.32 ? breath : 1.0);
          final double logoDy = (1.0 - _easeOutCubic(logoIn)) * 16.0;

          final double glowScale =
              0.9 + 0.22 * (0.5 + 0.5 * math.sin(tSec * 3.6));
          final double glowAlpha =
              (0.55 + 0.2 * math.sin(tSec * 3.6)) * logoFade;

          final double titleIn =
              ((elapsedMs - 180.0) / 500.0).clamp(0.0, 1.0);
          final double titleFade = _easeOutCubic(titleIn);
          final double titleDy = (1.0 - titleFade) * 14.0;

          final double subIn =
              ((elapsedMs - 320.0) / 480.0).clamp(0.0, 1.0);
          final double subFade = _easeOutCubic(subIn);
          final double subDy = (1.0 - subFade) * 10.0;

          final double haloFade = _easeOutCubic((p * 2.0).clamp(0.0, 1.0));

          return Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _OrbitHaloPainter(
                  tSec: tSec,
                  fade: haloFade,
                ),
              ),
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Opacity(
                      opacity: logoFade,
                      child: Transform.translate(
                        offset: Offset(0, logoDy),
                        child: Transform.scale(
                          scale: logoScale,
                          child: SizedBox(
                            width: 140,
                            height: 140,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Transform.scale(
                                  scale: glowScale,
                                  child: Container(
                                    width: 140,
                                    height: 140,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: RadialGradient(
                                        colors: [
                                          _purple.withValues(
                                            alpha: 0.52 * glowAlpha,
                                          ),
                                          const Color(0xFF8B5CF6).withValues(
                                            alpha: 0.20 * glowAlpha,
                                          ),
                                          Colors.transparent,
                                        ],
                                        stops: const [0.0, 0.42, 0.72],
                                      ),
                                    ),
                                  ),
                                ),
                                Container(
                                  width: 88,
                                  height: 88,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                      color: _purple.withValues(alpha: 0.55),
                                      width: 1.5,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFF8B5CF6)
                                            .withValues(alpha: 0.5),
                                        blurRadius: 26,
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(22.5),
                                    child: Image.asset(
                                      'assets/app_icon.png',
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => const Icon(
                                        Icons.music_note_rounded,
                                        color: _lavender,
                                        size: 40,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Opacity(
                      opacity: titleFade,
                      child: Transform.translate(
                        offset: Offset(0, titleDy),
                        child: Text(
                          'Sadbhav music',
                          style: TextStyle(
                            color: _lavender,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                            shadows: [
                              Shadow(
                                color: _purple.withValues(alpha: 0.5),
                                blurRadius: 18,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Opacity(
                      opacity: subFade * 0.88,
                      child: Transform.translate(
                        offset: Offset(0, subDy),
                        child: const Text(
                          'FEELS THE MUSIC',
                          style: TextStyle(
                            color: _lavender,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 2.0,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _OrbitHaloPainter extends CustomPainter {
  const _OrbitHaloPainter({
    required this.tSec,
    required this.fade,
  });

  final double tSec;
  final double fade;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2 - 22);

    // Ambient purple nebula behind rings
    final Paint nebulaPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF8B5CF6).withValues(alpha: 0.28 * fade),
          const Color(0xFF581C87).withValues(alpha: 0.12 * fade),
          Colors.transparent,
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: 132));
    canvas.drawCircle(center, 132, nebulaPaint);

    // Ring 1 (glowing violet)
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(tSec * 1.4 - 0.35);
    final Paint ring1Glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.0
      ..color = const Color(0xFFA855F7).withValues(alpha: 0.26 * fade)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8)
      ..strokeCap = StrokeCap.round;
    final Paint ring1 = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = const Color(0xFFA855F7).withValues(alpha: 0.72 * fade)
      ..strokeCap = StrokeCap.round;
    final Rect r1 = Rect.fromCenter(
      center: Offset.zero,
      width: 148,
      height: 68,
    );
    canvas.drawArc(r1, 0, math.pi * 1.65, false, ring1Glow);
    canvas.drawArc(r1, 0, math.pi * 1.65, false, ring1);
    canvas.restore();

    // Ring 2 (lavender)
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-tSec * 1.1 + 1.75);
    final Paint ring2Glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0
      ..color = const Color(0xFFC4B5FD).withValues(alpha: 0.20 * fade)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6)
      ..strokeCap = StrokeCap.round;
    final Paint ring2 = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = const Color(0xFFC4B5FD).withValues(alpha: 0.56 * fade)
      ..strokeCap = StrokeCap.round;
    final Rect r2 = Rect.fromCenter(
      center: Offset.zero,
      width: 176,
      height: 84,
    );
    canvas.drawArc(r2, 0, math.pi * 1.5, false, ring2Glow);
    canvas.drawArc(r2, 0, math.pi * 1.5, false, ring2);
    canvas.restore();

    // 24 orbiting lavender sparkles
    final Paint dotPaint = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < 24; i++) {
      final double baseAngle = (i / 24.0) * math.pi * 2.0;
      final double radius = 58.0 + (i % 4) * 14.0;
      final double speed = 0.55 + (i % 5) * 0.14;
      final double dotSize = 1.4 + (i % 3) * 0.9;
      final double alpha = (0.35 + (i % 4) * 0.16) * fade;
      final double a = baseAngle + tSec * speed;
      final double px = center.dx + math.cos(a) * radius;
      final double py = center.dy + math.sin(a) * (radius * 0.62);

      dotPaint.color = const Color(0xFFE9D5FF).withValues(alpha: alpha);
      canvas.drawCircle(Offset(px, py), dotSize, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _OrbitHaloPainter oldDelegate) {
    return oldDelegate.tSec != tSec || oldDelegate.fade != fade;
  }
}
