import 'package:flutter/material.dart';
import 'sleep_page.dart';

void main() {
  runApp(const SleepApp());
}

class SleepApp extends StatelessWidget {
  const SleepApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sleep App',
      theme: ThemeData.dark(),
      home: const SleepPage(),
    );
  }
}
