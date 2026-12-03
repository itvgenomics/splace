import 'package:flutter_test/flutter_test.dart';
import 'package:splace/src/core/genbank.dart';
import 'package:splace/src/core/specimens.dart';
import 'package:splace/src/services/ncbi.dart';
import 'package:splace/src/ui/chrome/genome_review_dialog.dart' show selectGroupedSpecimens, selectOnePerSpecies;

SpecimenItem _item(String key, String species, {String? voucher, String? sample, String? haplotype, String? manual}) =>
    SpecimenItem(key, species, SpecimenIds(voucher: voucher, sampleCode: sample, haplotype: haplotype), manual: manual);

Map<String, (String, SpecimenLink)> _byKey(List<Specimen> specimens) => {
      for (final s in specimens)
        for (final k in s.keys) k: (s.label, s.link),
    };

void main() {
  test('identifiers are compared without spaces and punctuation; short or digitless codes do not count', () {
    expect(normalizeSpecimenId('FMNH:282717'), normalizeSpecimenId('FMNH 282717'));
    expect(normalizeSpecimenId('fmnh-282717'), 'FMNH282717');
    expect(usableSpecimenId('FMNH 282717'), isTrue);
    expect(usableSpecimenId('Hap12'), isTrue);
    for (final s in ['H1', 'A', 'male', '', null]) {
      expect(usableSpecimenId(s), isFalse, reason: '$s');
    }
  });

  test('esummary subtype/subname and the source feature give the identifiers', () {
    // OQ750709 as NCBI returns it.
    final ids = SpecimenIds.fromSummary('specimen_voucher|country|lat_lon', 'FMNH 282717|Honduras: Gracias a Dios, Leimus|14.7489 N 84.118761 W');
    expect(ids.voucher, 'FMNH 282717');
    expect(ids.sampleCode, isNull);
    expect(SpecimenIds.fromSummary('isolate|haplotype', 'K12|Hap3').describe(), 'sample K12 · haplotype Hap3');
    final r = GbRecord(
      accession: 'A1',
      organism: 'x',
      lineage: '',
      definition: '',
      sequence: '',
      features: [
        GbFeature('source', '1..10', {'organism': 'x', 'isolate': 'LBP 1234', 'haplotype': 'H7'}),
      ],
    );
    expect(SpecimenIds.fromRecord(r).sampleCode, 'LBP 1234');
    expect(SpecimenIds.fromRecord(r).haplotype, 'H7');
    expect(GenomeCandidate.fromSummary('1', {
      'title': 'Kinosternon leucostomum leucostomum voucher FMNH:282717 12S',
      'accessionversion': 'OQ645757.1',
      'organism': 'Kinosternon leucostomum leucostomum',
      'subtype': 'specimen_voucher|country',
      'subname': 'FMNH:282717|Honduras',
    }).ids.voucher, 'FMNH:282717');
  });

  test('records of one specimen are linked by voucher, sample code or haplotype, within the species', () {
    const k = 'Kinosternon leucostomum leucostomum';
    final s = _byKey(linkSpecimens([
      // The same voucher written two ways (12S, 16S, CYTB of one turtle).
      _item('OQ645757', k, voucher: 'FMNH:282717'),
      _item('OQ645970', k, voucher: 'FMNH:282717'),
      _item('OQ750709', k, voucher: 'FMNH 282717'),
      _item('OQ645748', k, voucher: 'MVZ:264129'),
      _item('OQ645965', k, voucher: 'MVZ:264129'),
      // Same code in another species: another specimen.
      _item('X1', 'Kinosternon scorpioides', voucher: 'FMNH 282717'),
      // The code as isolate in one record and voucher in the other.
      _item('S1', 'Bufo bufo', sample: 'LBP1234'),
      _item('S2', 'Bufo bufo', voucher: 'LBP-1234'),
      // Haplotype only.
      _item('H1', 'Bufo bufo', haplotype: 'Hap12'),
      _item('H2', 'Bufo bufo', haplotype: 'hap 12'),
      // Codes too vague to join.
      _item('V1', 'Bufo bufo', haplotype: 'H1'),
      _item('V2', 'Bufo bufo', haplotype: 'H1'),
      // Nothing at all.
      _item('N1', 'Bufo bufo'),
    ]));
    expect(s['OQ645757'], ('FMNH:282717', SpecimenLink.voucher));
    expect(s['OQ750709'], s['OQ645757']);
    expect(s['OQ645970'], s['OQ645757']);
    expect(s['OQ645748'], ('MVZ:264129', SpecimenLink.voucher));
    expect(s['X1'], ('FMNH 282717', SpecimenLink.none));
    expect(s['S1']!.$2, SpecimenLink.voucher);
    expect(s['S2'], s['S1']);
    expect(s['H1'], ('Hap12', SpecimenLink.haplotype));
    expect(s['H2'], s['H1']);
    expect(s['V1'], isNot(s['V2']));
    expect(s['N1'], ('N1', SpecimenLink.none));
  });

  test('links made by hand win over the identifiers; a split specimen keeps unique names', () {
    final s = _byKey(linkSpecimens([
      _item('A', 'Bufo bufo', voucher: 'MZUSP 100'),
      _item('B', 'Bufo bufo', voucher: 'MZUSP 100'),
      // Split by hand.
      _item('C', 'Bufo bufo', voucher: 'MZUSP 200', manual: '~solo:C'),
      _item('D', 'Bufo bufo', voucher: 'MZUSP 200', manual: '~solo:D'),
      // A record without identifier linked by hand to E.
      _item('E', 'Bufo bufo', voucher: 'MZUSP 300', manual: '~link:E'),
      _item('F', 'Bufo bufo', manual: '~link:E'),
      // "Link all": joined by species.
      _item('G', 'Bufo bufo', voucher: 'MZUSP 400', manual: '$speciesLinkPrefix G'),
      _item('H', 'Bufo bufo', manual: '$speciesLinkPrefix G'),
    ]));
    expect(s['G'], ('MZUSP 400', SpecimenLink.species));
    expect(s['H'], s['G']);
    expect(s['A'], ('MZUSP 100', SpecimenLink.voucher));
    expect(s['B'], s['A']);
    expect(s['C'], ('MZUSP 200', SpecimenLink.manual));
    expect(s['D'], ('MZUSP 200-2', SpecimenLink.manual));
    expect(s['E'], ('MZUSP 300', SpecimenLink.manual));
    expect(s['F'], s['E']);
  });

  test('the review keeps the most complete specimen of each species; a marker it lacks comes from a record without identifier, else the next specimen', () {
    GenomeCandidate cand(String id, String species, Set<String> markers, int length, {String? voucher}) => GenomeCandidate(
          id: id,
          accession: id,
          title: '$species x',
          species: species,
          description: '',
        )
          ..length = length
          ..markers.addAll(markers)
          ..ids = SpecimenIds(voucher: voucher);
    final all = [
      // Specimen A has the three markers; B a longer 12S; C has no
      // identifier and the only COI.
      cand('a12', 'Bufo bufo', {'12S'}, 400, voucher: 'MZUSP 1'),
      cand('a16', 'Bufo bufo', {'16S'}, 500, voucher: 'MZUSP:1'),
      cand('acb', 'Bufo bufo', {'CYTB'}, 1100, voucher: 'MZUSP 1'),
      cand('b12', 'Bufo bufo', {'12S'}, 900, voucher: 'MZUSP 2'),
      cand('c1', 'Bufo bufo', {'COI'}, 650),
      // No identifiers: the longest of each marker.
      cand('r1', 'Rana x', {'12S'}, 300),
      cand('r2', 'Rana x', {'12S'}, 700),
      cand('r3', 'Rana x', {'CYTB'}, 1000),
      // P has 12S and CYTB; the COI of Q (another specimen) is still
      // taken, R's longer 12S is not.
      cand('p12', 'Hyla z', {'12S'}, 400, voucher: 'CFBH 10'),
      cand('pcb', 'Hyla z', {'CYTB'}, 900, voucher: 'CFBH 10'),
      cand('qco', 'Hyla z', {'COI'}, 650, voucher: 'CFBH 11'),
      cand('r12', 'Hyla z', {'12S'}, 800, voucher: 'CFBH 12'),
    ];
    selectOnePerSpecies(all);
    expect([for (final c in all) if (c.selected) c.id], ['a12', 'a16', 'acb', 'c1', 'r2', 'r3', 'p12', 'pcb', 'qco']);
  });

  test('the marker review starts with the specimens grouped across markers', () {
    GenomeCandidate cand(String id, Set<String> markers, {String? voucher, String species = 'Bufo bufo'}) =>
        GenomeCandidate(id: id, accession: id, title: '$species x', species: species, description: '')
          ..markers.addAll(markers)
          ..ids = SpecimenIds(voucher: voucher);
    final all = [
      // 12S and CYTB of one voucher: grouped.
      cand('a1', {'12S'}, voucher: 'MZUSP 1'),
      cand('a2', {'CYTB'}, voucher: 'MZUSP:1'),
      // Two 12S of one voucher: same specimen, but one marker.
      cand('b1', {'12S'}, voucher: 'MZUSP 2'),
      cand('b2', {'12S'}, voucher: 'MZUSP 2'),
      // Alone.
      cand('c1', {'CYTB'}),
      cand('d1', {'12S'}, voucher: 'MZUSP 3'),
    ];
    expect(selectGroupedSpecimens(all), isTrue);
    expect([for (final c in all) if (c.selected) c.id], ['a1', 'a2']);
    // Nothing grouped.
    expect(selectGroupedSpecimens(all.sublist(2)), isFalse);
    expect(all.sublist(2).where((c) => c.selected), isEmpty);
  });
}
