part of 'app_store.dart';

extension AutomationStore on AppStore {
  Map<String, dynamic>? get weekPlan {
    final value = (_data['weekPlans'] as Map?)?[planDate(weekStart(clock()))];
    return value is Map ? Map<String, dynamic>.from(value) : null;
  }

  List<Map<String, dynamic>> get courseAdoptions => _maps('courseAdoptions');
  Future<void> pauseAutomationWork() => _pauseKnowledgeWork();
  void cancelAutomationWork() {
    cancelAssistant();
    _knowledgeCancellation?.cancel();
  }

  void finishAutomationWork() {
    if (fitnessEnabled && !_disposed) _scheduleFitnessWork();
  }

  bool get automationActive => _appActive && !_disposed;
  Future<bool> saveWeekPlan(Map<String, dynamic> plan) => _commit(() {
    _data['weekPlans'] = {
      ...(_data['weekPlans'] as Map? ?? {}),
      plan['week']: plan,
    };
  });
  Future<bool> logCourseAdoption(String id, String source) => _commit(() {
    _data['courseAdoptions'] = [
      ...courseAdoptions,
      {
        'course_id': id,
        'source': source,
        'at': clock().toUtc().toIso8601String(),
      },
    ];
  });
  Map<String, dynamic> comparisonFacts({
    bool authorizedOnly = false,
    bool fullPrevious = false,
  }) => TrainingComparison.build(
    authorizedOnly ? _aiSessions : sessions,
    clock(),
    fullPrevious: fullPrevious,
  );
  Future<bool> saveActionConversation(
    String text,
    String receipt, {
    Map<String, dynamic> metadata = const {},
  }) => _commit(() {
    _data['chat'] = [
      ..._maps('chat'),
      {'id': _newChatId(), 'role': 'user', 'text': text},
      {'role': 'assistant', 'text': receipt, 'source': 'action', ...metadata, 'id': _newChatId()},
    ];
    if (personalizationEnabled && metadata['memory_statement'] is String) {
      _data['memoryTurns'] = [
        ...(_data['memoryTurns'] as List? ?? []),
        {
          'text': metadata['memory_statement'],
          'at': clock().toUtc().toIso8601String(),
        },
      ];
    }
  });
  Future<VoiceParse?> parseVoiceCommand(String text) async {
    await _pauseKnowledgeWork();
    if (_disposed || !_appActive || assistantBusy || busy) return null;
    final token = AssistantCancellation();
    _assistantCancellation = token;
    _fitnessChanged();
    try {
      final answer = await assistantService.respond(
        AssistantRequest(text, '', remoteConsent: true, purpose: 'command'),
        token,
      );
      if (token.cancelled ||
          _disposed ||
          !_appActive ||
          answer.origin != AssistantOrigin.remote) {
        return null;
      }
      return VoiceCommands.fromModel(answer.text);
    } on FormatException {
      return null;
    } finally {
      if (identical(_assistantCancellation, token)) {
        _assistantCancellation = null;
      }
      if (!_disposed) _fitnessChanged();
    }
  }

  String get weekReviewKey =>
      'week-review:${planDate(weekStart(clock()))}:${planDate(clock())}';
  Future<bool> generateWeekReview() => _requestReport(
    weekReviewKey,
    jsonEncode({
      'coverage': '仅获准用于AI的新导入及新增训练；不代表完整私人历史。',
      'facts': comparisonFacts(authorizedOnly: true),
      'recommended_course': recommendedCourse(),
    }),
  );
}
