import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'screens/splash_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Auto error guard: prevent red crash screens & log unexpected issues safely
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    debugPrint('[SadbhavGuard] UI error caught: ${details.exceptionAsString()}');
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    debugPrint('[SadbhavGuard] Async error caught: $error');
    return true;
  };
  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.healing_rounded, color: Color(0xFFC4B5FD), size: 40),
          SizedBox(height: 12),
          Text(
            'Recovered from a quick glitch',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFFF5F3FF),
              fontSize: 16,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
          SizedBox(height: 6),
          Text(
            'Swipe back or reopen the tab to continue.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFF9F96B8),
              fontSize: 13,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  };

  try {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.purpleplayer.app.audio.v3',
      androidNotificationChannelName: 'Sadbhav music Playback',
      androidNotificationChannelDescription:
          'Playback and lockscreen controls for Sadbhav music',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
      androidShowNotificationBadge: false,
      androidNotificationIcon: 'mipmap/ic_launcher',
      notificationColor: const Color(0xFF8B5CF6),
    );
  } catch (e) {
    debugPrint('[SadbhavGuard] Audio service init recovered: $e');
  }

  runApp(const SadbhavMusicApp());
}

class SadbhavMusicApp extends StatelessWidget {
  const SadbhavMusicApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sadbhav music',
      debugShowCheckedModeBanner: false,
      theme: buildPurpleTheme(),
      home: const SplashScreen(),
    );
  }
}
