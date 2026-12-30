import 'dart:convert';
import 'dart:async';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';

import '../domain/domain.dart';
import '../domain/fitness_knowledge.dart';
import '../domain/jev_state.dart';
import '../domain/training_plan.dart';
import '../domain/voice_actions.dart';
import 'apple_bridge.dart';
import 'health_import.dart';
import 'record_history.dart';

part 'fitness_store.dart';
part 'automation_store.dart';

class AppStore extends ChangeNotifier {
  AppStore(
    this.persistence, {
    DateTime Function()? clock,
    this.assistantService = const RemoteAssistantAdapter(),
  }) : clock = clock ?? DateTime.now;
  final LocalPersistence persistence;
  final AssistantService assistantService;
  AssistantCancellation? _assistantCancellation;
  bool _disposed = false;
  ScoreHistory _scores = ScoreHistory();
  List<Map<String, dynamic>> fitnessCourses = [];
  AssistantCancellation? _knowledgeCancellation;
  Future<void>? _knowledgeTask;
  Timer? _knowledgeTimer;
  bool _voiceConversationActive = false;
  bool get voiceConversationActive => _voiceConversationActive;
  String? fitnessError, memoryFileError;
  String? generatingReport;
  void _fitnessChanged() {
    if (!_disposed) notifyListeners();
  }

  bool get assistantBusy => _assistantCancellation != null;
  void cancelAssistant() => _assistantCancellation?.cancel();
  @override
  void dispose() {
    _disposed = true;
    cancelAssistant();
    _knowledgeTimer?.cancel();
    _knowledgeCancellation?.cancel();
    super.dispose();
  }

  String get assistantSummary =>
      '$stateName。依据是睡眠目标、近 3 个完整日运动记录与睡眠中点规律。${snapshot.state == null ? "有数据缺失，暂不定态。" : "这是日常节律分类，不代表身体是否健康。"}';
  final DateTime Function() clock;
  bool _appActive = true;
  void setAppActive(bool value) {
    _appActive = value;
    if (!value) cancelAssistant();
    if (!value) _knowledgeCancellation?.cancel();
    if (value && fitnessEnabled) _scheduleFitnessWork();
  }

  int voiceIntent = 0;
  int automationEpoch = 0;
  void cancelVoiceIntent() {
    automationEpoch++;
    voiceIntent++;
    cancelAssistant();
  }

  DataMode mode = DataMode.healthkit;
  bool firstRun = true, busy = false, reducedMotion = false;
  double volume = 0.7;
  bool _readReady = false;
  bool get loadFailed => !_readReady;
  String? error;
  bool healthSyncing = false;
  bool healthCommitting = false;
  int _healthGeneration = 0;
  AppleBridge? _healthBridge;
  HealthImportBatch? pendingHealth;
  String? sourceForType(String type) => _data['${type}Source'] as String?;
  List<DateTime> get restDays => (_data['restByDate'] as Map? ?? {}).entries
      .where((e) => e.value == true)
      .map((e) => civilDate(DateTime.parse(e.key as String)))
      .toList();
  String sourceOptionLabel(String type, String id) {
    final options = healthSources(type);
    final index = options.indexWhere((r) => r['id'] == id);
    if (index < 0) return id == 'unknown' ? '未知' : '历史来源（名称未留存）：$id';
    return '来源${index + 1} · ${options[index]['name']}';
  }

  String describeSource(String? source) {
    if (source == null || source.isEmpty) return '尚无可用记录';
    if (!source.startsWith('healthkit:')) return source;
    return source
        .substring('healthkit:'.length)
        .split(';')
        .map((part) {
          final split = part.indexOf('=');
          if (split < 0) return '历史来源：$part';
          final type = part.substring(0, split), id = part.substring(split + 1);
          return '${type == 'sleep' ? '睡眠' : '运动'}：${sourceOptionLabel(type, id)}';
        })
        .join('；');
  }

  String? get sleepSource => _data['sleepSource'] as String?;
  String? get exerciseSource => _data['exerciseSource'] as String?;
  bool get hasCurrentSourceReceipt => _data.containsKey('currentHealthSources');
  List<Map<String, dynamic>> currentHealthSources(String type) =>
      ((_data['currentHealthSources'] as Map?)?[type] as List? ?? [])
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();
  List<Map<String, dynamic>> healthSources(String type) =>
      ((_data['healthSources'] as Map?)?[type] as List? ?? [])
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();

