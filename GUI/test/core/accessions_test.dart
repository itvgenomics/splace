import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splace/src/core/accessions.dart';
import 'package:splace/src/core/genbank.dart';
import 'package:splace/src/ui/widgets/accession_field.dart';

void main() {
  test('accessions are put one per line, without blank lines or special characters', () {
    expect(normalizeAccessions('NC_024026.1, KJ184305.1;KJ556976.1'), 'NC_024026.1\nKJ184305.1\nKJ556976.1');
    expect(normalizeAccessions('\r\n\n  NC_024026.1 \t\r\n\r\n\nKJ184305.1\n\n'), 'NC_024026.1\nKJ184305.1');
    // Any other character separates too (pasted from a table or a list).
    expect(normalizeAccessions('• NC_024026.1 (Caranx hippos) | KJ184305.1#'), 'NC_024026.1\nCaranx\nhippos\nKJ184305.1');
    expect(normalizeAccessions('KJ18-4305'), 'KJ18\n4305');
    // While typing, Enter at the end starts a new line.
    expect(normalizeAccessions('NC_024026.1\n', keepTrailingBreak: true), 'NC_024026.1\n');
    expect(normalizeAccessions('NC_024026.1\n\n', keepTrailingBreak: true), 'NC_024026.1\n');
    expect(normalizeAccessions(' , ;'), '');
  });

  test('accession numbers', () {
    for (final a in ['NC_024026.1', 'KJ184305.1', 'KJ184305', 'MN123456.2', 'NZ_CP012345.1', 'JAAXYZ010000001.1', 'AB123456']) {
      expect(isAccession(a), isTrue, reason: a);
    }
    for (final a in ['Caranx', '4305', 'KJ18', 'NC_', '2216740843', 'KJ184305.', 'KJ.184305']) {
      expect(isAccession(a), isFalse, reason: a);
    }
  });

  test('the check numbers invalid and repeated lines', () {
    final c = checkAccessions('NC_024026.1\nCaranx\nKJ184305.1\nnc_024026.1\n4305\n');
    expect(c.lines, ['NC_024026.1', 'Caranx', 'KJ184305.1', 'nc_024026.1', '4305', '']);
    expect(c.invalid, [2, 5]);
    expect(c.duplicates, {4});
    expect(c.count, 5);
    expect(c.unique, ['NC_024026.1', 'KJ184305.1']);
    expect(c.ok, isFalse);
    final fixed = checkAccessions('NC_024026.1\nKJ184305.1\nNC_024026.1');
    expect(fixed.ok, isTrue);
    expect(fixed.unique, ['NC_024026.1', 'KJ184305.1']);
    expect(checkAccessions('').ok, isFalse);
  });

  test('the formatter keeps the caret after the same characters', () {
    final f = AccessionInputFormatter();
    TextEditingValue edit(String old, String text, int caret) => f.formatEditUpdate(
        TextEditingValue(text: old), TextEditingValue(text: text, selection: TextSelection.collapsed(offset: caret)));
    // A comma typed after an accession: a new line, caret on it.
    var v = edit('NC_024026.1', 'NC_024026.1,', 12);
    expect(v.text, 'NC_024026.1\n');
    expect(v.selection.baseOffset, 12);
    // A paste in the middle.
    v = edit('NC_024026.1\nMN123456.1', 'NC_024026.1\nKJ184305.1, KJ556976.1\nMN123456.1', 34);
    expect(v.text, 'NC_024026.1\nKJ184305.1\nKJ556976.1\nMN123456.1');
    expect(v.text.substring(0, v.selection.baseOffset), 'NC_024026.1\nKJ184305.1\nKJ556976.1');
    // A blank line typed is not kept.
    v = edit('NC_024026.1\n', 'NC_024026.1\n\n', 13);
    expect(v.text, 'NC_024026.1\n');
    expect(v.selection.baseOffset, 12);
    // A spreadsheet copy ends with a line break: not kept from a paste.
    const sheet = 'OQ645757\tOQ645970\tOQ750709\r\nOQ645748\tOQ645965\t\r\n';
    v = edit('', sheet, sheet.length);
    expect(v.text, 'OQ645757\nOQ645970\nOQ750709\nOQ645748\nOQ645965');
    expect(v.selection.baseOffset, v.text.length);
  });

  test('records remember the option of step 1 that loaded them', () {
    GbRecord rec(String source) => GbRecord(accession: 'A1', organism: '', lineage: '', definition: '', features: const [], sequence: '', source: source);
    expect(GbRecord.fromJson((rec('ncbi')..loadedBy = '1b').toJson()).loadedBy, '1b');
    // Older projects: files came from 1c; NCBI records cannot be told apart.
    expect(GbRecord.fromJson(rec('file').toJson()).loadedBy, '1c');
    expect(GbRecord.fromJson(rec('ncbi').toJson()).loadedBy, isNull);
  });
}
