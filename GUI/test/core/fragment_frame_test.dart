import 'package:flutter_test/flutter_test.dart';
import 'package:splace/src/core/supermatrix.dart';

/// Barcode fragments start at any codon position: each one is read in the
/// only frame without stop codons (vertebrate mitochondrial code).
void main() {
  // MZ005 (COI, Carangidae; Muhala et al. 2024), first 420 bp.
  const coi = 'GCTTTGAGCCTTCTTATTCGAGCAGAACTAAGCCAACCTGGCGCCCTCCTTGGGGACGACCAAATTTATAACGTTATTGTTACGGCCCACGCCTTTGTAATAATTTTCTTTATAGTAATGCCAATCATGATTGGAGGCTTCGGAAACTGACTTATCCCTCTAATGATCGGAGCCCCTGATATAGCATTCCCACGAATAAACAATATGAGTTTCTGACTTCTACCCCCTTCTTTCCTTCTACTACTAGCCTCTTCAGGGGTTGAAGCTGGGGCGGGAACTGGCTGAACAGTTTATCCCCCATTAGCTGGGAACCTTGCTCATGCCGGAGCATCAGTTGATTTGACTATTTTCTCCCTTCACTTAGCAGGGGTTTCATCAATTCTAGGGGCAATTAATTTTATTACCACTATCATTAATATG';

  test('the frame follows the start of the fragment', () {
    final f = stopFreeFrame(coi, 2);
    expect(f, isNotNull);
    expect(stopFreeFrame(coi.substring(1), 2), (f! + 2) % 3);
    expect(stopFreeFrame(coi.substring(2), 2), (f + 1) % 3);
  });

  test('no frame or several frames: no answer', () {
    // TAA is a stop in frame 0; frames 1 and 2 both read without one.
    expect(stopFreeFrame('TAATAATAATAATAATAA', 2), isNull);
    expect(stopFreeFrame('', 2), isNull);
  });
}