  Future<bool> syncHealth(
    AppleBridge bridge, {
    String? sleepSource,
    String? exerciseSource,
    String? stepsSource,
    String? workoutSource,
  }) async {
    if (!_allowWrite() || busy) return false;
    if (mode != DataMode.healthkit) {
      error = '请先切换到真实记录模式，再读取健康记录。';
      notifyListeners();
      return false;
    }
    busy = true;
    healthSyncing = true;
    _healthBridge = bridge;
    final generation = ++_healthGeneration;
    var saved = false;
    notifyListeners();
    try {
      final response = await bridge.syncHealth();
      if (generation != _healthGeneration) return false;
      if (!response.ok) {
        error = response.message;
        return false;
      }
      final batch = HealthImportBatch.fromJson(response.data);
      pendingHealth = batch;
      final imported = await batch.summarize(
        bridge,
        sleepSource: sleepSource ?? this.sleepSource,
        exerciseSource: exerciseSource ?? this.exerciseSource,
        stepsSource: stepsSource ?? _data["stepsSource"] as String?,
        workoutSource: workoutSource ?? _data["workoutSource"] as String?,
      );
      if (generation != _healthGeneration) return false;
      final next = _copy(_data);
      final replacedDates = batch.windows.map((w) => w['date']).toSet();
      next['days'] = [
        ..._maps('days')
            .where((d) => !replacedDates.contains(d['date']))
            .map(
              (d) => {
                ...d,
                'record_kind': 'historical_snapshot',
                'revision_status': 'not_reconciled',
              },
            ),
        ...imported.days.map((d) => d.toJson()),
      ];
      next['healthReceipt'] = {
        'queried_at': batch.lastRead.toIso8601String(),
        'types': {
          for (final type in ['sleep', 'exercise', 'steps', 'workout'])
            type: batch.records.where((r) => r.type == type).length,
        },
        'summary_days': imported.days.length,
        'returned_samples': response.data['returned_samples'],
        'returned_deletions': response.data['returned_deletions'],
      };
      next['lastRead'] = batch.lastRead.toIso8601String();
      next['sleepSource'] = imported.sleepSource;
      next['exerciseSource'] = imported.exerciseSource;
      next['stepsSource'] = imported.stepsSource;
      next['workoutSource'] = imported.workoutSource;
      next['currentHealthSources'] = {
        for (final type in ['sleep', 'exercise', 'steps', 'workout'])
          type: batch
              .sources(type)
              .map((s) => {'id': s.id, 'name': s.name, 'watch': s.watch})
              .toList(),
      };
      next['healthSources'] = {
        for (final type in ['sleep', 'exercise', 'steps', 'workout'])
          type: {
            for (final item in healthSources(type)) item['id']: item,
            for (final item in batch.sources(type))
              item.id: {'id': item.id, 'name': item.name, 'watch': item.watch},
          }.values.toList(),
      };
      final state = StateEngine().evaluate(
        imported.days,
        asOf: clock(),
        sleepGoalMinutes: goal,
      );
      next['snapshots'] = [
        ..._maps('snapshots'),
        {...state.toJson(), 'goal_minutes': goal},
      ];
      // Once dispatched, the native transaction may already have committed.
      // Consume its receipt before allowing another save or a clear.
      healthCommitting = true;
      notifyListeners();
      final committed = await bridge.commitHealthSync(batch.id, next);
      if (!committed.ok) {
        error = committed.message.isEmpty
            ? '同步保存失败，原有记录保留。'
            : committed.message;
        return false;
      }
      _data = next;
      saved = true;
      pendingHealth = null;
      unawaited(refreshJevIfEnabled(bridge));
      error = batch.records.isEmpty ? '本次没有可用记录；可能没有记录或未开放读取，系统无法区分。' : null;
      return true;
    } catch (_) {
      if (generation == _healthGeneration) error = '健康同步失败，原有记录保留。';
      return false;
    } finally {
      if (generation == _healthGeneration) {
        if (!saved) await bridge.cancelHealthSync();
        pendingHealth = null;
        busy = false;
        healthSyncing = false;
        healthCommitting = false;
        _healthBridge = null;
        notifyListeners();
      }
    }
  }

  Future<void> stopHealthSync() async {
    if (!healthSyncing) return;
    if (healthCommitting) {
      error = '健康记录正在保存，暂不能停止。请等待保存结果。';
      notifyListeners();
      return;
    }
    ++_healthGeneration;
    final bridge = _healthBridge;
    await bridge?.cancelHealthSync();
    busy = false;
    healthSyncing = false;
    _healthBridge = null;
    pendingHealth = null;
    error = '同步已停止，未提交的读取不保存。';
    notifyListeners();
  }

  Map<String, dynamic> _data = {};
  TrainingSession? _active;
  int _restoredMilliseconds = 0;
  String? _originalStart;
  TrainingSession? get active => _active;
  int? get goal => _data['goal'] as int?;
  RecordHistory get _history => RecordHistory(_data);
  List<HealthDay> get days => _history.days.map(HealthDay.fromJson).toList();
  List<Map<String, dynamic>> get goalVersions => _maps('goalVersions');
  List<Map<String, dynamic>> get sessions => _history.sessions;
  Map<String, dynamic> get activeScoreSummary => _scores.summary;
  List<Map<String, dynamic>> get snapshots => _history.snapshots;
  List<Map<String, dynamic>> get chat => _history.chat;

  Set<int> courseNumbers({required bool favorites}) => Set<int>.from(
    _data[favorites ? 'favoriteCourses' : 'practiceCourses'] as List? ??
        const [],
  );

