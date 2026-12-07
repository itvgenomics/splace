@Tags(['integration'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/src/core/bayes_dating.dart';
import 'package:splace/src/state/project_controller.dart';

/// MrBayes: the independent runs run side by side and are joined by
/// sump/sumt (with the bundled MrBayes).
void main() {
  test('runs in parallel, one consensus and the convergence across runs', () async {
    final work = Directory.systemTemp.createTempSync('splace_mb_');
    addTearDown(() => work.deleteSync(recursive: true));
    final c = ProjectController(autoDetectTools: false)..workDir = p.join(work.path, 'project');
    final paths = [for (final n in ['01', '02', '03', '04', '05', '06']) File('assets/examples/genbank/$n.gb').absolute.path];
    c.addGenBankRecords((await c.readGenBankFiles(paths))!, files: 6);
    c.skipTaxonomy();
    c.toggleFeatureType('CDS', true);
    c.toggleMarker('COI', true);
    c.toggleMarker('CYTB', true);
    await c.detectTools();
    await c.alignAll();
    await c.buildMatrix();
    final sw = Stopwatch()..start();
    await c.runMrBayes(const MrBayesOptions(generations: 20000, sampleFreq: 100, runs: 2, chains: 2, models: MrBayesModels.fixed, fixedModel: 'GTR+G'));
    final run = c.treeRuns.firstWhere((r) => r.engine == 'MrBayes');
    // ignore: avoid_print
    print('MrBayes ${sw.elapsed.inSeconds}s status ${run.status} stats ${run.stats} error ${run.error}');
    expect(run.status, StepStatus.done);
    expect(run.treeFile, isNotNull);
    expect(run.stats['asdsf'], isNotNull, reason: 'ASDSF across the two runs');
    // With MPI bundled (one process per chain) the runs share one MrBayes;
    // without it, each run is its own MrBayes, joined afterwards.
    // ignore: avoid_print
    print('command: ${run.command}');
    if (!run.command!.contains('mpiexec')) expect(File(p.join(run.directory, 'splace.run2.t')).existsSync(), isTrue);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
