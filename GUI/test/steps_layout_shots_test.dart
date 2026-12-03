@Tags(['screenshots'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/src/app.dart';
import 'package:splace/src/state/project_controller.dart';
import 'package:splace/src/ui/sections/genbank_records_panel.dart';

/// Steps 2 to 4 with the example GenBank files (offline), to check that
/// every sub-step sits in its card.
///
///   SPLACE_SCREENSHOTS=out_dir flutter test test/steps_layout_shots_test.dart
void main() {
  final out = Platform.environment['SPLACE_SCREENSHOTS'];

  testWidgets('steps 2 to 4', (tester) async {
    if (out == null) {
      markTestSkipped('set SPLACE_SCREENSHOTS');
      return;
    }
    for (final e in {
      'Montserrat': ['Regular', 'Italic', 'Medium', 'SemiBold', 'Bold', 'ExtraBold'].map((w) => 'assets/fonts/Montserrat-$w.ttf'),
      'JetBrainsMono': ['assets/fonts/JetBrainsMono-Regular.ttf', 'assets/fonts/JetBrainsMono-Medium.ttf'],
      'FASolid': ['assets/fonts/fa-solid-900.ttf'],
      'FABrands': ['assets/fonts/fa-brands-400.ttf'],
    }.entries) {
      final loader = FontLoader(e.key);
      for (final f in e.value) {
        loader.addFont(rootBundle.load(f));
      }
      await loader.load();
    }
    tester.view.physicalSize = const Size(1440, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final work = Directory.systemTemp.createTempSync('splace_steps_');
    addTearDown(() => work.deleteSync(recursive: true));

    final key = GlobalKey();
    final c = ProjectController(autoDetectTools: false)
      ..splashVisible = false
      ..tutorialAtStart = false
      ..workDir = p.join(work.path, 'project');
    addTearDown(c.dispose);
    await tester.pumpWidget(RepaintBoundary(key: key, child: SplaceApp(controller: c)));

    Future<void> settle([int ms = 300]) async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future.delayed(Duration(milliseconds: ms ~/ 4)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> shot(String name) async {
      await settle();
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(p.join(out, '$name.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }

    Future<void> show(Finder f, [double alignment = 0.02]) async {
      final ctx = tester.element(f.first);
      await tester.runAsync(() => Scrollable.ensureVisible(ctx, alignment: alignment));
      await settle();
    }

    await tester.runAsync(() async {
      final paths = [for (final n in ['01', '02', '03']) File('assets/examples/genbank/$n.gb').absolute.path];
      final records = await c.readGenBankFiles(paths);
      c.addGenBankRecords(records!, files: paths.length);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await settle(600);
    await shot('steps_1');
    await show(find.text('Loaded Records').last);
    await shot('steps_2');
    await tester.runAsync(() async => c.skipTaxonomy());
    await settle(600);
    await show(find.textContaining('Records table').last);
    await shot('steps_2c');
    final step3 = find.text('Features and Markers');
    if (step3.evaluate().isNotEmpty) await show(step3.last);
    await shot('steps_3');
    await tester.runAsync(() async {
      for (final t in ['CDS', 'rRNA']) {
        c.toggleFeatureType(t, true);
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      c.selectAllMarkers();
    });
    await settle(600);
    await show(find.textContaining('Choose the markers').last);
    await shot('steps_3b');
    await show(find.text('Sequence Alignment').last);
    await shot('steps_4');
    // The edit dialog of a record: a button per taxonomy source.
    await show(find.textContaining('Records table').last);
    unawaited(showEditRecordDialog(tester.element(find.text('Records table').last), c.records.last));
    await settle(600);
    await shot('steps_edit_record');
  });
}
