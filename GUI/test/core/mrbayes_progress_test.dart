import 'package:flutter_test/flutter_test.dart';
import 'package:splace/src/core/tree_progress.dart';

void main() {
  test('MrBayes: the end of ModelFinder is not the end of the run', () {
    final p = TreeProgress(
      stages: const [TreeStage.prepare, TreeStage.modelFinder, TreeStage.search, TreeStage.support, TreeStage.finish],
      generations: 100000,
    );
    for (final l in [
      'ModelFinder will test up to 24 DNA models (sample size: 1500) ...',
      'Best-fit model: GTR+F+I+G4 chosen according to BIC',
      'Total wall-clock time used: 2.1 seconds (0h:0m:2s)',
      'Analysis results written to:',
      'Date and Time: Fri Dec  4 10:00:00 2026',
    ]) {
      p.add(l);
    }
    expect(p.fraction, lessThan(0.15), reason: 'only ModelFinder is done');
    p.add('      50000 -- (-5438.0) (-5440.1) * (-5436.2) (-5439.9) -- 0:01:00');
    expect(p.fraction, inInclusiveRange(0.4, 0.6));
    p.add('   Analysis completed in 2 mins 3 seconds');
    expect(p.fraction, greaterThan(0.9));
  });
}
