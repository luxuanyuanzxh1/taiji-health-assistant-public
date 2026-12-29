import 'dart:math' as math;

class PoseScore {
  const PoseScore(this.score, this.parts);
  final int score;
  final Map<String, int> parts;
}

class _PoseClip {
  const _PoseClip(this.start, this.pose);
  final double start;
  final List<double?> pose;
}

class CoursePoseReference {
  CoursePoseReference.fromJson(Map<String, dynamic> value)
    : spacing = (value['version'] as num) >= 4 ? 0.225 : 0.45,
      _clips = (value['clips'] as List).map((raw) {
        final row = raw as Map, poses = row['poses'] as List;
        return _PoseClip(
          (row['start'] as num).toDouble(),
          (((poses.last as Map)['directions']) as List)
              .map((v) => (v as num?)?.toDouble())
              .toList(),
        );
      }).toList()..sort((a, b) => a.start.compareTo(b.start));
  final double spacing;
  final List<_PoseClip> _clips;
  PoseScore? score(List<List<double?>> live, List<double> times) {
    if (live.length != 3 || times.length != 3 || _clips.isEmpty) return null;
    final selected = <_PoseClip>[];
    for (final time in times) {
      if (!time.isFinite) return null;
      var nearest = _clips.first;
      for (final clip in _clips) {
        if ((clip.start + 2 * spacing - time).abs() <
            (nearest.start + 2 * spacing - time).abs()) {
          nearest = clip;
        }
      }
      if ((nearest.start + 2 * spacing - time).abs() > 0.45 * 0.75) return null;
      selected.add(nearest);
    }
    final first = selected.map((c) => c.start).reduce(math.min),
        last = selected.map((c) => c.start).reduce(math.max);
    final between = _clips
        .where((c) => c.start >= first && c.start <= last)
        .toList();
    for (var i = 1; i < between.length; i++) {
      for (final index in [6, 7]) {
        final a = between[i - 1].pose[index], b = between[i].pose[index];
        if (a != null && b != null && _delta(a, b) > math.pi / 2) return null;
      }
    }
    final parts = <String, int>{};
    for (var region = 0; region < 3; region++) {
      final segments = <(int, double)>[];
      for (var k = region * 4; k < region * 4 + 4; k++) {
        var sum = 0.0, count = 0;
        for (var n = 0; n < 3; n++) {
          final actual = live[n][k], demo = selected[n].pose[k];
          if (actual != null && demo != null) {
            sum += _delta(actual, demo);
            count++;
          }
        }
        if (count == 3) segments.add((k - region * 4, sum / 3));
      }
      if (segments.length < 2) continue;
      if (region != 1 &&
          !(segments.any((s) => s.$1 < 2) && segments.any((s) => s.$1 >= 2))) {
        continue;
      }
      final mean = segments.fold(0.0, (a, b) => a + b.$2) / segments.length;
      parts[['arms', 'torso', 'legs'][region]] =
          (100 * math.max(0, 1 - mean / (math.pi / 2))).round();
    }
    if (!parts.containsKey('torso') || !parts.containsKey('legs')) return null;
    return PoseScore(
      (parts.values.reduce((a, b) => a + b) / parts.length).round(),
      parts,
    );
  }
}

double _delta(double a, double b) =>
    math.atan2(math.sin(a - b), math.cos(a - b)).abs();

