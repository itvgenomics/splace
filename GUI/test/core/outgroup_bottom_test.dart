import 'package:flutter_test/flutter_test.dart';
import 'package:splace/src/core/newick.dart';

void main() {
  test('the outgroup is the last child of the root (drawn at the bottom) after ladderizing', () {
    var t = parseNewick('((A:1,B:1):1,(C:1,(D:1,E:1):1):1,O:3);');
    t = rootOnOutgroup(t, ['O']);
    for (final up in [true, false]) {
      ladderize(t, up: up, outgroup: ['O']);
      expect(t.children.last.tips.map((n) => n.name), ['O']);
    }
  });
}
