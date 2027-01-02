import 'package:flutter/material.dart';
import 'screens/home_screen.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
