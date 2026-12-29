const engineeringTargetCycles = 3;

enum TrainingStatus {
  idle,
  preparing,
  ready,
  running,
  paused,
  finished,
  interrupted,
}

class TrainingSession {
  TrainingSession({
    required this.id,
    required this.templateId,
    required this.templateVersion,
    this.mode = 'healthkit',
    this.targetCycles,
  });
  final String id, templateId, templateVersion, mode;
  final int? targetCycles;
  TrainingStatus _status = TrainingStatus.idle;
  Duration _active = Duration.zero;
  DateTime? _runningSince, _startedAt, _endedAt;
  String? _interruptionReason;
  TrainingStatus get status => _status;
  bool get isCapturing => _status == TrainingStatus.running;
  bool prepare() {
    if (_status != TrainingStatus.idle) return false;
    _status = TrainingStatus.preparing;
    return true;
  }

  bool markReady() {
    if (_status != TrainingStatus.preparing) return false;
    _status = TrainingStatus.ready;
    return true;
  }

  bool start(DateTime at) {
    if (_status != TrainingStatus.ready) return false;
    _status = TrainingStatus.running;
    _startedAt = at;
    _runningSince = at;
    return true;
  }

  bool pause(DateTime at) {
    if (_status != TrainingStatus.running) return false;
    _stopClock(at);
    _status = TrainingStatus.paused;
    return true;
  }

  bool resume(DateTime at) {
    if (_status != TrainingStatus.paused) return false;
    _runningSince = at;
    _status = TrainingStatus.running;
    return true;
  }

  bool finish(DateTime at) {
    if (_status != TrainingStatus.running && _status != TrainingStatus.paused) {
      return false;
    }
    _stopClock(at);
    _endedAt = at;
    _status = TrainingStatus.finished;
    return true;
  }

  bool interrupt(DateTime at, {required String reason}) {
    if (_status == TrainingStatus.idle ||
        _status == TrainingStatus.finished ||
        _status == TrainingStatus.interrupted) {
      return false;
    }
    _stopClock(at);
    _endedAt = at;
    _interruptionReason = reason;
    _status = TrainingStatus.interrupted;
    return true;
  }

  Duration activeDuration(DateTime at) =>
      _active +
      (_runningSince == null ? Duration.zero : _elapsed(_runningSince!, at));
  Map<String, Object?> toJson({required DateTime at}) => {
    'id': id,
    'template_id': templateId,
    'template_version': templateVersion,
    if (targetCycles != null) 'target_cycles': targetCycles,
    'data_mode': mode,
    'status': status.name,
    'started_at': _startedAt?.toUtc().toIso8601String(),
    'ended_at': _endedAt?.toUtc().toIso8601String(),
    'active_milliseconds': activeDuration(at).inMilliseconds,
    'interruption_reason': _interruptionReason,
  };
  void _stopClock(DateTime at) {
    if (_runningSince != null) _active += _elapsed(_runningSince!, at);
    _runningSince = null;
  }
}

Duration _elapsed(DateTime from, DateTime to) =>
    to.isBefore(from) ? Duration.zero : to.difference(from);
