@Tags(['integration'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/src/core/supermatrix.dart';
import 'package:splace/src/core/tool_commands.dart';
import 'package:splace/src/state/project_controller.dart';

/// Parameters changed after a step ran lock what comes after it until the
/// step runs again (with the bundled MAFFT and trimAl).
void main() {
  test('alignment, trimming and matrix parameters', () async {
    final work = Directory.systemTemp.createTempSync('splace_params_');
    addTearDown(() => work.deleteSync(recursive: true));
    final c = ProjectController(autoDetectTools: false)..workDir = p.join(work.path, 'project');
    final paths = [for (final n in ['01', '02', '03', '04']) File('assets/examples/genbank/$n.gb').absolute.path];
    c.addGenBankRecords((await c.readGenBankFiles(paths))!, files: 4);
    c.skipTaxonomy();
    c.toggleFeatureType('CDS', true);
    c.toggleMarker('COI', true);
    c.toggleMarker('CYTB', true);
    await c.detectTools();
    await c.alignAll();
    expect(c.analysesStale, isFalse);

    // Alignment: the sequence type, MAFFT.
    c.setSeqMode(SeqMode.aminoAcid);
    expect(c.analysesStale, isTrue);
    c.setSeqMode(SeqMode.nucleotide);
    expect(c.analysesStale, isFalse);
    final mafft = c.mafft;
    c.setMafft(mafft.copyWith(maxIterate: 2));
    expect(c.analysesStale, isTrue);
    c.setMafft(mafft);
    expect(c.analysesStale, isFalse);

    // Trimming.
    await c.trimAll();
    expect(c.trimStale, isFalse);
    final trimal = c.trimal;
    c.setTrimal(const TrimalOptions(method: '-gappyout'));
    expect(c.trimStale, isTrue);
    c.setTrimal(trimal);
    expect(c.trimStale, isFalse);

    // Matrix.
    await c.buildMatrix();
    expect(c.matrixStale, isFalse);
    final o = c.concat;
    c.setConcat(o.copyWith(excludePositions: {3}));
    expect(c.matrixStale, isTrue);
    c.setConcat(o.copyWith(scheme: PartitionScheme.byLocus));
    expect(c.matrixStale, isTrue);
    c.setConcat(o);
    expect(c.matrixStale, isFalse);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a marker added after the whole analysis: aligning again does not unlock what follows', () async {
    final work = Directory.systemTemp.createTempSync('splace_added_');
    addTearDown(() => work.deleteSync(recursive: true));
    final c = ProjectController(autoDetectTools: false)..workDir = p.join(work.path, 'project');
    final paths = [for (final n in ['01', '02', '03', '04']) File('assets/examples/genbank/$n.gb').absolute.path];
    c.addGenBankRecords((await c.readGenBankFiles(paths))!, files: 4);
    c.skipTaxonomy();
    c.toggleFeatureType('CDS', true);
    c.toggleMarker('COI', true);
    await c.detectTools();
    await c.alignAll();
    await c.trimAll();
    await c.buildMatrix();
    expect([c.analysesStale, c.trimStale, c.trimIncomplete, c.matrixStale], [false, false, false, false]);

    // A marker more: the alignment is stale...
    c.toggleMarker('CYTB', true);
    expect(c.analysesStale, isTrue);
    // ...and once aligned, its trimming is missing and the matrix is old.
    await c.alignAll();
    expect(c.analysesStale, isFalse);
    expect(c.trimIncomplete, isTrue);
    expect(c.matrix == null || c.matrixStale, isTrue);
    // Trimmed: the matrix is still old until built again.
    await c.trimAll();
    expect(c.trimIncomplete, isFalse);
    expect(c.loci['COI']!.trimmed, isNotNull);
    expect(c.loci['CYTB']!.trimmed, isNotNull);
    expect(c.matrix == null || c.matrixStale, isTrue);
    await c.buildMatrix();
    expect(c.matrixStale, isFalse);
    expect(c.matrix!.locusRanges.keys, containsAll(['COI', 'CYTB']));
    // Trimmed again: the matrix of the old trimming goes.
    await c.trimAll(replace: true);
    expect(c.matrix == null || c.matrixStale, isTrue);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