  Future<bool> setCourseSaved(
    int number, {
    required bool favorites,
    required bool saved,
  }) => _commit(() {
    final numbers = courseNumbers(favorites: favorites);
    if (saved) {
      numbers.add(number);
    } else {
      numbers.remove(number);
    }
    _data[favorites ? 'favoriteCourses' : 'practiceCourses'] = numbers.toList()
      ..sort();
  });

  String get _todayKey => clock().toIso8601String().substring(0, 10);
  String get selectedPlan =>
      (_data['dailyPlans'] as Map?)?[_todayKey] as String? ?? recommendedPlan;
  String get recommendedPlan {
    final state = snapshot;
    if (state.state == null) return 'rest';
    if (state.sleep.bit == 0 || state.activity.bit == 1) return 'qishi-1';
    return 'qishi-3';
  }

  String get planReason => snapshot.state == null
      ? '记录不足，暂不作个性化推荐。可休息，也可自主选择练习。'
      : recommendedPlan == 'qishi-1'
      ? '睡眠未达个人目标或近期活动较多，优先短版，也可休息。'
      : '已有可比记录，可选择舒缓版或休息；不会自动开始。';
  bool get restDone => (_data['restByDate'] as Map?)?[_todayKey] == true;
  Map<String, dynamic> get healthReceipt =>
      Map<String, dynamic>.from(_data['healthReceipt'] as Map? ?? {});
  String? get lastSavedJudgement => snapshots.lastOrNull?['as_of'] as String?;

  String? get lastRead => _data['lastRead'] as String?;
  Duration get activeDuration =>
      Duration(milliseconds: _restoredMilliseconds) +
      (_active?.activeDuration(clock()) ?? Duration.zero);
  JevStateResult? _jevResult;
  String? _jevSignature;
  bool jevBusy = false;
  int _jevGeneration = 0;
  String? jevError;

  StateSnapshot get _localSnapshot =>
      StateEngine().evaluate(reportDays, asOf: clock(), sleepGoalMinutes: goal);

  String _stateSignature(StateSnapshot value) => jsonEncode([
    civilDate(value.asOf).toIso8601String(),
    value.sleep.raw,
    value.sleep.reference,
    value.activity.raw,
    value.activity.reference,
    value.regularity.raw,
    value.sleep.bit,
    value.activity.bit,
    value.regularity.bit,
  ]);

  StateSnapshot get snapshot {
    final local = _localSnapshot;
    final result = _jevResult;
    return result != null &&
            local.state != null &&
            _jevSignature == _stateSignature(local)
        ? result.applyTo(local)
        : local;
  }

  Future<void> refreshJevIfEnabled(AppleBridge bridge) async {
    try {
      final status = await bridge.jevStatus();
      if (status.ok &&
          status.data['connected'] == true &&
          status.data['consent'] == true) {
        await refreshJev(JevStateService(bridge.evaluateJev));
      }
    } catch (_) {
      // The local assessment remains available if the native service is absent.
    }
  }

