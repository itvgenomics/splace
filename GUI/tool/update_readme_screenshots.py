"""Copies the screenshots of test/screenshots_test.dart to the names the
main README uses (GUI/screenshots/<name>.png).

    SPLACE_SCREENSHOTS=build/shots_readme SPLACE_NETWORK=1 flutter test test/screenshots_test.dart
    python3 tool/update_readme_screenshots.py build/shots_readme
"""
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# README name -> name written by screenshots_test.dart.
NAMES = {
    '00_welcome': '01_splash',
    '00b_external_tools': '03a_tools',
    '00c_display_settings': '03b_settings',
    '01a_load_genomes': '02_load',
    '01b_load_markers': '02f_marker_search',
    '01c_review_genomes': '02c_review',
    '01d_download_progress': '02d_progress_modal',
    '01e_ncbi_api_key': '02a_api_key',
    '02a_records_taxonomy': '04_records',
    '02b_records_table': '04d_records_table',
    '03_feature_types': '05_feature_types',
    '04a_select_markers': '06_markers',
    '04b_presence_heatmap': '06b_heatmap',
    '04c_length_heatmap': '06c_length_heatmap',
    '05a_header_and_type': '07_alignment',
    '05c_mafft_settings': '07c_mafft',
    '05d_alignment_progress': '07d_alignment_modal',
    '05d_trim_prompt': '08_trim_prompt',
    '05e_trimming': '11d_codon_example',
    '05f_alignment_results': '08b_results_viewer',
    '06a_saturation_settings': '09_saturation',
    '06b_saturation_plots': '09b_saturation_heatmap',
    '07_concatenate': '11_concat',
    '08a_iqtree': '12_inference',
    '08b_raxml': '12b_raxml',
    '08d_runs': '12c_run_both',
    '09a_tree_preview': '14_tree',
    '09b_tree_editor': '14a_tree_editor',
    '09c_tree_colours': '14c_tree_colours',
    '09d_tree_circular': '14i_tree_circular',
    '09e_tree_compare': '14h_tree_compare',
    '09f_how_to_cite': '15b_cite_references',
    '10_dark_portuguese': '13_dark_pt',
}


def main(shots: Path) -> None:
    missing = []
    for readme, test in NAMES.items():
        src = shots / f'{test}.png'
        if not src.exists():
            missing.append(test)
            continue
        shutil.copyfile(src, ROOT / 'screenshots' / f'{readme}.png')
        print(f'{test}.png -> screenshots/{readme}.png')
    if missing:
        sys.exit(f'Not found in {shots}: {", ".join(missing)}')


if __name__ == '__main__':
    main(Path(sys.argv[1]))
