import '../../l10n/app_localizations.dart';
import '../state/ui_text.dart';

/// [t] in the user's language (its English text for keys this does not
/// know, and for plain texts such as error messages).
String uiText(AppLocalizations l10n, UiText t) {
  String n(int i) => t.arg(i);
  int k(int i) => t.intArg(i);
  String dup(int i) => k(i) > 0 ? ' · ${l10n.uiAlreadyLoaded(n(i))}' : '';
  String cache(int i) => k(i) > 0 ? ' · ${l10n.uiFromCache(n(i))}' : '';
  return switch (t.key) {
    'fetched' => '${l10n.uiFetched(n(0), n(1))}${dup(2)}',
    'loadedFiles' => '${l10n.uiLoadedFiles(n(0), n(1))}${dup(2)}',
    'noGenBankRecords' => l10n.uiNoGenBankRecords,
    'loadedFasta' => l10n.uiLoadedFasta(n(0), n(1)),
    'noGenomes' => l10n.uiNoGenomes(n(0)),
    'foundGenomes' => l10n.uiFoundGenomes(n(0), n(1)),
    'noMarkers' => l10n.uiNoMarkers(n(0), n(1)),
    'foundMarkers' => [
        l10n.uiFoundMarkers(n(0), n(1)),
        if (n(4) == 'ok') l10n.uiBoldFound(n(2), n(3)),
        if (n(4) == 'failed') l10n.uiBoldFailed,
      ].join(' · '),
    'taxonomyDone' => [
        l10n.uiTaxonomyDone(n(0), n(1)),
        if (k(2) > 0) '${l10n.uiTaxonomyMissing(n(2))}${n(3) == '1' ? ' (${l10n.uiSalveBrazil})' : ''}',
        if (k(4) < k(5)) l10n.uiUniqueNames(n(4), n(5)),
      ].join(' · '),
    'speciesIdDone' => [l10n.uiSpeciesIdDone(n(0), n(1)), if (k(2) > 0) l10n.uiReused(n(2))].join(' · '),
    'barcodesDone' => l10n.uiBarcodesDone(n(0), n(1), n(2)),
    'alignedDone' => '${l10n.uiAlignedDone(n(0), n(1))}${cache(2)}',
    'trimmedDone' => '${l10n.uiTrimmedDone(n(0), n(1))}${cache(2)} — '
        '${k(0) > 0 && k(3) == 0 ? l10n.uiNothingTrimmed : l10n.uiColumnsRemoved(n(3))}',
    'saturationWhole' => l10n.uiSaturationWhole(n(0), n(1)),
    'saturationRec' => l10n.uiRecommendation(switch (n(0)) {
        'keepAll' => l10n.metaSatKeep,
        'excludePositions' => l10n.metaSatExclude(n(1)),
        'useAminoAcids' => l10n.metaSatAmino,
        _ => l10n.verdictInsufficient,
      }),
    'matrixDone' => l10n.uiMatrixDone(n(0), n(1), n(2)),
    'treeDone' => [
        l10n.uiTreeDone,
        if (n(0).isNotEmpty) n(0),
        if (n(1).isNotEmpty) 'lnL ${n(1)}',
        if (k(2) > 0) l10n.uiBootstraps(n(2)),
      ].join(' · '),
    'bothDone' => l10n.uiBothDone,
    'bothOneFailed' => l10n.uiOneFailed,
    'mrbayesDone' => [l10n.uiMrbayesDone, if (n(0).isNotEmpty) 'ASDSF ${n(0)}'].join(' · '),
    'datingDone' => l10n.uiDatingDone(n(0), n(1)),
    'delimDone' => [l10n.uiDelimDone(n(0)), if (k(1) > 0) l10n.uiFailedN(n(1))].join(' · '),
    'notCoding' => l10n.uiNotCoding(n(0) == 'codon' ? l10n.uiModeCodon : l10n.uiModeAmino),
    'checkingFrame' => l10n.uiCheckingFrame,
    'cdsValidation' => l10n.uiCdsValidation,
    'backTranslation' => l10n.uiBackTranslation,
    'readingTrimmed' => l10n.uiReadingTrimmed,
    'speciesN' => l10n.uiSpeciesN(n(0)),
    'seqLen' => l10n.uiSeqLen(n(0), n(1), n(2)),
    _ => t.en,
  };
}
