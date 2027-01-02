import 'package:flutter/material.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'screens/home_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await JustAudioBackground.init(
    androidNotificationChannelId: 'com.purpleplayer.app.audio',
    androidNotificationChannelName: 'Sadbhav music Playback',
    androidNotificationOngoing: true,
  );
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
      home: const HomeScreen(),
    );
  }
}
