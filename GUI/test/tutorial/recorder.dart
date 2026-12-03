// Shared by the tutorial tests (test/tutorial_*_test.dart): screenshots of
// the real app, each with the place the user clicks next, for the animated
// steps of docs/tutorial.html (paper/figuras/tutorial_gifs.py draws the
// pointer and the click over them).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<void> loadAppFonts() async {
  final families = {
    'Montserrat': ['Regular', 'Italic', 'Medium', 'SemiBold', 'Bold', 'ExtraBold'].map((w) => 'assets/fonts/Montserrat-$w.ttf'),
    'JetBrainsMono': ['assets/fonts/JetBrainsMono-Regular.ttf', 'assets/fonts/JetBrainsMono-Medium.ttf'],
    'FASolid': ['assets/fonts/fa-solid-900.ttf'],
    'FABrands': ['assets/fonts/fa-brands-400.ttf'],
  };
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final f in e.value) {
      loader.addFont(rootBundle.load(f));
    }
    await loader.load();
  }
}

void say(String s) {
  // ignore: avoid_print
  print('[tutorial] $s');
}

/// Screenshots of one scenario, grouped by tutorial step. Each frame may
/// carry the rectangle the user clicks (or types in) next, in pixels of the
/// screenshot; `frames.json` lists them in order.
class Recorder {
  Recorder(this.tester, this.boundary, this.out, this.scenario) {
    Directory(out).createSync(recursive: true);
  }

  final WidgetTester tester;
  final GlobalKey boundary;
  final String out;
  final String scenario;
  final frames = <Map<String, Object?>>[];
  String step = 'start';
  static const pixelRatio = 2.0;

  Future<void> settle() async {
    try {
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    } on FlutterError {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  /// Scrolls [f] into view, at [alignment] of the page's height (0 top,
  /// 1 bottom), so the place clicked has the context above it.
  Future<bool> reveal(Finder f, {double alignment = 0.45, bool last = false}) async {
    if (f.evaluate().isEmpty) {
      await tester.pump(const Duration(milliseconds: 300));
      if (f.evaluate().isEmpty) {
        say('not found: $f');
        return false;
      }
    }
    final target = last ? f.last : f.first;
    await Scrollable.ensureVisible(tester.element(target), alignment: alignment);
    await settle();
    return true;
  }

  /// Closes the dialog on top, if any, with the button [text].
  Future<void> dismiss(String text, {String? frameName}) async {
    final b = find.text(text);
    if (b.evaluate().isEmpty) return;
    if (frameName != null) await frame(frameName, click: b, last: true);
    await tap(b, last: true);
  }

  /// A screenshot; [click] is what the user clicks next (its rectangle is
  /// saved with the frame), [type] the text typed there, [note] a caption.
  Future<void> frame(String name, {Finder? click, String? type, bool last = false}) async {
    await tester.pump(const Duration(milliseconds: 400));
    Rect? rect;
    if (click != null && click.evaluate().isNotEmpty) {
      rect = tester.getRect(last ? click.last : click.first);
    } else if (click != null) {
      say('click target not found for $name: $click');
    }
    final file = '${scenario}_${frames.length.toString().padLeft(2, '0')}_$name.png';
    await tester.runAsync(() async {
      final b = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await b.toImage(pixelRatio: pixelRatio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(p.join(out, file)).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
    frames.add({
      'step': step,
      'file': file,
      if (rect != null) 'click': [for (final v in [rect.left, rect.top, rect.width, rect.height]) (v * pixelRatio).round()],
      'type': ?type,
    });
    say('frame $file${rect == null ? '' : ' click $rect'}');
    save();
  }

  /// Clicks [f] for real (UI-only actions: switches, options, dialogs).
  Future<void> tap(Finder f, {bool last = false}) async {
    if (f.evaluate().isEmpty) {
      say('cannot tap, not found: $f');
      return;
    }
    await tester.tap(last ? f.last : f.first, warnIfMissed: false);
    await settle();
  }

  void save() => File(p.join(out, '${scenario}_frames.json')).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(frames));
}

/// A button, chip or option whose text is [label] (the widget that reacts
/// to the click is an ancestor of the text, but the text's rectangle is the
/// place to point at).
Finder label(String text) => find.text(text);

Finder labelStarting(String prefix) => find.byWidgetPredicate((w) => w is Text && (w.data ?? w.textSpan?.toPlainText() ?? '').startsWith(prefix));
