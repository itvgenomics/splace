/// Open nomenclature (Sigovini, Keppel & Tagliapietra 2016, Methods Ecol.
/// Evol. 7: 1217–1225): a specimen identified only to genus (or family) is
/// written with a qualifier after the genus — "Boana sp.", "Boana sp. 1",
/// "Boana cf. faber", "Boana aff. faber", "Hylidae sp." — and, to tell
/// such specimens apart, with an identifier of the specimen ("Boana sp.
/// MZUSP 1234").
library;

import 'genbank.dart';

/// Qualifiers of open nomenclature (with or without the dot).
final _qualifier = RegExp(r'^(sp|spp|cf|aff|nr|near|gr|grp|indet|nov|n\.?\s?sp|sp\.?\s?nov)\.?$', caseSensitive: false);

class OpenName {
  const OpenName(this.genus, this.qualifier, this.rest, {required this.toSpecies});

  /// The first word: a genus, or a family ("Hylidae sp.").
  final String genus;

  /// "sp.", "cf.", "aff."… (normalised with its dot); null for a binomial or
  /// a bare genus.
  final String? qualifier;

  /// What follows the qualifier ("1", "faber", "MZUSP 1234").
  final String rest;

  /// A binomial: identified to species.
  final bool toSpecies;

  /// A family name ("Hylidae sp."): its taxonomy is that of the family.
  bool get isFamily => RegExp(r'(idae|aceae|inae)$').hasMatch(genus);
}

/// Reads an organism name: binomial ("Boana faber"), genus only ("Boana",
/// "Boana sp.", "Boana sp. 1") or a qualified one ("Boana cf. faber").
OpenName openName(String organism) {
  final parts = organism.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty) return const OpenName('', null, '', toSpecies: false);
  final genus = parts.first;
  if (parts.length == 1) return OpenName(genus, null, '', toSpecies: false);
  final second = parts[1];
  if (_qualifier.hasMatch(second)) {
    final q = second.replaceAll('.', '').toLowerCase();
    return OpenName(genus, '$q.', parts.skip(2).join(' '), toSpecies: false);
  }
  // A lower-case epithet: a species (subspecies and strains may follow).
  final epithet = RegExp(r'^[a-z][a-z-]+$').hasMatch(second);
  return OpenName(genus, null, parts.skip(1).join(' '), toSpecies: epithet);
}

/// The name is a binomial (identified to species).
bool identifiedToSpecies(String organism) => openName(organism).toSpecies;

/// The names to ask a taxonomy source, from the lowest rank: the name and
/// then its genus for a species; the genus (or family) alone otherwise.
List<String> taxonomyQueries(String organism) {
  final o = openName(organism);
  if (o.genus.isEmpty) return const [];
  if (o.toSpecies) {
    final binomial = '${o.genus} ${o.rest.split(' ').first}';
    return [organism.trim(), if (binomial != organism.trim()) binomial, o.genus];
  }
  return [o.genus];
}

/// The specimen's own code in its source feature (`/specimen_voucher`,
/// `/isolate`, `/strain`), for open-nomenclature names.
String? specimenCode(GbRecord r) {
  for (final f in r.features) {
    if (f.type != 'source') continue;
    for (final q in const ['specimen_voucher', 'isolate', 'strain']) {
      final v = f.q(q)?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
  }
  return null;
}

/// The species of a header for a record named in open nomenclature: the
/// genus, its qualifier ("sp." when there is none) and an identifier of
/// the specimen — its voucher/isolate, or (when [needId]: nothing else in
/// the header tells the samples apart) its accession. Binomials are kept.
String openSpeciesLabel(GbRecord r, {required bool needId}) {
  final name = r.organismName;
  final o = openName(name);
  // A binomial, or no real name (no letters): kept as it is.
  if (o.toSpecies || !RegExp('[A-Za-z]{2}').hasMatch(o.genus)) return name;
  // Without the dot ("Boana sp"): safer in FASTA, PHYLIP and NEXUS names.
  final base = [o.genus, (o.qualifier ?? 'sp.').replaceAll('.', ''), if (o.rest.isNotEmpty) o.rest].join(' ');
  final code = specimenCode(r);
  final id = code ?? (needId ? r.accession : null);
  // An identifier already in the name ("sp. MZUSP 1234") is not repeated.
  if (id == null || base.toLowerCase().contains(id.toLowerCase())) return base;
  return '$base $id';
}