  Future<bool> refreshJev(JevStateService service) async {
    if (jevBusy || _disposed) return false;
    final local = _localSnapshot;
    final signature = _stateSignature(local);
    final generation = _jevGeneration;
    jevBusy = true;
    jevError = null;
    notifyListeners();
    try {
      final result = await service.assess(local);
      if (_disposed || generation != _jevGeneration) return false;
      if (result == null) {
        _jevResult = null;
        jevError = '记录不足，暂不判断，也未发送数据。';
        return false;
      }
      if (signature != _stateSignature(_localSnapshot)) {
        _jevResult = null;
        jevError = '记录已更新，请重新判断。';
        return false;
      }
      _jevResult = result;
      _jevSignature = signature;
      return true;
    } catch (_) {
      if (!_disposed && generation == _jevGeneration) {
        _jevResult = null;
        jevError = 'Jev 判断暂不可用，当前显示本机结果。';
      }
      return false;
    } finally {
      jevBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  void clearJev() {
    _jevGeneration++;
    _jevResult = null;
    _jevSignature = null;
    jevError = null;
    if (!_disposed) notifyListeners();
  }

  String get stateName => snapshot.state == null
      ? '暂不定态'
      : '${snapshot.state!.chineseName} · ${snapshot.state!.label}';
  List<Map<String, dynamic>> _maps(String key) => (_data[key] as List? ?? [])
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();
  Map<String, dynamic> get _settings => {
    'mode': mode.name,
    'firstRun': firstRun,
    'reducedMotion': reducedMotion,
    'volume': volume,
  };
  Future<void> initialize() async {
    _readReady = false;
    try {
      final settings = await persistence.load('settings');
      const nextMode = DataMode.healthkit;
      final nextData =
          await persistence.load(nextMode.name) ?? <String, dynamic>{};
      mode = nextMode;
      firstRun = settings?['firstRun'] as bool? ?? true;
      reducedMotion = settings?['reducedMotion'] as bool? ?? false;
      volume = (settings?['volume'] as num?)?.toDouble() ?? 0.7;
      _data = nextData;
      _restoreActive();
      _readReady = true;
      error = null;
    } catch (_) {
      error = '本地记录读取失败。已暂停保存，请重试读取，避免覆盖原有记录。';
    }
    notifyListeners();
  }

  bool _allowWrite() {
    if (_readReady) return true;
    error = '本地记录尚未成功读取。请先重试读取，原有记录不会被覆盖。';
    notifyListeners();
    return false;
  }

  Future<bool> chooseMode(DataMode value) async {
    if (!_allowWrite()) return false;
    if (value != DataMode.healthkit) {
      error = '演示模式已移除，请使用本机真实记录。';
      notifyListeners();
      return false;
    }
    if (busy) return false;
    if (_active != null && !await pauseTraining()) {
      if (_active?.status == TrainingStatus.running) return false;
    }
    busy = true;
    final oldMode = mode, oldData = _copy(_data), oldFirstRun = firstRun;
    try {
      final next = await persistence.load(value.name) ?? {};
      mode = value;
      _data = next;
      firstRun = false;
      await persistence.save(mode.name, _data);
      await persistence.save('settings', _settings);
      _restoreActive();
      error = null;
      return true;
    } catch (_) {
      mode = oldMode;
      _data = oldData;
      firstRun = oldFirstRun;
      _restoreActive();
      error = '模式保存失败，仍保留原来的模式。';
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> setGoal(int minutes) async {
    if (minutes < 180 || minutes > 720) {
      error = '请选择 3–12 小时的个人目标';
      notifyListeners();
      return false;
    }
    return _commit(() {
      _data['goal'] = minutes;
      _data['goalVersions'] = [
        ...goalVersions,
        {'minutes': minutes, 'effective_at': clock().toIso8601String()},
      ];
      _addSnapshot();
    });
  }

  void _addSnapshot() => _data['snapshots'] = [
    ..._maps('snapshots'),
    {...snapshot.toJson(), 'goal_minutes': goal},
  ];
  Future<bool> selectPlan(String plan) => _commit(
    () => _data['dailyPlans'] = {
      ...?_data['dailyPlans'] as Map?,
      _todayKey: plan,
    },
  );
  Future<bool> completeRest(bool value) => _commit(
    () => _data['restByDate'] = {
      ...?_data['restByDate'] as Map?,
      _todayKey: value,
    },
  );
  int _trainingGeneration = 0;
  bool _trainingStarting = false, _finishing = false;
  bool _trainingDirty = false, _trainingFlushing = false;
  DateTime? _lastCheckpointAt;
  int _confirmedTrainingMs = 0, _confirmedCycles = 0;
  String _recognition = 'legacy_unverified';
  AppleBridge? _cameraBridge;
  String? _captureSegment;
  Future<void>? _stoppingCapture;
  Map<String, dynamic>? _pendingFinish;
  bool get hasPendingFinish => _pendingFinish != null;
  Duration get pendingFinishDuration => Duration(
    milliseconds: _pendingFinish?['active_milliseconds'] as int? ?? 0,
  );
  num get pendingFinishCycles => _pendingFinish?['valid_cycles'] as num? ?? 0;
  String? practiceCourseId, practiceCourseTitle;
  num? _lastMatchScore;
  Map<String, dynamic> cameraData = {};
  Map<String, dynamic> get currentCameraPoints {
    final at = cameraData['timestamp_ms'] as num?;
    if (_captureSegment == null ||
        at == null ||
        clock().toUtc().millisecondsSinceEpoch - at > 1500) {
      return {};
    }
    return Map<String, dynamic>.from(cameraData['points'] as Map? ?? {});
  }

  Map<String, dynamic> _cameraBase = {};
  int _cameraSequence = -1, _sessionSequence = 0;
  bool get trainingStarting => _trainingStarting;
  bool get trainingBusy =>
      busy || _trainingStarting || _finishing || _stoppingCapture != null;
  Duration get confirmedTrainingDuration =>
      Duration(milliseconds: _confirmedTrainingMs);
  String? get resultSessionId {
    final id = _data['lastFinishedSession'] as String?;
    return id != null && sessions.any((row) => row['id'] == id) ? id : null;
  }

  void cancelPendingTraining() {
    _trainingGeneration++;
  }

  Map<String, dynamic> _cameraTotals(Map<String, dynamic> event) {
    final frames =
        (event['frames'] as num? ?? 0) + (_cameraBase['frames'] as num? ?? 0);
    final valid =
        (event['valid_frames'] as num? ?? 0) +
        (_cameraBase['valid_frames'] as num? ?? 0);
    return {
      ...event,
      'frames': frames,
      'valid_frames': valid,
      'valid_cycles': practiceCourseId == null
          ? (event['valid_cycles'] as num? ?? 0) +
                (_cameraBase['valid_cycles'] as num? ?? 0)
          : null,
      'coverage': frames == 0 ? null : valid / frames,
    };
  }

  void cameraEvent(Map<String, dynamic> event) {
    if (_active?.status != TrainingStatus.running ||
        _captureSegment == null ||
        event['session_id'] != _active!.id ||
        event['segment_id'] != _captureSegment) {
      return;
    }
    if (event['status'] == 'interrupted') {
      final timestamp = event['timestamp_ms'] as num?;
      final at = timestamp == null
          ? clock()
          : DateTime.fromMillisecondsSinceEpoch(timestamp.toInt(), isUtc: true);
      cameraData = _cameraTotals(event);
      unawaited(pauseTraining(stoppedAt: at.isAfter(clock()) ? clock() : at));
      return;
    }
    final sequence = event['sequence'] as int? ?? -1;
    final timestamp = event['timestamp_ms'] as num?;
    if (sequence <= _cameraSequence || timestamp == null) return;
    final age = clock().toUtc().millisecondsSinceEpoch - timestamp;
    if (age > 1500 || age < -500) return;
    _cameraSequence = sequence;
    final match = event['matchScore'];
    if (practiceCourseId != null &&
        (event['status'] == 'tracking' ||
            (event['status'] == 'low_confidence' &&
                event['matchReason'] == 'ready')) &&
        match is num &&
        match.isFinite &&
        match >= 0 &&
        match <= 100) {
      _lastMatchScore = match;
      _scores.add(event, clock());
    }
    cameraData = _cameraTotals(event);
    if (practiceCourseId == null &&
        (cameraData['valid_cycles'] as num? ?? 0) != _confirmedCycles) {
      unawaited(checkpointTraining(force: true));
    }
    notifyListeners();
  }

  String _captureRejection(BridgeReply reply, {required bool inactive}) {
    if (!reply.ok && reply.message.isNotEmpty) return reply.message;
    if (reply.status == 'denied') return '相机未获授权；请在系统设置中开启，或返回查看文字步骤。';
    if (inactive) return '本次没有开始或继续，相机已停止。回到App后请再次点开始或继续。';
    return '相机未确认本次采集，未开始训练，请重试。';
  }

  bool _validCapture(BridgeReply reply, String id) =>
      reply.ok &&
      reply.data['session_id'] == id &&
      reply.data['segment_id'] is String &&
      (reply.data['segment_id'] as String).isNotEmpty;

  void _acceptCapture(AppleBridge bridge, BridgeReply reply) {
    _cameraBridge = bridge;
    _cameraBase = {
      for (final key in ['frames', 'valid_frames', 'valid_cycles'])
        key: cameraData[key],
    };
    _captureSegment = reply.data['segment_id'] as String;
    _cameraSequence = -1;
    _recognition = practiceCourseId == null
        ? 'vision-experimental-2'
        : AppleBridge.courseTemplateVersion;
    cameraData = {
      ...cameraData,
      'matchScore': null,
      'matchParts': <String, dynamic>{},
      'points': <String, dynamic>{},
      'status': 'waiting',
      'session_id': reply.data['session_id'],
      'segment_id': _captureSegment,
    };
  }

  Future<void> _stopCapture() async {
    if (_stoppingCapture != null) {
      await _stoppingCapture;
      return;
    }
    final segment = _captureSegment, bridge = _cameraBridge, id = _active?.id;
    if (segment == null || bridge == null) return;
    _captureSegment = null;
    final done = Completer<void>();
    _stoppingCapture = done.future;
    try {
      final receipt = await bridge.stopCamera();
      if (receipt.ok &&
          receipt.data['session_id'] == id &&
          receipt.data['segment_id'] == segment) {
        cameraData = _cameraTotals(receipt.data);
        if (practiceCourseId != null &&
            receipt.data['matchReason'] == 'ready') {
          final before = _scores.samples.length;
          _scores.add(receipt.data, clock());
          if (_scores.samples.length > before) {
            _lastMatchScore = _scores.samples.last['score'] as num;
          }
        }
      }
      cameraData = {
        ...cameraData,
        'matchScore': null,
        'matchParts': <String, dynamic>{},
        'points': <String, dynamic>{},
        'status': 'paused',
      };
    } finally {
      _stoppingCapture = null;
      done.complete();
      notifyListeners();
    }
  }

  Future<BridgeReply> _startTrainingCamera(
    AppleBridge bridge,
    String id,
    String? courseId,
    int generation,
  ) async {
    if (courseId == null) return bridge.startCamera(id);
    // The native reference is process-local. Rebind the stored course before each
    // capture, including explicit resume after an app restart.
    if (!await bridge.selectCourseReference(courseId)) {
      return const BridgeReply('unavailable', '本课动作参考不可用。请回课程详情重新分析，或结束本次跟练。');
    }
    if (generation != _trainingGeneration || !_appActive) {
      return const BridgeReply('cancelled', '已取消打开相机。');
    }
    return bridge.startCourseCamera(id, courseId);
  }

  Future<bool> beginTraining({AppleBridge? camera}) async {
    if (!_allowWrite() || _active != null || trainingBusy) return false;
    final courseId = practiceCourseId, courseTitle = practiceCourseTitle;
    if (camera == null || (courseId == null && selectedPlan == 'rest')) {
      error = camera == null ? '相机尚不可用。可阅读起势步骤。' : '今天选择了休息；如需练习，请先选择时长。';
      notifyListeners();
      return false;
    }
    _trainingStarting = true;
    notifyListeners();
    final generation = _trainingGeneration,
        id = '${clock().microsecondsSinceEpoch}-${++_sessionSequence}';
    try {
      final receipt = await _startTrainingCamera(
        camera,
        id,
        courseId,
        generation,
      );
      if (generation != _trainingGeneration ||
          !_validCapture(receipt, id) ||
          !_appActive) {
        final rejection = _captureRejection(receipt, inactive: !_appActive);
        if (receipt.ok) await camera.stopCamera();
        if (generation == _trainingGeneration) error = rejection;
        return false;
      }
      cameraData = {};
      _cameraBase = {};
      _confirmedTrainingMs = 0;
      _confirmedCycles = 0;
      _lastMatchScore = null;
      _scores = ScoreHistory();
      practiceCourseId = courseId;
      practiceCourseTitle = courseTitle;
      _acceptCapture(camera, receipt);
      final saved = await _commit(() {
        _restoredMilliseconds = 0;
        _originalStart = clock().toUtc().toIso8601String();
        _active =
            TrainingSession(
                id: id,
                templateId: courseId == null
                    ? selectedPlan
                    : AppleBridge.courseTemplateId,
                templateVersion: courseId == null
                    ? 'camera-0.4'
                    : AppleBridge.courseTemplateVersion,
                targetCycles: courseId == null ? engineeringTargetCycles : null,
                mode: mode.name,
              )
              ..prepare()
              ..markReady()
              ..start(clock());
        _saveActive();
      });
      if (!saved) {
        _captureSegment = null;
        await camera.stopCamera();
        return false;
      }
      _confirmTrainingCheckpoint();
      if (generation != _trainingGeneration) await pauseTraining();
      if (_trainingDirty) await _flushTraining();
      return generation == _trainingGeneration &&
          _active?.status == TrainingStatus.running;
    } finally {
      _trainingStarting = false;
      notifyListeners();
    }
  }

  Future<bool> pauseTraining({DateTime? stoppedAt}) async {
    cancelPendingTraining();
    if (_active?.status != TrainingStatus.running) return false;
    // Stop the clock before any native or storage await, even during another save.
    _active!.pause(stoppedAt ?? clock());
    notifyListeners();
    await _stopCapture();
    _trainingDirty = true;
    if (busy) return true;
    return _flushTraining();
  }

  Future<bool> resumeTraining({AppleBridge? camera}) async {
    if (_active?.status != TrainingStatus.paused ||
        trainingBusy ||
        hasPendingFinish) {
      return false;
    }
    _trainingStarting = true;
    notifyListeners();
    final generation = _trainingGeneration,
        bridge = camera ?? _cameraBridge,
        id = _active!.id;
    try {
      if (practiceCourseId != null && bridge == null) {
        error = '恢复本课跟练需要连接相机。';
        return false;
      }
      if (bridge != null) {
        final receipt = await _startTrainingCamera(
          bridge,
          id,
          practiceCourseId,
          generation,
        );
        if (generation != _trainingGeneration ||
            !_validCapture(receipt, id) ||
            !_appActive) {
          final rejection = _captureRejection(receipt, inactive: !_appActive);
          if (receipt.ok) await bridge.stopCamera();
          if (generation == _trainingGeneration) error = rejection;
          return false;
        }
        _acceptCapture(bridge, receipt);
      }
      final saved = await _commit(() {
        _active!.resume(clock());
        _saveActive();
      });
      if (!saved) {
        _captureSegment = null;
        await bridge?.stopCamera();
        return false;
      }
      _confirmTrainingCheckpoint();
      if (generation != _trainingGeneration) await pauseTraining();
      if (_trainingDirty) await _flushTraining();
      return generation == _trainingGeneration &&
          _active?.status == TrainingStatus.running;
    } finally {
      _trainingStarting = false;
      notifyListeners();
    }
  }

  Future<bool> finishTraining() async {
    if (_active == null ||
        busy ||
        _finishing ||
        _trainingStarting ||
        _stoppingCapture != null) {
      return false;
    }
    _finishing = true;
    busy = true;
    if (!hasPendingFinish) _active!.finish(clock());
    notifyListeners();
    try {
      if (!hasPendingFinish) {
        await _stopCapture();
        _pendingFinish = _activeRow();
      }
      final row = _pendingFinish!;
      busy = false;
      final saved = await _commit(() {
        _data['lastFinishedSession'] = row['id'];
        _data['sessions'] = [
          ..._maps('sessions').where((s) => s['id'] != row['id']),
          row,
        ];
        if (fitnessEnabled) {
          _data['aiRecordIds'] = {
            ...(_data['aiRecordIds'] as List? ?? []),
            row['id'],
          }.toList();
          _data['reportQueue'] = {
            ...(_data['reportQueue'] as List? ?? []),
            row['id'],
          }.toList();
        }
        _active = null;
        _restoredMilliseconds = 0;
      });
      if (saved) {
        _trainingDirty = false;
        _pendingFinish = null;
        practiceCourseId = null;
        practiceCourseTitle = null;
        _lastMatchScore = null;
        _scores = ScoreHistory();
        if (fitnessEnabled) _scheduleFitnessWork();
      } else {
        error = '结束结果尚未写入，请重试保存。本次停采结果暂保留在本次运行中；若关闭App，只能恢复上次已保存检查点。';
      }
      return saved;
    } finally {
      _finishing = false;
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> checkpointTraining({bool force = false}) async {
    if (_active?.status != TrainingStatus.running) return false;
    if (!force &&
        _lastCheckpointAt != null &&
        clock().difference(_lastCheckpointAt!) < const Duration(seconds: 5)) {
      return false;
    }
    _trainingDirty = true;
    return _flushTraining();
  }

  Future<bool> _flushTraining() async {
    if (busy || _trainingFlushing) return false;
    if (_active == null) {
      _trainingDirty = false;
      return false;
    }
    _trainingFlushing = true;
    var saved = false;
    try {
      while (_trainingDirty && _active != null) {
        _trainingDirty = false;
        saved = await _commit(_saveActive);
        if (!saved) {
          _trainingDirty = false;
          _captureSegment = null;
          await _cameraBridge?.stopCamera();
          error = '进度保存失败，跟练已暂停并停止相机；保留到上次保存，可重试。';
          break;
        }
        _confirmTrainingCheckpoint();
      }
      return saved;
    } finally {
      _trainingFlushing = false;
      notifyListeners();
    }
  }

  void _confirmTrainingCheckpoint() {
    final id = _active?.id;
    final row = sessions.where((e) => e['id'] == id).lastOrNull;
    _confirmedTrainingMs =
        row?['active_milliseconds'] as int? ?? _confirmedTrainingMs;
    _confirmedCycles = (row?['valid_cycles'] as num?)?.toInt() ?? 0;
    _lastCheckpointAt = clock();
  }

  Map<String, dynamic> _activeRow() => {
    ..._active!.toJson(at: clock()),
    'started_at': _originalStart,
    'active_milliseconds': activeDuration.inMilliseconds,
    if (practiceCourseId != null) ...{
      'course_id': practiceCourseId,
      'course_title': practiceCourseTitle,
      'last_match_score': _lastMatchScore,
    },
    'score': null,
    'score_samples': _scores.samples,
    'score_summary': _scores.summary,
    'completion_fraction':
        _active!.targetCycles == null || cameraData['valid_cycles'] == null
        ? null
        : ((cameraData['valid_cycles'] as num) / _active!.targetCycles!).clamp(
            0.0,
            1.0,
          ),
    for (final key in ['valid_cycles', 'coverage', 'frames', 'valid_frames'])
      key: cameraData[key],
    'recognition': _recognition,
  };
  void _saveActive() {
    if (_active == null) return;
    _data['sessions'] = [
      ..._maps('sessions').where((e) => e['id'] != _active!.id),
      _activeRow(),
    ];
  }

  void _restoreActive() {
    _active = null;
    _captureSegment = null;
    _restoredMilliseconds = 0;
    final pending = sessions
        .where((e) => ['running', 'paused'].contains(e['status']))
        .toList();
    if (pending.isEmpty) return;
    final row = pending.last;
    practiceCourseId = row['course_id'] as String?;
    practiceCourseTitle = row['course_title'] as String?;
    _lastMatchScore = row['last_match_score'] as num?;
    _scores = ScoreHistory.fromJson(row['score_samples'] as List? ?? []);
    cameraData = {
      for (final key in ['valid_cycles', 'frames', 'valid_frames', 'coverage'])
        key: row[key],
      'points': <String, dynamic>{},
      'status': 'paused',
    };
    _cameraBase = {};
    _recognition = row['recognition'] as String? ?? 'legacy_unverified';
    _restoredMilliseconds = row['active_milliseconds'] as int;
    _confirmedTrainingMs = _restoredMilliseconds;
    _confirmedCycles = (row['valid_cycles'] as num?)?.toInt() ?? 0;
    _originalStart = row['started_at'] as String?;
    _active =
        TrainingSession(
            id: row['id'] as String,
            templateId: row['template_id'] as String,
            templateVersion: row['template_version'] as String,
            targetCycles: row['target_cycles'] as int?,
            mode: mode.name,
          )
          ..prepare()
          ..markReady()
          ..start(clock())
          ..pause(clock());
  }

  Future<bool> sendMessage(
    String text, {
    AppleBridge? bridge,
    bool remoteConsent = false,
    String? authorizedSummary,
    List<Map<String, String>> conversationHistory = const [],
    bool voice = false,
    void Function(String fragment)? onPartial,
  }) async {
    final input = text.trim();
    if (input.isEmpty || busy || assistantBusy || !_allowWrite()) return false;
    _knowledgeTimer?.cancel();
    _knowledgeCancellation?.cancel();
    await _knowledgeTask;
    if (_disposed || !_appActive || assistantBusy || busy) return false;
    final cancellation = AssistantCancellation();
    _assistantCancellation = cancellation;
    notifyListeners();
    try {
      final answer = await assistantService.respond(
        AssistantRequest(
          input,
          fitnessEnabled ? fitnessContextFor(input) : authorizedSummary ?? '',
          remoteConsent: true,
          history: conversationHistory,
          voice: voice,
          onPartial: onPartial == null
              ? null
              : (fragment) {
                  if (!cancellation.cancelled && _appActive && !_disposed) {
                    onPartial(fragment);
                  }
                },
        ),
        cancellation,
      );
      if (cancellation.cancelled || !_appActive || _disposed) return false;
      final saved = await _commit(() {
        _data['chat'] = [
          ..._maps('chat'),
          {'id': _newChatId(), 'role': 'user', 'text': input},
          {
            'id': _newChatId(),
            'role': 'assistant',
            'text': answer.text,
            'source': answer.origin.name,
            if (fitnessEnabled && answer.origin == AssistantOrigin.remote)
              ...fitnessActionsFor(input),
          },
        ];
        if (fitnessEnabled &&
            personalizationEnabled &&
            answer.origin == AssistantOrigin.remote) {
          _data['memoryTurns'] = [
            ...(_data['memoryTurns'] as List? ?? []),
            {'text': input, 'at': clock().toUtc().toIso8601String()},
          ];
        }
      });
      return saved;
    } finally {
      if (identical(_assistantCancellation, cancellation)) {
        _assistantCancellation = null;
      }
      if (!_disposed) notifyListeners();
      if (fitnessEnabled && !_disposed) _scheduleFitnessWork();
    }
  }

  Future<bool> updateSettings({bool? motion, double? speechVolume}) async {
    if (!_allowWrite() || busy) return false;
    final oldMotion = reducedMotion, oldVolume = volume;
    reducedMotion = motion ?? reducedMotion;
    volume = speechVolume ?? volume;
    try {
      await persistence.save('settings', _settings);
      error = null;
      notifyListeners();
      return true;
    } catch (_) {
      reducedMotion = oldMotion;
      volume = oldVolume;
      error = '设置保存失败';
      notifyListeners();
      return false;
    }
  }

  Future<bool> clearLocal() async {
    if (healthCommitting) {
      error = '健康记录正在保存，尚未删除。请等待保存完成后再删除。';
      notifyListeners();
      return false;
    }
    cancelAssistant();
    _knowledgeTimer?.cancel();
    _knowledgeCancellation?.cancel();
    await stopHealthSync();
    await _knowledgeTask;
    if (busy) return false;
    busy = true;
    try {
      await persistence.clearAll();
      _data = {};
      _pendingFinish = null;
      pendingHealth = null;
      practiceCourseId = null;
      practiceCourseTitle = null;
      _lastMatchScore = null;
      _active = null;
      _restoredMilliseconds = 0;
      mode = DataMode.healthkit;
      firstRun = true;
      reducedMotion = false;
      volume = 0.7;
      _readReady = true;
      error = null;
      return true;
    } catch (_) {
      error = '删除未完成。本地记录可能仍保留，但音频可能已停止、配对、录音、提醒及临时导出可能已清理。请重试，并重新检查提醒设置。';
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Map<String, dynamic> exportPayload() => {
    'schema_version': 1,
    'data_mode': mode.name,
    'rule_version': stateRuleVersion,
    'computation_version': healthComputationVersion,
    'source': snapshot.source,
    'zone': snapshot.zone,
    'exported_at': clock().toUtc().toIso8601String(),
    'state': _history.export(),
  };
  // Web bit shifts are 32-bit, so the random bound must remain a literal.
  String _newChatId() =>
      'chat-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(0x100000000).toRadixString(16)}';
  Future<bool> _commit(VoidCallback change) async {
    if (!_allowWrite()) return false;
    if (busy) {
      if (_finishing) {
        error = '正在保存本次结束结果，请稍后再修改。';
        notifyListeners();
      }
      return false;
    }
    busy = true;
    final before = _copy(_data);
    try {
      change();
      await persistence.save(mode.name, _data);
      error = null;
      return true;
    } catch (_) {
      _data = before;
      _restoreActive();
      error = '本地保存失败，改动未保存。请重试。';
      return false;
    } finally {
      busy = false;
      notifyListeners();
      if (_trainingDirty && !_trainingFlushing && !_trainingStarting) {
        Timer.run(() => unawaited(_flushTraining()));
      }
    }
  }
}

Map<String, dynamic> _copy(Map<String, dynamic> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