List<double?>? poseDirections(List<dynamic> landmarks, double aspect) {
  if (landmarks.length < 29 || aspect <= 0) return null;
  const pairs = [
    (11, 13),
    (13, 15),
    (12, 14),
    (14, 16),
    (23, 11),
    (24, 12),
    (11, 12),
    (23, 24),
    (23, 25),
    (25, 27),
    (24, 26),
    (26, 28),
  ];
  bool usable(Map p) =>
      (p['visibility'] as num? ?? 0) >= 0.55 &&
      (p['presence'] as num? ?? 0) >= 0.55 &&
      (p['x'] as num) > 0.015 &&
      (p['x'] as num) < 0.985 &&
      (p['y'] as num) > 0.015 &&
      (p['y'] as num) < 0.985;
  final angles = <double?>[];
  for (final (a, b) in pairs) {
    final p = landmarks[a] as Map, q = landmarks[b] as Map;
    if (!usable(p) || !usable(q)) {
      angles.add(null);
      continue;
    }
    final dx = ((q['x'] as num) - (p['x'] as num)) * aspect,
        dy = (q['y'] as num) - (p['y'] as num);
    angles.add(
      math.sqrt(dx * dx + dy * dy) > 0.012 ? math.atan2(dy, dx) : null,
    );
  }
  if (angles.sublist(4, 8).whereType<double>().length < 2 ||
      !angles.sublist(8, 10).any((v) => v != null) ||
      !angles.sublist(10, 12).any((v) => v != null)) {
    return null;
  }
  return angles;
}

class PoseCycleCounter {
  int cycles = 0;
  bool _ready = false, _raised = false;
  String? _candidate;
  double _since = 0, lastTime = -1;
  void update(String? phase, double time) {
    if (lastTime >= 0 && (time <= lastTime || time - lastTime > 0.6)) reset();
    lastTime = time;
    if (phase == null) {
      reset();
      return;
    }
    if (_candidate != phase) {
      _candidate = phase;
      _since = time;
      return;
    }
    if (time - _since < 0.35) return;
    if (phase == 'low') {
      if (_ready && _raised) {
        cycles++;
        _raised = false;
      }
      _ready = true;
    } else if (phase == 'raised' && _ready) {
      _raised = true;
    }
  }

  void reset() {
    _ready = false;
    _raised = false;
    _candidate = null;
    lastTime = -1;
  }
}

class CoursePoseTracker {
  CoursePoseReference? reference;
  final counter = PoseCycleCounter();
  final _live = <List<double?>>[], _times = <double>[];
  double? _lastTime, _lastVideo;
  PoseScore? _score;
  void reset() {
    _live.clear();
    _times.clear();
    _lastTime = null;
    _lastVideo = null;
    _score = null;
  }

  Map<String, dynamic> event(Map<String, dynamic> event) {
    final time = (event['timestamp_ms'] as num).toDouble() / 1000,
        video = (event['video_time'] as num?)?.toDouble();
    final tracking = ['tracking', 'low_confidence'].contains(event['status']);
    counter.update(
      event['status'] == 'tracking' ? event['phase'] as String? : null,
      time,
    );
    var reason = 'warming';
    if (!tracking) {
      reset();
      reason = 'person';
    } else if (reference == null) {
      reset();
      reason = 'reference';
    } else if (video == null) {
      reset();
      reason = 'playback';
    } else {
      if (_lastTime != null &&
          (time <= _lastTime! ||
              time - _lastTime! > 1.5 ||
              (video - _lastVideo! - (time - _lastTime!)).abs() > 0.35)) {
        reset();
      }
      if (_lastTime == null || time - _lastTime! >= 0.4) {
        final pose = poseDirections(
          event['landmarks'] as List,
          (event['frameAspect'] as num).toDouble(),
        );
        if (pose == null) {
          reset();
          reason = 'person';
        } else {
          _lastTime = time;
          _lastVideo = video;
          _live.add(pose);
          _times.add(video);
          if (_live.length > 3) {
            _live.removeAt(0);
            _times.removeAt(0);
          }
          _score = reference!.score(_live, _times);
        }
      }
      if (reason != 'person') {
        reason = _live.length < 3
            ? 'warming'
            : _score == null
            ? 'unavailable'
            : 'ready';
      }
    }
    return {
      ...event,
      'matchScore': _score?.score,
      'matchParts': _score?.parts ?? <String, int>{},
      'matchReason': reason,
      'match_time': _lastTime,
      'match_video_time': _lastVideo,
      'valid_cycles': counter.cycles,
    }..remove('landmarks');
  }
}
