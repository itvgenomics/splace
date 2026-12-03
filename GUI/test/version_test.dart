import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:splace/src/ui/common.dart' show appVersion;

/// The app, its package and the command-line pipeline carry one version
/// (releases are tagged with it; the conda package is built from it).
void main() {
  test('one version everywhere', () {
    final pubspec = RegExp(r'^version:\s*([\d.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
    expect(appVersion, pubspec);
    final cli = File('../splace/__init__.py');
    if (cli.existsSync()) {
      expect(RegExp(r'__version__\s*=\s*"([^"]+)"').firstMatch(cli.readAsStringSync())!.group(1), pubspec);
    }
  });
}
