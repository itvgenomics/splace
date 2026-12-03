import 'package:flutter_test/flutter_test.dart';
import 'package:splace/src/core/bayes_dating.dart';
import 'package:splace/src/core/newick.dart';
import 'package:splace/src/core/tree_progress.dart';

/// MrBayes, MCMCtree and r8s: input files and the reading of their output
/// (the outputs are excerpts of real runs of MrBayes 3.2.10, PAML 4.10.10
/// and r8s 1.81).
void main() {
  group('MrBayes', () {
    test('IQ-TREE models become MrBayes lset/prset', () {
      expect(mrbayesModelFromIqtree('HKY+F+G4'), const MrBayesModel(nst: 2, rates: 'gamma'));
      expect(mrbayesModelFromIqtree('K2P+I'), const MrBayesModel(nst: 2, rates: 'propinv', equalFreqs: true));
      expect(mrbayesModelFromIqtree('GTR+F+I+G4'), const MrBayesModel(nst: 6, rates: 'invgamma'));
      expect(mrbayesModelFromIqtree('SYM+G4'), const MrBayesModel(nst: 6, rates: 'gamma', equalFreqs: true));
      expect(mrbayesModelFromIqtree('JC'), const MrBayesModel(nst: 1, rates: 'equal', equalFreqs: true));
      expect(mrbayesModelFromIqtree('F81+F+I'), const MrBayesModel(nst: 1, rates: 'propinv'));
      expect(mrbayesModelFromIqtree('TIM2+F+G4'), isNull);
      expect(mrbayesModelFromIqtree('GTR+F+R4'), isNull);
    });

    test('the NEXUS has the partitions, models and MCMC settings', () {
      final nex = mrbayesNexus(
        alignment: [('A_1', 'ACGT--'), ('B.2', 'ACGA??'), ('C-3', 'ACGTTA')],
        options: const MrBayesOptions(generations: 20000, sampleFreq: 100, outgroup: ['C-3']),
        partitions: [
          MbPartition('COI_pos1', r'1-6\3', mrbayesModelFromIqtree('HKY+F+G4')!),
          MbPartition('COI_pos2', r'2-6\3', mrbayesModelFromIqtree('K2P+I')!),
          MbPartition('16S', '3-6', mrbayesModelFromIqtree('GTR+F+I+G4')!),
        ],
      );
      expect(nex, contains('dimensions ntax=3 nchar=6;'));
      expect(nex, contains(r'charset COI_pos1 = 1-6\3;'));
      expect(nex, contains('charset p_16S = 3-6;'));
      expect(nex, contains('partition splace = 3: COI_pos1, COI_pos2, p_16S;'));
      expect(nex, contains('lset applyto=(2) nst=2 rates=propinv;\n  prset applyto=(2) statefreqpr=fixed(equal);'));
      expect(nex, contains('lset applyto=(3) nst=6 rates=invgamma;'));
      expect(nex, contains('outgroup C-3;'));
      expect(nex, contains('mcmcp ngen=20000 nruns=2 nchains=4'));
      expect(nex, contains('sumt conformat=simple;'));
    });

    test('progress, convergence and consensus are read', () {
      expect(mrbayesGeneration('       1000 -- (-5438.009) [-5271.114] (-5316.792) * (-5178.137) -- 0:00:19'), 1000);
      expect(mrbayesGeneration('      Average standard deviation of split frequencies: 0.107556'), isNull);
      expect(mrbayesAsdsf('      Average standard deviation of split frequencies: 0.107556'), 0.107556);
      const log = '''
      20000 -- (-5150.1) [-5149.5] * (-5155.2) -- 0:00:00
      Average standard deviation of split frequencies: 0.012
   Summary statistics for partitions with frequency >= 0.10 in at least one run:
       Average standard deviation of split frequencies = 0.006127
       Maximum standard deviation of split frequencies = 0.019216
       Average PSRF for parameter values (excluding NA and >10.0) = 1.002
       Maximum PSRF for parameter values = 1.013
   Estimated marginal likelihoods for runs sampled in files
      Run   Arithmetic mean   Harmonic mean
   --------------------------------------
        1     -5148.20         -5162.33
        2     -5147.91         -5161.97
   --------------------------------------
      TOTAL   -5148.04         -5162.17
''';
      const pstat =
          '[ID: 1]\nParameter\tMean\tVariance\tLower\tUpper\tMedian\tminESS\tavgESS\tPSRF\n'
          'TL{all}\t4.8e-01\t8.7e-03\t3.4e-01\t6.6e-01\t4.7e-01\t2.116704e+02\t6.4e+02\t1.0\n'
          'kappa{2}\t2.4e+01\t5.5e+01\t1.2e+01\t4.0e+01\t2.3e+01\t5.868011e+02\t7.2e+02\t1.0\n';
      final s = parseMrBayes(log, pstat: pstat);
      expect(s.asdsf, 0.006127);
      expect(s.maxPsrf, 1.013);
      expect(s.minEss, closeTo(211.67, 0.01));
      expect(s.marginalLnL, -5162.17);
      expect(s.generations, 20000);
      expect(s.converged, isTrue);

      const conTre = '''
#NEXUS
begin trees;
	translate
		1	Sel_DPND,
		2	Sel_brev,
		3	Sel_brow,
		4	Sel_vomer
		;
   tree con_50_majrule = (3:2.2e-02,4:2.3e-02,(1:7.9e-04,2:1.9e-03)0.884:4.4e-03);
   tree con_50_majrule = (3:2.2e-02,4:2.3e-02,(1:7.9e-04,2:1.9e-03):4.4e-03);
end;''';
      final nwk = mrbayesConsensusNewick(conTre)!;
      expect(nwk, '(Sel_brow:2.2e-02,Sel_vomer:2.3e-02,(Sel_DPND:7.9e-04,Sel_brev:1.9e-03)0.884:4.4e-03);');
      final t = parseNewick(nwk);
      expect(t.tips.map((x) => x.name), containsAll(['Sel_DPND', 'Sel_vomer']));
      expect(t.nodes.firstWhere((n) => n.label == '0.884').support, closeTo(88.4, 1e-9));
    });
  });

  group('dating input', () {
    final ml = parseNewick('(A:0.10,(B:0.05,C:0.06)90:0.02,(D:0.20,E:0.21)100:0.03);');

    test('the tree is rooted on the outgroup and made binary', () {
      final t = datingTree(ml, outgroup: ['D', 'E']);
      expect(t.children.length, 2);
      expect(t.nodes.every((n) => n.isTip || n.children.length == 2), isTrue);
      expect(t.nodes.every((n) => n.label == null), isTrue);
      expect(mrcaOf(t, ['D', 'E'])!.parent, same(t));
      expect(mrcaOf(t, ['B', 'C'])!.tipCount, 2);
    });

    test('MCMCtree tree: bounds in its time unit, root maximum', () {
      final t = datingTree(ml, outgroup: ['D', 'E']);
      final tree = mcmctreeTree(t, [
        const Calibration(name: 'BC', tips: ['B', 'C'], minAge: 5, maxAge: 12),
        const Calibration(name: 'ABC', tips: ['A', 'C'], minAge: 15),
      ], rootMaxAge: 60);
      expect(tree, startsWith('5 1\n'));
      expect(tree, contains("(B,C)'B(0.05,0.12)'"));
      expect(tree, contains("'L(0.15)'"));
      expect(tree.trim(), endsWith(")'<0.6';"));
      expect(
        () => mcmctreeTree(t, const [
          Calibration(name: 'x', tips: ['B', 'C'], minAge: 5),
        ]),
        throwsArgumentError,
      );
      expect(mcmctreeBound(const Calibration(name: 'f', tips: ['A', 'B'], minAge: 10, maxAge: 10), 100), "'B(0.099,0.101)'");
    });

    test('MCMCtree control file and the rate prior', () {
      final t = datingTree(ml, outgroup: ['D', 'E']);
      expect(meanRootToTip(t), greaterThan(0));
      expect(
        rootAgeGuess(t, const [
          Calibration(name: 'r', tips: ['A', 'D'], minAge: 40, maxAge: 60),
        ], null),
        50,
      );
      final ctl = mcmctreeCtl(o: const McmctreeOptions(), usedata: 2, rateMean: 0.25);
      expect(ctl, contains('usedata = 2 in.BV'));
      expect(ctl, contains('rgene_gamma = 2 8 1'));
      expect(ctl, contains('BDparas = 1 1 0.1 C'));
      expect(ctl, contains('clock = 2'));
      expect(mcmctreePhylip([('A', 'ACGT'), ('B', 'AC-T')]), ' 2 4\nA  ACGT\nB  AC-T\n');
    });

    test('r8s NEXUS: mrca, fixage and constrain; refuses no maximum', () {
      final t = datingTree(ml, outgroup: ['D', 'E']);
      final nex = r8sNexus(
        rooted: t,
        nsites: 600,
        o: const R8sOptions(),
        crossValidate: true,
        calibrations: const [
          Calibration(name: 'root', tips: ['A', 'D'], minAge: 50, maxAge: 50),
          Calibration(name: 'BC', tips: ['B', 'C'], minAge: 5, maxAge: 12),
        ],
      );
      expect(nex, contains('blformat lengths=persite nsites=600 ulrate=no round=yes;'));
      expect(nex, contains('fixage taxon=root age=50;'));
      expect(nex, contains('constrain taxon=BC min_age=5 max_age=12;'));
      expect(RegExp(r'mrca BC [BC] [BC];').hasMatch(nex), isTrue);
      expect(nex, contains('crossv=yes cvstart=-1.0 cvinc=0.5 cvnum=8;'));
      final dated = r8sNexus(
        rooted: t,
        nsites: 600,
        o: const R8sOptions(),
        smoothing: 0.32,
        calibrations: const [
          Calibration(name: 'root', tips: ['A', 'D'], minAge: 50, maxAge: 50),
        ],
      );
      expect(dated, contains('set smoothing=0.32;'));
      expect(dated, contains('describe plot=chrono_description;'));
      expect(
        () => r8sNexus(
          rooted: t,
          nsites: 600,
          o: const R8sOptions(),
          calibrations: const [
            Calibration(name: 'm', tips: ['B', 'C'], minAge: 5),
          ],
        ),
        throwsArgumentError,
      );
    });
  });

  group('dating output', () {
    test('MCMCtree summary and FigTree tree in Ma', () {
      const out = '''
Posterior means (95% Equal-tail CI) (95% HPD CI) HPD-CI-width
t_n15          0.1846 ( 0.1422,  0.2092) ( 0.1463,  0.2106)  0.0644
t_n16          0.1745 ( 0.1291,  0.2033) ( 0.1332,  0.2049)  0.0717
mu             0.4831 ( 0.3229,  0.6842) ( 0.3167,  0.6592)  0.3424
sigma2         0.3853 ( 0.1710,  0.6699) ( 0.1427,  0.6323)  0.4896
lnL          -14.9976 (-24.1060, -8.2360) (-23.9320, -8.1490) 15.7830
mean	0.1846	0.1745	0.4831	0.3853	-14.9976
Eff 	0.7609	0.7119	0.5511	0.4429	0.5741
''';
      final s = parseMcmctree(out);
      expect(s.ages.length, 2);
      expect(s.root!.mean, closeTo(18.46, 1e-9));
      expect(s.root!.low, closeTo(14.63, 1e-9));
      expect(s.mu, 0.4831);
      expect(s.sigma2, 0.3853);
      expect(s.minEff, 0.4429);
      const fig =
          '#NEXUS\nBEGIN TREES;\n\n\tUTREE 1 = ((A: 0.048860, B: 0.048860) [&95%HPD={0.0159793, 0.0863217}]: 0.017976, C: 0.066837) [&95%HPD={0.1463, 0.2106}];\n\nEND;\n';
      final nwk = mcmctreeDatedNewick(fig)!;
      expect(nwk, '((A:4.886,B:4.886)1.60-8.63:1.7976,C:6.6837)14.63-21.06;');
      expect(rootAge(nwk), closeTo(6.6837, 1e-6));
      expect(mcmctreeProgress(' 21% 0.39 0.31 -15.02 22% 0.39 0.31 -15.01'), 0.22);
    });

    test('r8s cross-validation and chronogram', () {
      const cv = '''
log10
smooth	smooth		Sq Error	Chi Square Error
--------------------------------------------------------------------------------
 -1.00	   0.1		505925.07	1924.23	(Failed)
 -0.50	  0.32		429630.18	1925.73	(Good)
  0.00	     1		394975.26	1959.17	(Good)
  2.00	 1e+02		501052.31	2099.11	(Good)
********************************************************************************
Optimum:  -0.50	  0.32		429630.18	1925.73
''';
      final r = parseR8sCrossValidation(cv);
      expect(r.rows.length, 4);
      expect(r.rows.first.ok, isFalse);
      expect(r.rows.last.smoothing, 100);
      expect(r.optimum, 0.32);
      const log = '''
	PASSED    PASSED    PASSED
Estimated ages and substitution rates for tree splace
Reconstruction method: Penalized likelihood
  Mean    = 0.007022
  Ratio   =  45.86
[TREE DESCRIPTION of tree splace]

tree splace = ((A:14.215031,B:14.215031):3.78,C:18.0);
[RATO DESCRIPTION of tree splace]

tree splace = ((A:0.004,B:0.003):0.002,C:0.001);
''';
      final d = parseR8s(log);
      expect(d.passed, isTrue);
      expect(d.method, 'Penalized likelihood');
      expect(d.chronogram, '((A:14.215031,B:14.215031):3.78,C:18.0);');
      expect(d.ratogram, startsWith('((A:0.004'));
      expect(d.rateMean, 0.007022);
      expect(rootAge(d.chronogram!), closeTo(18.0, 1e-6));
      final failed = parseR8s('\tFAILED(2) FAILED(2)\nReconstruction method: Langley-Fitch (clock)\n');
      expect(failed.passed, isFalse);
      expect(failed.method, contains('Langley'));
    });
  });

  test('long charset names (merged ModelFinder subsets) become p<i>', () {
    final long = 'ATP6_pos1_CYTB_pos1_ND1_pos1_ND2_pos1_ND3_pos1_ND4_pos1_ND4L_pos1_ND5_pos1_ND6_pos1';
    expect(mrbayesCharsetNames([long, 'ND6_pos3', 'ND6_pos3']), ['p1', 'ND6_pos3', 'p3']);
    final nex = mrbayesNexus(
      alignment: [('a', 'ACGTAC'), ('b', 'ACGTAA'), ('c', 'ACCTAC'), ('d', 'ACGTTC')],
      options: const MrBayesOptions(),
      partitions: [MbPartition(long, '1-6\\3', const MrBayesModel()), const MbPartition('ND6_pos3', '2-6\\3', MrBayesModel())],
    );
    expect(nex, contains('charset p1 = '));
    expect(nex, contains('[p1: $long]'));
    expect(nex, contains('partition splace = 2: p1, ND6_pos3;'));
  });

  test('MrBayes progress: generations, ASDSF and summaries', () {
    final t = TreeProgress(stages: [TreeStage.prepare, TreeStage.search, TreeStage.support, TreeStage.finish], generations: 10000);
    t.add('   Running Markov chain');
    expect(t.stage, TreeStage.search);
    t.add('      5000 -- [-2875.12] (-2880.33) * [-2879.10] (-2884.01) -- 0:00:10');
    expect(t.generation, 5000);
    expect(t.fraction, closeTo(0.02 / 1.0 + 0.85 * 0.5, 0.05));
    t.add('      Average standard deviation of split frequencies: 0.012345');
    expect(t.asdsf, closeTo(0.012345, 1e-9));
    t.add('   Summarizing parameters in files splace.run1.p and splace.run2.p');
    expect(t.stage, TreeStage.support);
  });
}
