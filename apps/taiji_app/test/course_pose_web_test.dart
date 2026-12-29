import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/domain/course_pose.dart';

Map<String, dynamic> reference(List<List<double?>> poses) => {
  'version': 4,
  'clips': [
    for (var i = 0; i < poses.length; i++)
      {
        'start': i * 0.225,
        'poses': [
          for (var n = 0; n < 3; n++) {'directions': poses[i]},
        ],
      },
  ],
};
void main() {
  test('identical poses score 100 while 45 degree mismatch scores 50', () {
    final zero = List<double?>.filled(12, 0);
    final r = CoursePoseReference.fromJson(reference([zero, zero, zero]));
    expect(r.score([zero, zero, zero], [0.45, 0.675, 0.9])?.score, 100);
    final quarter = List<double?>.filled(12, math.pi / 4);
    expect(r.score([quarter, quarter, quarter], [0.45, 0.675, 0.9])?.score, 50);
  });
  test('missing legs or out of range video time has no score', () {
    final zero = List<double?>.filled(12, 0),
        live = List<double?>.filled(12, 0)..fillRange(8, 12, null);
    final r = CoursePoseReference.fromJson(reference([zero, zero, zero]));
    expect(r.score([live, live, live], [0.45, 0.675, 0.9]), null);
    expect(r.score([zero, zero, zero], [99, 99, 99]), null);
  });
  test(
    'a shoulder reference reversal between samples invalidates the score',
    () {
      final zero = List<double?>.filled(12, 0),
          flip = List<double?>.filled(12, 0)..[6] = math.pi;
      final r = CoursePoseReference.fromJson(
        reference([zero, flip, zero, zero, zero]),
      );
      expect(r.score([zero, zero, zero], [0.45, 1.125, 1.35]), null);
    },
  );
  test('counter requires stable low raised low and discards interrupted half cycle', () {
    final counter = PoseCycleCounter();
    for (final phase in ['low', 'raised', 'low']) {
      final t = phase == 'raised'
          ? 0.8
          : counter.cycles == 0 && counter.lastTime < 0
          ? 0.0
          : 1.6;
      counter.update(phase, t);
      counter.update(phase, t + 0.4);
    }
    expect(counter.cycles, 1);
    counter.update('raised', 2.4);
    counter.update('raised', 2.8);
    counter.update(null, 2.9);
    counter.update('low', 3);
    counter.update('low', 3.4);
    expect(counter.cycles, 1);
  });
}
