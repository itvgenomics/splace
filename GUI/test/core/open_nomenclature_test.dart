import 'package:flutter_test/flutter_test.dart';
import 'package:splace/src/core/genbank.dart';
import 'package:splace/src/core/genbank_markers.dart';
import 'package:splace/src/core/open_nomenclature.dart';

GbRecord _rec(String organism, String accession, {String? voucher}) {
  final source = voucher == null ? '' : '                     /specimen_voucher="$voucher"\n';
  return parseGenBank('LOCUS       $accession 10 bp DNA linear VRT 01-JAN-2020\n'
      'DEFINITION  $organism test.\nACCESSION   $accession\nVERSION     $accession\n'
      'SOURCE      $organism\n  ORGANISM  $organism\n            Eukaryota; Chordata; Amphibia; Anura; Hylidae.\n'
      'FEATURES             Location/Qualifiers\n     source          1..10\n                     /organism="$organism"\n$source'
      'ORIGIN\n        1 acgtacgtac\n//\n')!;
}

void main() {
  test('names identified to genus or family', () {
    expect(identifiedToSpecies('Boana faber'), isTrue);
    expect(identifiedToSpecies('Boana sp.'), isFalse);
    expect(identifiedToSpecies('Boana sp. 1'), isFalse);
    expect(identifiedToSpecies('Boana cf. faber'), isFalse);
    expect(identifiedToSpecies('Boana'), isFalse);
    expect(openName('Hylidae sp.').isFamily, isTrue);
    expect(taxonomyQueries('Boana faber'), ['Boana faber', 'Boana']);
    expect(taxonomyQueries('Boana aff. faber'), ['Boana']);
  });

  test('a sp. in the header gets its voucher, or the accession when nothing else tells samples apart', () {
    final a = _rec('Boana sp.', 'MZ000001', voucher: 'MZUSP 1234');
    final b = _rec('Boana sp.', 'MZ000002');
    const noAccession = HeaderTemplate(fields: ['genus', 'species']);
    expect(noAccession.build(a), 'Boana_Boana_sp_MZUSP_1234');
    expect(noAccession.build(b), 'Boana_Boana_sp_MZ000002');
    // With the accession in the header, the name is not repeated with it.
    expect(const HeaderTemplate(fields: ['species', 'accession']).build(b), 'Boana_sp_MZ000002');
    expect(const HeaderTemplate(fields: ['species', 'accession']).build(_rec('Boana faber', 'MZ000003')), 'Boana_faber_MZ000003');
  });
}
