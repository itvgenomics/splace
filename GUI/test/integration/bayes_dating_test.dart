import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/src/core/bayes_dating.dart';
import 'package:splace/src/core/newick.dart';
import 'package:splace/src/services/tool_locator.dart';
import 'package:splace/src/state/project_controller.dart';
import 'package:splace/src/ui/methods_text.dart';

/// MrBayes, MCMCtree (with BASEML) and r8s through the controller, with
/// the bundled programs (`GUI/tools/<platform>`), on the barcodes of the
/// tutorial (docs/data/carangidae_barcodes.splc: 46 COI barcodes, ML tree
/// of IQ-TREE, Scomberoides outgroup): short chains, so it runs in a minute.
void main() {
  test('Bayesian tree and dated trees of the barcode project', () async {
    final project = p.join('..', 'docs', 'data', 'carangidae_barcodes.splc');
    final locator = ToolLocator();
    for (final t in [ExternalTool.mrbayes, ExternalTool.mcmctree, ExternalTool.baseml, ExternalTool.r8s]) {
      if (await locator.resolve(t) == null || !File(project).existsSync()) {
        markTestSkipped('${t.label} or the tutorial project not found');
        return;
      }
    }
    final tmp = Directory.systemTemp.createTempSync('splace_dating_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final c = ProjectController(autoDetectTools: false);
    addTearDown(c.dispose);
    expect(await c.openProject(project, into: p.join(tmp.path, 'project')), isTrue);
    await c.detectTools();
    expect(c.matrix, isNotNull);
    final ml = c.treeRuns.firstWhere((r) => r.engine == 'IQ-TREE' && r.status == StepStatus.done);

    // MrBayes: ModelFinder (--mset mrbayes), 2 runs × 2 chains, 20 000 generations.
    await c.runMrBayes(const MrBayesOptions(generations: 20000, sampleFreq: 100, chains: 2));
    final mb = c.treeRuns.first;
    expect(mb.engine, 'MrBayes');
    expect(mb.status, StepStatus.done, reason: mb.error ?? mb.tail.join('\n'));
    final con = parseNewick(File(mb.outputs['consensus']!).readAsStringSync());
    expect(con.tipCount, c.matrix!.taxa.length);
    expect(mb.stats['asdsf'], isNotNull);

    // Calibrations: the root (outgroup + ingroup tip) and one ingroup node.
    final og = c.concat.outgroups.first;
    final ingroup = c.matrix!.taxa.where((t) => !c.concat.outgroups.contains(t)).toList();
    c.setCalibrations([
      Calibration(name: 'root', tips: [og, ingroup.first], minAge: 20, maxAge: 40),
    ]);
    expect(c.isRootCalibration(c.calibrations.single), isTrue);

    await c.runDating(source: ml, mcmctree: const McmctreeOptions(burnin: 200, sampleFreq: 2, samples: 500));
    final mc = c.datingRuns.first;
    expect(mc.status, StepStatus.done, reason: mc.error ?? mc.tail.join('\n'));
    expect(mc.rootAge, inInclusiveRange(15, 45));
    expect(mc.rootLow, lessThan(mc.rootAge!));
    expect(rootAge(File(mc.chronogram!).readAsStringSync()), closeTo(mc.rootAge!, 0.6));

    c.setCalibrations([Calibration(name: 'root', tips: [og, ingroup.first], minAge: 30, maxAge: 30)]);
    await c.runDating(source: ml, r8s: const R8sOptions(cvSteps: 4));
    final r8 = c.datingRuns.first;
    if (r8.status != StepStatus.done) {
      for (final f in ['r8s_cv.nex', 'r8s_cv.log']) {
        final file = File(p.join(r8.directory, f));
        // ignore: avoid_print
        if (file.existsSync()) print('--- $f\n${file.readAsStringSync()}');
      }
    }
    expect(r8.program, 'r8s');
    expect(r8.status, StepStatus.done, reason: r8.error ?? r8.tail.join('\n'));
    expect(r8.rootAge, closeTo(30, 0.01));
    // The cross-validation of r8s stops on this tree (identical barcodes:
    // zero-length terminal branches); the dating then uses the smoothing 1.
    expect(r8.cvRows.length == 4 || r8.notes.any((n) => n.contains('cross-validation')), isTrue);

    // The dated trees are offered by the viewer; the methods text has them.
    expect(c.viewableTrees.map((x) => x.kind), containsAll(['datedMCMCtree', 'datedR8s']));
    final text = buildMethodsText(c, 'en').paragraphs.join('\n');
    expect(text, contains('MrBayes'));
    expect(text, contains('MCMCtree'));
    expect(text, contains('penalized likelihood'));
    // ignore: avoid_print
    print(text);

    // Saved and opened again: the runs and calibrations come back.
    final saved = p.join(tmp.path, 'dated.splc');
    expect(await c.saveProject(saved, appVersion: 'test'), isTrue);
    final d = ProjectController(autoDetectTools: false);
    addTearDown(d.dispose);
    expect(await d.openProject(saved, into: p.join(tmp.path, 'reopened')), isTrue);
    expect(d.datingRuns.map((x) => x.program), ['r8s', 'MCMCtree']);
    expect(d.calibrations.single.fixed, isTrue);
    expect(d.treeRuns.first.mrbayes?.generations, 20000);
  }, tags: ['integration'], timeout: const Timeout(Duration(minutes: 10)));
}
