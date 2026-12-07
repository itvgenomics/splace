import 'package:flutter_test/flutter_test.dart';
import 'package:splace/src/core/bayes_dating.dart';
import 'package:splace/src/core/fasta.dart';
import 'package:splace/src/core/supermatrix.dart';

/// A mixed matrix: CDS as amino acids beside rRNA as DNA (checked by hand
/// with the bundled IQ-TREE, RAxML-NG and MrBayes).
void main() {
  final taxa = ['A', 'B', 'C', 'D'];
  final rrna = LocusAlignment('12S', [for (final t in taxa) SeqRecord(t, 'ACGTACGTAC')], coding: false);
  final cox = LocusAlignment('COI', [for (final t in taxa) SeqRecord(t, 'MKLV')], coding: false, protein: true);

  test('DNA first, a type per partition, the files of each program', () {
    final m = buildSupermatrix([cox, rrna], const ConcatOptions(dataType: SeqDataType.mixed, scheme: PartitionScheme.byLocus));
    expect(m.isMixed, isTrue);
    expect(m.dnaLength, 10);
    expect(m.sequences['A'], 'ACGTACGTACMKLV');
    expect(m.toPartitionTable(), 'DNA, 12S = 1-10\nAA, COI = 11-14');
    expect(m.toNexus(), contains('DATATYPE=MIXED(DNA:1-10,PROTEIN:11-14)'));
    final iq = m.toIqtreePartitions();
    expect(iq, contains('charset 12S = concatenated_dna.phy: 1-10;'));
    expect(iq, contains('charset COI = concatenated_protein.phy: 1-4;'));
    expect(m.toRaxmlPartitions(), 'GTR+G, 12S = 1-10\nLG+G, COI = 11-14\n');
    expect(m.toPhylipPart(protein: true), contains('MKLV'));
    final nex = mrbayesNexus(
      alignment: [for (final t in m.taxa) (t, m.sequences[t]!)],
      options: const MrBayesOptions(),
      partitions: [for (final p in m.partitions) MbPartition(p.name, p.rangeString, const MrBayesModel(), protein: m.proteinPartition(p))],
      mixedDnaLength: m.dnaLength,
    );
    expect(nex, contains('datatype=mixed(DNA:1-10,Protein:11-14)'));
    expect(nex, contains('prset applyto=(2) aamodelpr=mixed;'));
  });

  test('no scheme: still one partition per type', () {
    final m = buildSupermatrix([rrna, cox], const ConcatOptions(dataType: SeqDataType.mixed, scheme: PartitionScheme.none));
    expect(m.toPartitionTable(), 'DNA, dna = 1-10\nAA, protein = 11-14');
  });
}
