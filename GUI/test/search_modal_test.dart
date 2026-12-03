import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/l10n/app_localizations.dart';
import 'package:splace/src/state/project_controller.dart';
import 'package:splace/src/ui/chrome/progress_modal.dart';
import 'package:splace/src/ui/theme.dart';

/// The modal of a marker search: one card per step saying what it found.
/// Picture with SPLACE_SCREENSHOTS=out_dir.
void main() {
  testWidgets('each step of a marker search says what it found', (tester) async {
    for (final (family, files) in [
      ('Montserrat', ['Regular', 'Medium', 'SemiBold', 'Bold'].map((w) => 'assets/fonts/Montserrat-$w.ttf')),
      ('FASolid', ['assets/fonts/fa-solid-900.ttf']),
    ]) {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(rootBundle.load(f));
      }
      await loader.load();
    }
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProjectController(autoDetectTools: false);
    addTearDown(c.dispose);
    final found = MarkerSearchProgress()
      ..found.addAll({'12S': 115, '16S': 115})
      ..read = 200
      ..toRead = 334;
    c.modal = TaskModal(ModalKind.ncbiSearch, 'Kinosternon · 12S, 16S, CYTB')
      ..markerSearch = found
      ..items['12S'] = (ModalItem()..state = ItemState.done..progress = 1)
      ..items['16S'] = (ModalItem()..state = ItemState.done..progress = 1)
      ..items['CYTB'] = (ModalItem()..state = ItemState.running)
      ..items[MarkerSearchProgress.summaries] = (ModalItem()..state = ItemState.running..progress = 0.6)
      ..items[MarkerSearchProgress.bold] = ModalItem()
      ..items[MarkerSearchProgress.specimens] = ModalItem();
    final key = GlobalKey();
    Future<void> show() async {
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
          theme: buildSplaceTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: ProgressModal(controller: c)),
        ),
      ));
      await tester.pump();
    }

    await show();
    expect(find.text('115 record(s) found'), findsNWidgets(2));
    expect(find.text('querying NCBI…'), findsOneWidget);
    expect(find.text('Record details (NCBI)'), findsOneWidget);
    expect(find.text('200/334 records read'), findsOneWidget);
    expect(find.text('BOLD Systems'), findsOneWidget);
    expect(find.text('Specimens'), findsOneWidget);

    // Everything found.
    found
      ..found['CYTB'] = 104
      ..read = 334
      ..records = 334
      ..species = 1
      ..boldOnly = 3
      ..boldShared = 12
      ..shared = 115
      ..sharedSpecies = 1;
    for (final it in c.modal!.items.values) {
      it
        ..state = ItemState.done
        ..progress = 1;
    }
    await show();
    expect(find.text('104 record(s) found'), findsOneWidget);
    expect(find.text('334 records · 1 species'), findsOneWidget);
    expect(find.text('3 only in BOLD · 12 also in GenBank'), findsOneWidget);
    expect(find.text('115 shared across markers · 1 species'), findsOneWidget);
    final out = Platform.environment['SPLACE_SCREENSHOTS'];
    if (out != null) {
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(p.join(out, 'search_modal.png')).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }
  });
}
