import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'src/app.dart';
import 'src/services/clipboard_throttle.dart';
import 'src/services/file_association.dart';

/// `splace project.splc` (or a double-click on a project file) opens it.
void main(List<String> args) {
  // Linux: one clipboard question at a time (see ClipboardCheckThrottle).
  if (!kIsWeb && Platform.isLinux) ClipboardThrottledBinding();
  final file = args.where((a) => a.toLowerCase().endsWith('.splc')).firstOrNull;
  // Windows: double-clicking a .splc opens this SPLACE (the released
  // program, not a development build).
  // Registers .splc with the system; a failure only leaves it unregistered.
  if (kReleaseMode) {
    unawaited(registerProjectFileType().catchError((Object e) {
      debugPrint('File type not registered: $e');
      return false;
    }));
  }
  runApp(SplaceApp(openFile: file));
}
