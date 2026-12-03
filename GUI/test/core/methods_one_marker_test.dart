import 'package:flutter_test/flutter_test.dart';
import 'package:splace/src/core/fasta.dart';
import 'package:splace/src/core/supermatrix.dart';
import 'package:splace/src/state/project_controller.dart';
import 'package:splace/src/ui/methods_text.dart';

/// A barcoding project has one marker: its methods text speaks of one
/// alignment and one matrix ("The 1 alignments were concatenated" before).
void main() {
  test('one marker is written in the singular', () {
    final c = ProjectController(autoDetectTools: false);
    addTearDown(c.dispose);
    final records = [SeqRecord('MZ001', 'ATGACCCACCTACTA'), SeqRecord('MZ002', 'ATGACCCATCTACTA'), SeqRecord('MZ003', 'ATGACTCACCTGCTA')];
    c.loci['COI'] = LocusState('COI', records)..aligned = records;
    c.matrix = buildSupermatrix([LocusAlignment('COI', records)]);

    final en = buildMethodsText(c, 'en').paragraphs.join(' ');
    expect(en, contains('The COI marker was analysed.'));
    expect(en, contains('The alignment formed a matrix of 3 taxa and 15 nucleotide sites.'));
    expect(en, contains('The matrix was partitioned'));
    for (final wrong in ['A total of 1 ', 'The 1 alignments', 'supermatrix was', 'across all coding genes']) {
      expect(en, isNot(contains(wrong)));
    }
    final pt = buildMethodsText(c, 'pt').paragraphs.join(' ');
    expect(pt, contains('Foi analisado o marcador COI.'));
    expect(pt, contains('O alinhamento formou uma matriz de 3 táxons'));

    // Two markers keep the supermatrix sentences.
    c.loci['CYTB'] = LocusState('CYTB', records)..aligned = records;
    c.matrix = buildSupermatrix([LocusAlignment('COI', records), LocusAlignment('CYTB', records)]);
    final two = buildMethodsText(c, 'en').paragraphs.join(' ');
    expect(two, contains('A total of 2 markers were analysed (COI and CYTB).'));
    expect(two, contains('The 2 alignments were concatenated into a supermatrix'));
  });
}
