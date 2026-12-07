import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:splace/src/core/fasta.dart';
import 'package:splace/src/state/project_controller.dart';

/// Changing the data after the alignment (a marker, a genome) makes the
/// alignment and everything after it stale.
void main() {
  test('a marker or a genome changed after the alignment', () async {
    final work = Directory.systemTemp.createTempSync('splace_stale_');
    addTearDown(() => work.deleteSync(recursive: true));
    final c = ProjectController(autoDetectTools: false)..workDir = p.join(work.path, 'project');
    final paths = [for (final n in ['01', '02', '03']) File('assets/examples/genbank/$n.gb').absolute.path];
    c.addGenBankRecords((await c.readGenBankFiles(paths))!, files: 3);
    c.skipTaxonomy();
    c.toggleFeatureType('CDS', true);
    c.toggleMarker('COI', true);
    c.toggleMarker('CYTB', true);
    await c.prepareLoci();
    // As if MAFFT had run.
    for (final l in c.loci.values) {
      l.aligned = [for (final r in l.raw) SeqRecord(r.header, r.sequence)];
    }
    expect(c.analysesStale, isFalse);

    // A marker added after the alignment.
    c.toggleMarker('ND1', true);
    expect(c.analysesStale, isTrue);
    c.toggleMarker('ND1', false);
    expect(c.analysesStale, isFalse);

    // A new genome: the taxonomy waits again, and the alignment is stale.
    c.addGenBankRecords((await c.readGenBankFiles([File('assets/examples/genbank/04.gb').absolute.path]))!, files: 1);
    expect(c.taxonomyResolved, isFalse);
    expect(c.analysesStale, isTrue);
  });
}
