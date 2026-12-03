/// Specimens of individual-marker records: records of different markers
/// (a 12S, a 16S, a CYTB) taken from the same animal or plant, linked by
/// the identifiers GenBank and BOLD keep in the source feature — specimen
/// voucher, sample code (isolate) and haplotype — or by hand, so that each
/// row of the matrix is one specimen and no row mixes specimens.
library;

import 'genbank.dart';

/// How the records of a specimen were joined, strongest first: by their
/// identifiers, by hand (rows the user picked), by species (the user's
/// "Link all": rows of a species whose markers do not repeat), or not.
enum SpecimenLink { voucher, sampleCode, haplotype, manual, species, none }

/// Manual tokens ([SpecimenItem.manual]) of "Link all".
const speciesLinkPrefix = '~species:';

/// "FMNH:282717", "FMNH 282717" and "fmnh-282717" are the same voucher.
String normalizeSpecimenId(String s) => s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

/// An identifier precise enough to join records: at least 3 letters or
/// digits, one of them a digit ("H1", "A" or "male" join nothing).
bool usableSpecimenId(String? s) {
  if (s == null) return false;
  final n = normalizeSpecimenId(s);
  return n.length >= 3 && RegExp(r'\d').hasMatch(n);
}

class SpecimenIds {
  const SpecimenIds({this.voucher, this.sampleCode, this.haplotype});

  /// `/specimen_voucher` (BOLD's sample id), `/culture_collection`,
  /// `/bio_material`.
  final String? voucher;

  /// `/isolate`, `/strain`: the code the authors gave the sample.
  final String? sampleCode;

  /// `/haplotype`.
  final String? haplotype;

  static const voucherKeys = ['specimen_voucher', 'culture_collection', 'bio_material'];
  static const sampleKeys = ['isolate', 'strain'];

  /// From qualifier values ([q] returns null when absent).
  factory SpecimenIds.from(String? Function(String key) q) {
    String? first(List<String> keys) {
      for (final k in keys) {
        final v = q(k)?.trim();
        if (v != null && v.isNotEmpty) return v;
      }
      return null;
    }

    return SpecimenIds(voucher: first(voucherKeys), sampleCode: first(sampleKeys), haplotype: first(const ['haplotype']));
  }

  /// The source feature of a GenBank record.
  factory SpecimenIds.fromRecord(GbRecord r) {
    for (final f in r.features) {
      if (f.type == 'source') return SpecimenIds.from(f.q);
    }
    return const SpecimenIds();
  }

  /// NCBI esummary: `subtype` "specimen_voucher|country" and `subname`
  /// "FMNH:282717|Honduras" (values in the same order).
  factory SpecimenIds.fromSummary(String? subtype, String? subname) {
    final keys = (subtype ?? '').split('|');
    final values = (subname ?? '').split('|');
    final map = <String, String>{
      for (var i = 0; i < keys.length && i < values.length; i++)
        if (keys[i].isNotEmpty) keys[i]: values[i],
    };
    return SpecimenIds.from((k) => map[k]);
  }

  bool get isEmpty => voucher == null && sampleCode == null && haplotype == null;

  /// Has an identifier that can join records ([usableSpecimenId]).
  bool get usable => usableSpecimenId(voucher) || usableSpecimenId(sampleCode) || usableSpecimenId(haplotype);

  /// The identifier that names the specimen.
  String? get label => voucher ?? sampleCode ?? haplotype;

  /// "voucher FMNH:282717 · isolate K12".
  String describe({String voucherWord = 'voucher', String sampleWord = 'sample', String haplotypeWord = 'haplotype'}) => [
        if (voucher != null) '$voucherWord $voucher',
        if (sampleCode != null) '$sampleWord $sampleCode',
        if (haplotype != null) '$haplotypeWord $haplotype',
      ].join(' · ');
}

/// One record (or search result) to place in a specimen.
class SpecimenItem {
  const SpecimenItem(this.key, this.species, this.ids, {this.manual});

  /// Accession (records) or NCBI id (search results).
  final String key;
  final String species;
  final SpecimenIds ids;

  /// The specimen the user put it in, by label; it then ignores [ids].
  final String? manual;
}

class Specimen {
  Specimen(this.species, this.label, this.link, this.keys);
  final String species;

  /// Name of the specimen: its voucher, sample code or haplotype as written
  /// in the first record, else that record's accession.
  final String label;
  final SpecimenLink link;

  /// Its records, in the order given.
  final List<String> keys;
}

/// Joins [items] into specimens: within one species, records that share a
/// voucher or sample code (either field: authors write the same code in
/// both) or a haplotype, after [normalizeSpecimenId]; records placed by
/// hand ([SpecimenItem.manual]) stay where the user put them.
List<Specimen> linkSpecimens(List<SpecimenItem> items) {
  String speciesKey(String s) => s.trim().toLowerCase();
  final parent = List.generate(items.length, (i) => i);
  int find(int i) {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  void union(int a, int b) {
    final ra = find(a), rb = find(b);
    if (ra != rb) parent[rb] = ra;
  }

  // Shared identifiers (and manual labels) → first item holding them.
  final firstWith = <String, int>{};
  // Index keys that joined two items, and through which field.
  final joinedBy = <int, Set<SpecimenLink>>{};
  void share(int i, String key, SpecimenLink by) {
    final j = firstWith[key];
    if (j == null) {
      firstWith[key] = i;
      return;
    }
    union(j, i);
    (joinedBy[i] ??= {}).add(by);
    (joinedBy[j] ??= {}).add(by);
  }

  for (final (i, it) in items.indexed) {
    final sp = speciesKey(it.species);
    if (it.manual != null) {
      share(i, '$sp|manual|${it.manual}', SpecimenLink.manual);
      continue;
    }
    final ids = it.ids;
    // Voucher and sample code share one namespace.
    for (final (v, by) in [(ids.voucher, SpecimenLink.voucher), (ids.sampleCode, SpecimenLink.sampleCode)]) {
      if (usableSpecimenId(v)) share(i, '$sp|id|${normalizeSpecimenId(v!)}', by);
    }
    if (usableSpecimenId(ids.haplotype)) share(i, '$sp|hap|${normalizeSpecimenId(ids.haplotype!)}', SpecimenLink.haplotype);
  }

  final groups = <int, List<int>>{};
  for (var i = 0; i < items.length; i++) {
    (groups[find(i)] ??= []).add(i);
  }
  final out = <Specimen>[];
  final used = <String, Set<String>>{};
  for (final members in groups.values) {
    final first = items[members.first];
    final manual = first.manual != null;
    final links = {for (final i in members) ...?joinedBy[i]};
    final link = manual
        ? (first.manual!.startsWith(speciesLinkPrefix) ? SpecimenLink.species : SpecimenLink.manual)
        : members.length == 1 || links.isEmpty
            ? SpecimenLink.none
            : (links.toList()..sort((a, b) => a.index - b.index)).first;
    // The voucher of a member names the specimen, else any identifier.
    String? name;
    for (final i in members) {
      name ??= items[i].ids.voucher;
    }
    for (final i in members) {
      name ??= items[i].ids.label;
    }
    if (manual && name == null && !first.manual!.startsWith('~')) name = first.manual;
    name ??= first.key;
    // Unique inside the species (a specimen split by hand keeps its
    // voucher on both halves).
    final taken = used[speciesKey(first.species)] ??= {};
    var label = name;
    for (var n = 2; !taken.add(normalizeSpecimenId(label)); n++) {
      label = '$name-$n';
    }
    out.add(Specimen(first.species, label, link, [for (final i in members) items[i].key]));
  }
  return out;
}
