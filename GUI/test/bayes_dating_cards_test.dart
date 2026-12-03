import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/src/app.dart';
import 'package:splace/src/core/bayes_dating.dart';
import 'package:splace/src/core/tree_progress.dart';
import 'package:splace/src/state/project_controller.dart';
import 'package:splace/src/ui/sections/bayes_dating_cards.dart';

import 'tutorial/recorder.dart' show Recorder, loadAppFonts;

/// Step 7 with a finished project (the barcodes of the third tutorial): the
/// MrBayes card (7d) and the dating card (7g, with a root calibration) are
/// laid out without errors, and the calibration table edits the project.
void main() {
  testWidgets('MrBayes and dating cards in step 7', (tester) async {
    final project = p.join('..', 'docs', 'data', 'carangidae_barcodes.splc');
    if (!File(project).existsSync()) {
      markTestSkipped('tutorial project not found');
      return;
    }
    // The app's fonts (the test font is wider and overflows other cards).
    await tester.runAsync(loadAppFonts);
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('splace/window'), (call) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('splace/window'), null));
    final tmp = Directory.systemTemp.createTempSync('splace_cards_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final c = ProjectController(autoDetectTools: false)..splashVisible = false;
    addTearDown(c.dispose);
    final opened = await tester.runAsync(() => c.openProject(project, into: p.join(tmp.path, 'project')));
    expect(opened, isTrue);
    expect(c.datableRuns, isNotEmpty);
    final og = c.concat.outgroups.first;
    final ingroup = c.matrix!.taxa.firstWhere((t) => !c.concat.outgroups.contains(t));
    c.setCalibrations([Calibration(name: 'root', tips: [og, ingroup], minAge: 20, maxAge: 40)]);

    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: key, child: SplaceApp(controller: c)));
    await tester.pump();
    // SPLACE_SCREENSHOTS=<folder>: a picture of each card.
    final shots = Platform.environment['SPLACE_SCREENSHOTS'];
    final rec = shots == null ? null : Recorder(tester, key, shots, 'bayes_dating');
    for (final type in [MrBayesCard, DatingCard]) {
      final f = find.byType(type, skipOffstage: false);
      expect(f, findsOneWidget, reason: '$type');
      await tester.runAsync(() => Scrollable.ensureVisible(tester.element(f), alignment: 0.1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull, reason: '$type');
      await rec?.frame(type == MrBayesCard ? 'mrbayes' : 'dating');
    }
    // The calibration row shows its tips and ages; a second one is added.
    expect(find.text('root'), findsWidgets);
    await tester.tap(find.text('Add calibration'));
    await tester.pump();
    expect(c.calibrations, hasLength(2));
    expect(find.text('Date the tree'), findsOneWidget);
    expect(find.text('Run MrBayes'), findsOneWidget);
    // The MrBayes modal has the stages of the tree modals (IQ-TREE,
    // RAxML-NG): ModelFinder, MCMC (generations, ASDSF), summaries.
    final progress = TreeProgress(
        stages: [TreeStage.prepare, TreeStage.modelFinder, TreeStage.search, TreeStage.support, TreeStage.finish], generations: 1000000);
    final modal = TaskModal(ModalKind.mrbayes, '2 × 4 · 1000000')..tree = progress;
    for (final l in [
      'ModelFinder will test up to 24 DNA models (sample size: 11409) ...',
      'Running Markov chain',
      '      250000 -- [-44964.12] (-44980.33) * [-44979.10] (-44984.01) -- 0:12:10',
      '      Average standard deviation of split frequencies: 0.004213',
    ]) {
      progress.add(l);
      modal.addTail(l);
    }
    c.modal = modal;
    c.notifyListeners();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('MCMC'), findsOneWidget);
    expect(find.textContaining('generation 250000 of 1000000'), findsOneWidget);
    expect(find.text('ASDSF 0.00421'), findsOneWidget);
    await rec?.frame('mrbayes_modal');
    c.modal = null;
    c.notifyListeners();
    await tester.pump(const Duration(seconds: 1));
  });
}
