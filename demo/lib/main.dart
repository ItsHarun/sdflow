// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'playground.dart';
import 'theme.dart';

void main() => runApp(const PlaygroundApp());

class PlaygroundApp extends StatelessWidget {
  const PlaygroundApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'sdflow playground',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        home: const Playground(),
      );
}
