import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splace/l10n/app_localizations.dart';
import 'package:splace/src/state/ui_text.dart';
import 'package:splace/src/ui/ui_text_l10n.dart';

/// Messages of the controller are written in the user's language.
void main() {
  final pt = lookupAppLocalizations(const Locale('pt'));
  final en = lookupAppLocalizations(const Locale('en'));

  test('step 1, alignment and tree messages in Portuguese', () {
    expect(uiText(pt, const UiText('fetched', 'Fetched 12/13 records · 1 already loaded', ['12', '13', '1'])), '12/13 registros baixados · 1 já carregados');
    expect(uiText(pt, const UiText('fetched', 'Fetched 2/2 records', ['2', '2', '0'])), '2/2 registros baixados');
    expect(uiText(pt, const UiText('alignedDone', 'Aligned 5 of 6 marker(s) (2 from the cache)', ['5', '6', '2'])), '5 de 6 marcador(es) alinhado(s) · 2 do cache');
    expect(uiText(pt, const UiText('treeDone', 'ML tree done · GTR+F+G4 · lnL -1234.5', ['GTR+F+G4', '-1234.5', '0'])), 'Árvore ML concluída · GTR+F+G4 · lnL -1234.5');
    expect(uiText(pt, const UiText('notCoding', '…', ['codon'])), 'não codificador de proteína (ignorado no modo por códons)');
    expect(uiText(en, const UiText('fetched', 'x', ['2', '2', '0'])), 'Fetched 2/2 records');
  });

  test('plain texts and unknown keys stay as they are', () {
    expect(uiText(pt, const UiText.plain('HttpException: NCBI 500')), 'HttpException: NCBI 500');
    expect(uiText(pt, const UiText('somethingNew', 'English text')), 'English text');
  });

  test('saved in projects, also read from the plain strings of older ones', () {
    const t = UiText('loadedFasta', 'Loaded 2 file(s), 30 sequence(s)', ['2', '30']);
    expect(UiText.fromJson(t.toJson()), t);
    expect(UiText.fromJson('Fetched 3/3 records').en, 'Fetched 3/3 records');
  });
}
