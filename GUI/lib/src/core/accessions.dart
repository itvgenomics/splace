/// The accession list of step 1b: one NCBI accession number per line,
/// however the user typed or pasted them.
library;

/// One NCBI nucleotide accession: 1–6 letters, an optional RefSeq prefix
/// (`NC_`, `NZ_CP`), 4+ digits and an optional version.
final accessionLinePattern = RegExp(r'^[A-Za-z]{1,6}(?:_[A-Za-z]{0,4})?\d{4,}(?:\.\d+)?$');

bool isAccession(String s) => accessionLinePattern.hasMatch(s);

/// Anything but a letter, a digit, `_` or `.` separates two accessions.
final _separators = RegExp(r'[^A-Za-z0-9_.]+');

/// [text] with one entry per line: every run of separators (spaces,
/// commas, tabs, line breaks, any other character) becomes one line break,
/// so there are no blank lines. A final line break is kept only when
/// [keepTrailingBreak] (the user is starting a new line).
String normalizeAccessions(String text, {bool keepTrailingBreak = false}) {
  var s = text.replaceAll(_separators, '\n');
  if (s.startsWith('\n')) s = s.substring(1);
  if (!keepTrailingBreak && s.endsWith('\n')) s = s.substring(0, s.length - 1);
  return s;
}

/// The lines of an accession list and what is wrong with them.
class AccessionCheck {
  AccessionCheck._(this.lines, this.invalid, this.duplicates);

  /// Every line, numbered from 1 (the last may be empty while typing).
  final List<String> lines;

  /// Line numbers (1-based) that are not accession numbers.
  final List<int> invalid;

  /// Line numbers (1-based) that repeat an earlier line.
  final Set<int> duplicates;

  /// The accessions to fetch, each once, in order.
  List<String> get unique {
    final seen = <String>{};
    return [for (final l in lines) if (l.isNotEmpty && isAccession(l) && seen.add(l.toUpperCase())) l];
  }

  int get count => lines.where((l) => l.isNotEmpty).length;

  /// Something to fetch and nothing invalid.
  bool get ok => invalid.isEmpty && unique.isNotEmpty;
}

AccessionCheck checkAccessions(String text) {
  final lines = normalizeAccessions(text, keepTrailingBreak: true).split('\n');
  final invalid = <int>[];
  final duplicates = <int>{};
  final seen = <String>{};
  for (final (i, l) in lines.indexed) {
    if (l.isEmpty) continue;
    if (!isAccession(l)) {
      invalid.add(i + 1);
    } else if (!seen.add(l.toUpperCase())) {
      duplicates.add(i + 1);
    }
  }
  return AccessionCheck._(lines, invalid, duplicates);
}
