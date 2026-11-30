import 'package:flutter/material.dart';

import 'ui/home.dart';

void main() => runApp(const ChalkboardApp());

class ChalkboardApp extends StatelessWidget {
  const ChalkboardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '粉笔黑板',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: const ChalkboardHome(),
    );
  }
}
