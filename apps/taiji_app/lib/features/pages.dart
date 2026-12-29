import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/app_store.dart';
import '../data/apple_bridge.dart';
import '../data/daily_features_controller.dart';
import '../data/voice_action_controller.dart';
import '../domain/domain.dart';
import '../domain/jev_state.dart';
import '../domain/jev_coach.dart';
import '../domain/reply_speech_queue.dart';
import '../domain/reply_display.dart';
import '../platform/browser_composer.dart';
import 'visuals.dart';
import 'camera_preview.dart';
import 'course_library.dart';
import 'report_history.dart';
import 'report_preview.dart';
import 'fitness_views.dart';
import 'weekly_plan_page.dart';

part 'voice_automation.dart';

String pageTitle(String route) =>
    const {
      'detail': '八态依据',
      'plan': '今日方案',
      'prepare': '训练准备',
      'result': '本次结果',
      'privacy': '隐私与数据',
      'device': '设备与数据源',
      'goal': '睡眠目标',
      'settings': '系统设置',
      'reminders': '提醒设置',
      'health': '健康数据用途',
      'companion': '太极AI助手',
      'training-courses': '选择跟练课程',
      'weekly-plan': '本周训练',
      'courses': '课程',
      'policy': '隐私政策',
      'support': '帮助与支持',
    }[route] ??
    '太极';

class FeaturePage extends StatefulWidget {
  const FeaturePage({
    super.key,
    required this.route,
    required this.store,
    required this.bridge,
    required this.open,
    required this.start,
  });
  final String route;
  final AppStore store;
  final AppleBridge bridge;
  final Future<void> Function(String) open;
  final Future<void> Function() start;
  @override
  State<FeaturePage> createState() => _FeaturePageState();
}

class _FeaturePageState extends State<FeaturePage> with WidgetsBindingObserver {
  late final VoiceActionController actions;
  late final JevCoach jevCoach;
  bool jevCoachEnabled = false, jevCoachSpeech = false;
  int jevSpeechCompletion = 0;
  num? lastCoachFrame;

  bool get _coachActive =>
      mounted &&
      jevCoachEnabled &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      (widget.route == 'prepare' || widget.route == 'practice') &&
      (ModalRoute.of(context)?.isCurrent ?? false) &&
      s.active?.status == TrainingStatus.running &&
      !s.hasPendingFinish &&
      s.practiceCourseId != null &&
      !trainingVoiceEnabled &&
      daily.speechStatus == 'idle' &&
      s.cameraData['status'] == 'tracking' &&
      s.cameraData['matchReason'] == 'ready' &&
      s.currentCameraPoints.isNotEmpty;

  void _onCoachCamera() {
    if (!jevCoachEnabled) return;
    if (!_coachActive) {
      lastCoachFrame = null;
      unawaited(jevCoach.observe(DateTime.now(), {}, active: false));
      return;
    }
    final timestamp = s.cameraData['timestamp_ms'] as num?;
    if (timestamp == null || timestamp == lastCoachFrame) return;
    lastCoachFrame = timestamp;
    final parts = s.cameraData['matchParts'];
    final scores = <String, num>{};
    if (parts is Map) {
      for (final key in ['arms', 'torso', 'legs']) {
        final value = parts[key];
        if (value is num && value.isFinite && value >= 0 && value <= 100) {
          scores[key] = value;
        }
      }
    }
    unawaited(
      jevCoach.observe(
        DateTime.fromMillisecondsSinceEpoch(timestamp.toInt()),
        scores,
        active: true,
      ),
    );
  }

  Future<void> _toggleJevCoach() async {
    if (jevCoachEnabled) {
      jevCoach.reset();
      if (jevCoachSpeech) {
        final stopped = await daily.stopSpeech();
        if (!stopped.ok) {
          if (mounted) await message(stopped);
          return;
        }
        jevCoachSpeech = false;
      }
      await widget.bridge.disableJevCoach();
      if (mounted) setState(() => jevCoachEnabled = false);
      return;
    }
    final status = await widget.bridge.jevStatus();
    if (!status.ok || status.data['connected'] != true) {
      if (mounted) await info('动作提醒', '请先在八态依据中设置 Jev 密钥。');
      return;
    }
    final result = await widget.bridge.authorizeJevCoach();
    if (result.ok && mounted) setState(() => jevCoachEnabled = true);
  }

  VoiceActionResult? lastActionResult;
  bool trainingVoiceEnabled = false,
      musicWasPlaying = false,
      replyUsesCloud = true;
  void automationChanged(VoidCallback change) {
    if (mounted) setState(change);
  }

  AppStore get s => widget.store;
  StateSnapshot get reportSnapshot => s.snapshot;
  Future<void> openOrdinaryPrepare() async {
    if (s.active != null && !await s.finishTraining()) {
      if (mounted) await info('暂时无法开始', s.error ?? '上次练习尚未保存，请稍后重试。');
      return;
    }
    if (!mounted) return;
    if (s.active == null) {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        try {
          await const MethodChannel('taiji/course_media')
              .invokeMethod<void>('clearReference');
        } on MissingPluginException {
          // The channel is unavailable in component tests.
        }
      }
      s.practiceCourseTitle = null;
      s.practiceCourseId = null;
    }
    if (mounted) await widget.open('prepare');
  }

  int period = 1, offset = 0, goalChoice = 480;
  final input = TextEditingController();
  final inputFocus = FocusNode();
  final chatScroll = ScrollController();
  bool followChat = true, resumeAfterSpeechStop = false;
  VoidCallback? refreshSoundSheet;
  int visibleChatCount = -1;
  String? serviceMessage, pendingChatText;
  int draftRevision = 0;
  String lastDraft = '';
  void draftChanged() {
    if (input.text == lastDraft) return;
    lastDraft = input.text;
    draftRevision++;
    if (mounted) setState(() {});
  }

  ReplySpeechQueue? voiceReplySpeech;

  bool voiceCurrent(int intent) =>
      mounted &&
      s.voiceIntent == intent &&
      (ModalRoute.of(context)?.isCurrent ?? false);
  Future<void> sendDraft(String text) async {
    if (text.trim().isEmpty || s.assistantBusy) return;
    input.clear();
    final revision = draftRevision;
    final sent = await sendChat(text);
    if (mounted && !sent && revision == draftRevision && input.text.isEmpty) {
      input.text = text;
    }
  }

  Future<bool> startRecord() async {
    final bridge = widget.bridge;
    final intent = ++s.voiceIntent;
    final stopped = await daily.stopSpeech();
    if (!voiceCurrent(intent)) return false;
    if (!stopped.ok) {
      await message(stopped);
      return false;
    }
    final paused = await daily.music('pause', musicTrack, musicVolume);
    if (!voiceCurrent(intent)) return false;
    if (!paused.ok) {
      await message(paused);
      return false;
    }
    final reply = await bridge.startVoice();
    if (!voiceCurrent(intent)) {
      return false;
    }
    if (!reply.ok || !voiceChatActive) await message(reply);
    return reply.ok && voiceCurrent(intent);
  }

  String? periodScope;
  final chosenSources = <String, String>{};
  double? pendingVolume;
  late final DailyFeaturesController daily;
  String musicTrack = 'tea';
  double musicVolume = 0.6;
  int reminderHour = 9, reminderMinute = 0, quietStart = 1320, quietEnd = 480;
  bool reminderBusy = false;
  bool cloudVoice = false;
  bool voiceChatActive = false, voiceChatProcessing = false;
  bool voiceScreen = false, voiceMuted = false, voiceDictation = false;
  bool voiceSawRecording = false;
  final voiceTurns = <Map<String, String>>[];
  String voiceChatStage = '';
  bool previewReady = false, previewOpening = false;
  String? previewError;
  String cameraSource = 'lan';
  double previewAspect = 4 / 3;
  int countdown = 0, countdownGeneration = 0;
  String? spokenTrainingPhase;
  DateTime? spokenTrainingAt;
  static const voicePreview = '慢慢来，不用着急。放松肩膀，轻轻呼吸。我会陪你一起，找到舒服的节奏。';

  Future<void> selectCloudVoice() async {
    if (cloudVoice) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('启用温柔声音'),
        content: const Text(
          '主动朗读的文字将直接发送给 MiniMax 国内官方并产生按量费用，不会自动发送健康库或相机画面。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('暂不启用'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('同意并启用'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final stopped = await daily.stopSpeech();
    if (!mounted) return;
    if (!stopped.ok) {
      await message(stopped);
      return;
    }
    setState(() => cloudVoice = true);
  }

  Future<void> readReply(String text, {bool cloudAllowed = true}) async {
    await widget.bridge.cancelVoice();
    await message(
      await daily.speak(text, s.volume, cloud: cloudVoice && cloudAllowed),
    );
  }

  void dailyChanged() {
    if (jevCoachSpeech &&
        daily.speechStatus == 'idle' &&
        daily.speechCompletions > jevSpeechCompletion) {
      jevCoachSpeech = false;
    }
    if (daily.recordingStatus == 'recording') voiceSawRecording = true;
    if (mounted &&
        voiceSawRecording &&
        [
          'input_unavailable',
          'detection_failed',
        ].contains(daily.recordingStatus)) {
      voiceChatActive = false;
      voiceSawRecording = false;
      voiceMuted = true;
      serviceMessage = daily.recordingStatus == 'detection_failed'
          ? '人声检测暂不可用，请点麦克风重试，或继续输入文字。'
          : '没有收到麦克风信号。请停止电脑投屏控制，再直接在手机上点麦克风重试。';
    }
    if (mounted &&
        (voiceScreen || trainingVoiceEnabled) &&
        voiceChatActive &&
        !voiceChatProcessing &&
        daily.recordingStatus == 'quiet') {
      voiceChatActive = false;
      voiceSawRecording = false;
      unawaited(resumeVoiceConversation(playCue: false));
    }
    if ((voiceScreen || trainingVoiceEnabled) &&
        voiceChatActive &&
        voiceSawRecording &&
        daily.recordingStatus == 'idle' &&
        !voiceChatProcessing) {
      voiceChatActive = false;
      voiceSawRecording = false;
      voiceMuted = true;
      if (trainingVoiceEnabled) {
        trainingVoiceEnabled = false;
        actions.cancel();
        s.setVoiceConversationActive(false);
        unawaited(widget.bridge.trainingVoiceMode(false));
      }
    }
    if (mounted) setState(() {});
    if (mounted &&
        voiceChatActive &&
        !voiceChatProcessing &&
        daily.recordingStatus == 'ready') {
      voiceChatActive = false;
      voiceSawRecording = false;
      unawaited(completeVoiceChat());
    }
    refreshSoundSheet?.call();
  }

  Future<void> beginVoiceChat({bool conversation = false}) async {
    if (!daily.voiceAvailable) {
      await info('语音聊天', '请先连接 MiniMax。');
      return;
    }
    inputFocus.unfocus();
    voiceDictation = !conversation;
    voiceSawRecording = false;
    if (conversation && mounted) {
      voiceTurns.clear();
      s.setVoiceConversationActive(true);
      setState(() {
        voiceScreen = true;
        voiceMuted = false;
        serviceMessage = null;
      });
      unawaited(SystemSound.play(SystemSoundType.click));
    }
    voiceChatActive = true;
    if (!await startRecord()) {
      voiceChatActive = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> resumeVoiceConversation({bool playCue = true}) async {
    if (!mounted ||
        !(voiceScreen || trainingVoiceEnabled) ||
        voiceMuted ||
        voiceChatProcessing ||
        voiceChatActive) {
      return;
    }
    if (playCue) unawaited(SystemSound.play(SystemSoundType.click));
    s.setVoiceConversationActive(true);
    voiceDictation = false;
    voiceSawRecording = false;
    voiceChatActive = true;
    if (!await startRecord()) voiceChatActive = false;
  }

  Future<void> endVoiceConversation() async {
    voiceReplySpeech?.cancel();
    voiceChatActive = false;
    voiceSawRecording = false;
    s.cancelVoiceIntent();
    s.cancelAssistant();
    voiceTurns.clear();
    if (mounted) setState(() => voiceScreen = false);
    await widget.bridge.cancelVoice();
    await daily.stopSpeech();
    s.setVoiceConversationActive(false);
  }

  Future<void> toggleVoiceMute() async {
    if (voiceMuted || (!voiceChatActive && !voiceChatProcessing)) {
      setState(() {
        voiceMuted = false;
        serviceMessage = null;
      });
      await resumeVoiceConversation();
    } else {
      voiceChatActive = false;
      s.cancelVoiceIntent();
      s.cancelAssistant();
      voiceReplySpeech?.cancel();
      setState(() => voiceMuted = true);
      await widget.bridge.cancelVoice();
      await daily.stopSpeech();
      s.setVoiceConversationActive(false);
    }
  }

  Future<void> completeVoiceChat() async {
    voiceChatProcessing = true;
    voiceChatStage = '正在识别语音…';
    if (mounted) setState(() {});
    final intent = s.voiceIntent;
    final dictation = voiceDictation;
    final clock = Stopwatch()..start();
    final timing = <String, int>{};
    var answered = false;
    final speech = ReplySpeechQueue((sentence) async {
      if (!voiceCurrent(intent)) return;
      if (mounted) setState(() => voiceChatStage = '正在回答');
      final completion = daily.speechCompletions;
      final result = await daily
          .speak(sentence, s.volume, cloud: replyUsesCloud)
          .timeout(
            const Duration(seconds: 30),
            onTimeout: () {
              unawaited(daily.stopSpeech());
              return const BridgeReply('error', '语音生成超时，请稍后重试。');
            },
          );
      if (!voiceCurrent(intent)) return;
      if (!result.ok) throw result;
      timing.putIfAbsent('first_audio_ms', () => clock.elapsedMilliseconds);
      final deadline = DateTime.now().add(const Duration(minutes: 2));
      while (voiceCurrent(intent) && daily.speechCompletions == completion) {
        if (DateTime.now().isAfter(deadline)) {
          throw const BridgeReply('error', '声音播放未完成，请停止后重试。');
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    voiceReplySpeech = speech;
    try {
      final transcript = await widget.bridge.transcribeVoice().timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          unawaited(widget.bridge.cancelVoice());
          return const BridgeReply('error', '语音识别超时，请检查网络后重试。');
        },
      );
      timing['asr_ms'] = clock.elapsedMilliseconds;
      if (!voiceCurrent(intent)) return;
      if (!transcript.ok) {
        await message(transcript);
        return;
      }
      final text = (transcript.data['text'] as String? ?? '').trim();
      if (text.isEmpty) {
        await message(const BridgeReply('error', '没有听清，请再试一次。'));
        return;
      }
      if (dictation) {
        input.text = input.text.trim().isEmpty ? text : '${input.text} $text';
        return;
      }
      if (mounted) setState(() => voiceChatStage = '正在准备回复…');
      final sent = await sendChat(
        text,
        onPartial: (fragment) {
          if (!voiceCurrent(intent)) return;
          timing.putIfAbsent('first_reply_ms', () => clock.elapsedMilliseconds);
          speech.add(fragment);
        },
      );
      timing['reply_ms'] = clock.elapsedMilliseconds;
      if (!voiceCurrent(intent) ||
          !sent ||
          (lastActionResult == null && s.chat.isEmpty)) {
        return;
      }
      final reply = lastActionResult == null
          ? s.chat.last
          : <String, dynamic>{
              'source': 'action',
              'text': lastActionResult!.text,
            };
      if (reply['source'] != 'remote' && reply['source'] != 'action') {
        await daily.stopSpeech();
        return;
      }
      if (reply['source'] == 'remote') {
        voiceTurns.add({'role': 'user', 'content': text});
        voiceTurns.add({
          'role': 'assistant',
          'content': reply['text'] as String,
        });
      }
      if (voiceTurns.length > 8) {
        voiceTurns.removeRange(0, voiceTurns.length - 8);
      }
      if (!speech.receivedText) {
        speech.add(
          plainReply(
            lastActionResult?.metadata['speech_text'] as String? ??
                reply['text'] as String,
          ),
        );
      }
      await speech.finish();
      answered = true;
      if (lastActionResult?.metadata['end_listening'] == true) {
        if (trainingVoiceEnabled) await stopTrainingVoice(restore: false);
        if (voiceScreen) await endVoiceConversation();
      }
      if (lastActionResult?.route != null) await followActionRoute();
    } catch (error) {
      if (voiceCurrent(intent)) {
        await daily.stopSpeech();
        await message(
          error is BridgeReply
              ? error
              : const BridgeReply('error', '语音回复未完成，请重试。'),
        );
      }
    } finally {
      speech.cancel();
      if (identical(voiceReplySpeech, speech)) voiceReplySpeech = null;
      timing['total_ms'] = clock.elapsedMilliseconds;
      if (!dictation) unawaited(widget.bridge.recordVoiceLatency(timing));
      voiceChatProcessing = false;
      voiceChatStage = '';
      if (mounted) setState(() {});
      final resume = answered || resumeAfterSpeechStop;
      resumeAfterSpeechStop = false;
      if (resume &&
          voiceCurrent(intent) &&
          (voiceScreen || trainingVoiceEnabled) &&
          !voiceMuted) {
        unawaited(resumeVoiceConversation());
      }
    }
  }

  Future<void> refreshDaily() async {
    await daily.refresh();
    if (!mounted) return;
    if (daily.reminder['query_error'] != null) return;
    setState(() {
      reminderHour = daily.reminder['hour'] as int? ?? 9;
      reminderMinute = daily.reminder['minute'] as int? ?? 0;
      quietStart = daily.reminder['quiet_start'] as int? ?? 1320;
      quietEnd = daily.reminder['quiet_end'] as int? ?? 480;
    });
  }

  @override
  void didChangeMetrics() {
    if (widget.route == 'companion' && followChat) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && followChat && chatScroll.hasClients) {
          chatScroll.jumpTo(chatScroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refreshDaily());
      if (widget.route == 'prepare' && s.active == null && !previewReady) {
        unawaited(openPreview());
      }
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      jevCoach.reset();
      actions.cancel();
      if (trainingVoiceEnabled) unawaited(stopTrainingVoice(restore: false));
      s.cancelVoiceIntent();
      unawaited(widget.bridge.cancelVoice());
      if (widget.route == 'prepare') {
        countdownGeneration++;
        countdown = 0;
        previewReady = false;
        unawaited(widget.bridge.stopCamera());
      }
    }
  }

  @override
  void initState() {
    super.initState();
    input.addListener(draftChanged);
    jevCoach = JevCoach(widget.bridge.evaluateJevCoach, (text) async {
      if (_coachActive) {
        jevCoachSpeech = true;
        jevSpeechCompletion = daily.speechCompletions;
        final result = await daily.speak(text, s.volume);
        if (!result.ok) jevCoachSpeech = false;
      }
    });
    s.addListener(_onCoachCamera);
    if (widget.route == 'prepare') {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(openPreview()),
      );
    }
    goalChoice = widget.store.goal ?? 480;
    WidgetsBinding.instance.addObserver(this);
    daily = DailyFeaturesController(widget.bridge)..addListener(dailyChanged);
    actions = makeActions();
    unawaited(
      daily.initialize().then((_) {
        if (mounted) unawaited(refreshDaily());
      }),
    );
  }

  @override
  void dispose() {
    s.removeListener(_onCoachCamera);
    jevCoach.reset();
    if (jevCoachSpeech) unawaited(widget.bridge.stopSpeech());
    actions.dispose();
    if (trainingVoiceEnabled) {
      unawaited(widget.bridge.cancelVoice());
      unawaited(widget.bridge.trainingVoiceMode(false));
      s.setVoiceConversationActive(false);
    }
    countdownGeneration++;
    if (widget.route == 'prepare' && s.active == null && !s.trainingStarting) {
      unawaited(widget.bridge.stopCamera());
    }
    s.cancelVoiceIntent();
    WidgetsBinding.instance.removeObserver(this);
    daily.removeListener(dailyChanged);
    daily.dispose();
    if (widget.route == 'companion') {
      s.setVoiceConversationActive(false);
      voiceReplySpeech?.cancel();
      s.cancelAssistant();
      unawaited(widget.bridge.cancelVoice());
      unawaited(widget.bridge.stopSpeech());
    }
    input.removeListener(draftChanged);
    input.dispose();
    inputFocus.dispose();
    chatScroll.dispose();
    super.dispose();
  }

  Widget title(String text, String subtitle) => Padding(
    padding: const EdgeInsets.only(bottom: 20, top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text,
          style: const TextStyle(
            fontFamily: kIsWeb ? 'TaijiSans' : 'Songti SC',
            fontSize: 31,
            fontWeight: FontWeight.w700,
            color: green,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 7),
        caption(subtitle),
      ],
    ),
  );
  Future<void> message(BridgeReply reply) async {
    if (!mounted) return;
    final text = reply.message.isEmpty
        ? (reply.ok ? '操作完成' : '当前不可用')
        : reply.message;
    setState(() => serviceMessage = text);
    refreshSoundSheet?.call();
    if (widget.route == 'companion') return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> info(String title, String text) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Widget row(
    String text,
    String sub,
    IconData icon,
    VoidCallback tap, {
    Key? key,
    bool compact = false,
  }) => Surface(
    padding: EdgeInsets.zero,
    bottomMargin: compact ? 8 : 14,
    child: Material(
      color: Colors.transparent,
      child: ListTile(
        key: key,
        contentPadding: EdgeInsets.symmetric(
          horizontal: 18,
          vertical: compact ? 2 : 6,
        ),
        leading: Icon(icon, color: green, size: 27),
        title: Text(
          text,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(sub, style: const TextStyle(color: muted, fontSize: 13)),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: tap,
      ),
    ),
  );
  Widget imageHeading(String text, String subtitle, {bool compact = false}) =>
      Column(
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: ReferenceScene(scene: compact ? 'practice' : 'hero'),
            ),
          ),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: kIsWeb ? 'TaijiSans' : 'Songti SC',
              fontSize: 34,
              fontWeight: FontWeight.w700,
              color: green,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: muted,
              fontSize: 14,
              letterSpacing: 2,
            ),
          ),
          SizedBox(height: MediaQuery.sizeOf(context).height < 700 ? 8 : 22),
        ],
      );
  Widget hero({bool compact = false, StateSnapshot? snapshot}) => Surface(
    color: sage.withValues(alpha: .65),
    landscape: true,
    child: Column(
      children: [
        Row(
          children: [
            const Icon(Icons.circle, size: 6, color: gold),
            const SizedBox(width: 7),
            Expanded(child: caption('每日一观 · 客观记录')),
          ],
        ),
        Bagua(
          state: (snapshot ?? s.snapshot).state ?? EightState.kun,
          size: compact ? 110 : 160,
        ),
        Text(
          (snapshot ?? s.snapshot).state == null
              ? '坤 · 暂定（资料不足）'
              : '${(snapshot ?? s.snapshot).state!.chineseName} · ${(snapshot ?? s.snapshot).state!.label}',
          style: const TextStyle(
            fontFamily: kIsWeb ? 'TaijiSans' : 'Songti SC',
            fontSize: 27,
            fontWeight: FontWeight.w700,
            color: green,
          ),
        ),
        const SizedBox(height: 7),
        caption(
          (snapshot ?? s.snapshot).state == null
              ? '这是资料不足时的占位，不代表身体状况；补充记录后更新。'
              : '看见动静与节律，依照自己的安排慢慢来。',
        ),
        const SizedBox(height: 8),
      ],
    ),
  );
  Widget metrics({StateSnapshot? snapshot}) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final items = [
          metric(
            '睡眠目标',
            (snapshot ?? s.snapshot).sleep,
            Icons.nightlight_round,
          ),
          metric(
            '近期运动',
            (snapshot ?? s.snapshot).activity,
            Icons.directions_walk_rounded,
          ),
          metric(
            '作息规律',
            (snapshot ?? s.snapshot).regularity,
            Icons.timeline_rounded,
          ),
        ];
        if (constraints.maxWidth < 340 ||
            MediaQuery.textScalerOf(context).scale(14) > 18) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in items)
                Padding(padding: const EdgeInsets.only(bottom: 8), child: item),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: items[i]),
            ],
          ],
        );
      },
    ),
  );
  Widget metric(String label, MetricResult m, IconData icon) => InkWell(
    borderRadius: BorderRadius.circular(18),
    onTap: () => info(label, metricExplanation(label, m)),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: green.withValues(alpha: .08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: green),
          const SizedBox(height: 8),
          Text(label, style: const TextStyle(fontSize: 13, color: muted)),
          const SizedBox(height: 5),
          Text(
            m.value == null
                ? '—'
                : '${m.value!.round()}${label == '作息规律' ? '分' : '%'}',
            style: const TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.w600,
              color: green,
            ),
          ),
          if (m.value != null && label != '近期运动') ...[
            const SizedBox(height: 9),
            LinearProgressIndicator(
              value: (m.value! / 100).clamp(0, 1),
              minHeight: 4,
              color: green,
              backgroundColor: sage,
            ),
          ],
          const SizedBox(height: 5),
          Text(
            m.value == null
                ? '待记录'
                : label == '近期运动'
                ? '相对个人基线'
                : '参考数值',
            style: const TextStyle(fontSize: 13, color: muted),
          ),
        ],
      ),
    ),
  );

  String metricExplanation(String label, MetricResult m) {
    final raw = m.raw?.toStringAsFixed(1) ?? '暂无';
    final reference = m.reference?.toStringAsFixed(1) ?? '暂无';
    final values = switch (label) {
      '睡眠目标' =>
        '${m.raw == null ? '还没有可读的主睡眠' : '主睡眠：$raw 分钟'}\n${m.reference == null ? '还没设置睡眠目标' : '个人目标：$reference 分钟'}',
      '近期运动' => '近 3 日平均运动：$raw 分钟/日\n历史运动中位数：$reference 分钟/日',
      _ => '睡眠中点偏移：$raw 分钟\n历史个人睡眠中点：${clockLabel(m.reference)}',
    };
    return '$values\n${m.reason == null ? '已有可比记录' : reason(m.reason!)}';
  }

  @override
  Widget build(BuildContext context) {
    if (widget.route == 'weekly-plan') {
      return WeeklyPlanPage(store: s, bridge: widget.bridge, open: widget.open);
    }
    if (widget.route == 'memory') return PersonalMemoryPage(store: s);
    if (widget.route == 'training-history') {
      return TrainingHistoryPage(store: s);
    }
    if (widget.route == 'companion' && voiceScreen) {
      return voiceConversationScreen();
    }
    if (widget.route == 'prepare' ||
        (widget.route == 'practice' && s.active != null)) {
      return fullScreenTraining();
    }
    if (widget.route == 'courses' ||
        widget.route == 'training-courses' ||
        widget.route.startsWith('course:')) {
      return CourseLibrary(
        store: s,
        bridge: widget.bridge,
        trainingMode:
            widget.route == 'training-courses' ||
            widget.route.startsWith('course:'),
        requestedCourseId: widget.route.startsWith('course:')
            ? widget.route.substring(7)
            : null,
        openPractice: openOrdinaryPrepare,
        openCoursePractice: (id, title) async {
          if (s.active == null) {
            s.practiceCourseId = id;
            s.practiceCourseTitle = title;
          }
          await widget.open('prepare');
        },
      );
    }
    final children = switch (widget.route) {
      'onboarding' => onboarding(),
      'today' => today(),
      'detail' => detail(),
      'plan' => plan(),
      'practice' => practice(),
      'result' => result(),
      'records' => records(),
      'companion' => companion(),
      'profile' => profile(),
      'device' => device(),
      'privacy' => privacy(),
      'goal' => goal(),
      'settings' => settings(),
      'health' => health(),
      'reminders' => reminders(),
      'policy' => policy(),
      'support' => support(),
      _ => [caption('页面暂不可用')],
    };
    if (widget.route == 'companion' && visibleChatCount != s.chat.length) {
      visibleChatCount = s.chat.length;
      if (followChat && s.chat.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && chatScroll.hasClients && followChat) {
            chatScroll.jumpTo(chatScroll.position.maxScrollExtent);
          }
        });
      }
    }
    final scroll = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (widget.route == 'companion' &&
            notification is ScrollUpdateNotification &&
            notification.dragDetails != null) {
          followChat = notification.metrics.extentAfter < 48;
        }
        return false;
      },
      child: SingleChildScrollView(
        key: ValueKey('page-${widget.route}'),
        controller: widget.route == 'companion' ? chatScroll : null,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (widget.route == 'today' && constraints.maxWidth >= 800) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children.take(2).toList(),
                    ),
                  ),
                  const SizedBox(width: 28),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 36),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: children.skip(2).toList(),
                      ),
                    ),
                  ),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            );
          },
        ),
      ),
    );
    if (widget.route != 'companion') return scroll;
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          Expanded(child: scroll),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight * .55),
            child: SingleChildScrollView(
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (serviceMessage != null)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            serviceMessage!,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      chatComposer(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget chatComposer() {
    if (voiceDictation && daily.recordingStatus == 'recording') {
      return Row(
        children: [
          const Icon(Icons.mic_none_rounded),
          Expanded(child: voiceWaveform()),
          IconButton(
            key: const Key('finish-dictation'),
            tooltip: '完成语音输入',
            onPressed: () async => message(await widget.bridge.stopVoice()),
            icon: const Icon(Icons.check_circle),
          ),
        ],
      );
    }
    if (kIsWeb) {
      if (ModalRoute.isCurrentOf(context) == false) {
        return const SizedBox(height: 76);
      }
      return browserChatComposer(
        controller: input,
        processing: voiceChatProcessing,
        onSend: () => unawaited(sendDraft(input.text)),
        onDictate: () => unawaited(beginVoiceChat()),
        onConversation: () => unawaited(beginVoiceChat(conversation: true)),
      );
    }
    return TextField(
      key: const Key('chat-input'),
      controller: input,
      focusNode: inputFocus,
      onTap: () =>
          SystemChannels.textInput.invokeMethod<void>('TextInput.show'),
      onTapOutside: (_) => inputFocus.unfocus(),
      minLines: 1,
      maxLines: 3,
      decoration: InputDecoration(
        hintText: '输入想说的话…',
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(22),
          borderSide: BorderSide.none,
        ),
        prefixIcon: input.text.trim().isEmpty
            ? IconButton(
                key: const Key('record-voice'),
                tooltip: '语音输入',
                onPressed: voiceChatProcessing
                    ? null
                    : () async {
                        if (daily.recordingStatus == 'recording') {
                          await message(await widget.bridge.stopVoice());
                        } else {
                          await beginVoiceChat();
                        }
                      },
                icon: const Icon(Icons.mic_none_rounded),
              )
            : null,
        suffixIcon: IconButton(
          key: Key(input.text.trim().isEmpty ? 'voice-chat' : 'send-message'),
          tooltip: input.text.trim().isEmpty ? '语音聊天' : '发送',
          onPressed: voiceChatProcessing
              ? null
              : () async {
                  if (input.text.trim().isNotEmpty) {
                    await sendDraft(input.text);
                  } else if (daily.recordingStatus == 'recording') {
                    await message(await widget.bridge.stopVoice());
                  } else {
                    await beginVoiceChat(conversation: true);
                  }
                },
          icon: CircleAvatar(
            backgroundColor: Colors.black,
            child: Icon(
              input.text.trim().isEmpty ? Icons.graphic_eq : Icons.arrow_upward,
              color: Colors.white,
            ),
          ),
        ),
      ),
      onSubmitted: (v) async {
        await sendDraft(v);
      },
    );
  }

  Future<bool> sendChat(
    String text, {
    void Function(String fragment)? onPartial,
  }) async {
    if (text.trim().isEmpty || s.assistantBusy) return false;
    followChat = true;
    setState(() => pendingChatText = text.trim());
    try {
      lastActionResult = null;
      replyUsesCloud = true;
      final action = await actions.submit(text);
      if (action != null) {
        lastActionResult = action;
        replyUsesCloud = action.cloudSpeech;
        if (trainingVoiceEnabled &&
            const ['stop', 'pause'].contains(action.metadata['music_action'])) {
          musicWasPlaying = false;
        }
        if (!voiceScreen &&
            !trainingVoiceEnabled &&
            action.metadata['read_requested'] == true) {
          await readReply(
            plainReply(
              action.metadata['speech_text'] as String? ?? action.text,
            ),
            cloudAllowed: action.cloudSpeech,
          );
        }
        if (!voiceScreen && !trainingVoiceEnabled && action.route != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(followActionRoute());
          });
        }
        return true;
      }
      return await s.sendMessage(
        text,
        conversationHistory: (voiceScreen || trainingVoiceEnabled)
            ? List.of(voiceTurns)
            : const [],
        voice: voiceScreen || trainingVoiceEnabled,
        onPartial: onPartial,
      );
    } finally {
      if (mounted) setState(() => pendingChatText = null);
    }
  }

  List<Widget> fitnessActionWidgets(Map<String, dynamic> item) {
    final course = item['course'];
    final ids = item['record_ids'] as List? ?? [];
    return [
      if (item['show_plan'] == true || item['week_report'] == true)
        TextButton.icon(
          onPressed: () async {
            if (voiceScreen) await endVoiceConversation();
            if (mounted) await widget.open('weekly-plan');
          },
          icon: const Icon(Icons.calendar_view_week),
          label: const Text('查看本周训练与报告'),
        ),
      if (item['week_report'] == true)
        TextButton(
          onPressed: () => stopReplySpeech(),
          child: const Text('停止朗读'),
        ),
      for (final id in ids.take(3))
        TextButton.icon(
          onPressed: () async {
            if (voiceScreen) await endVoiceConversation();
            if (!mounted) return;
            await Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => TrainingRecordPage(store: s, id: id as String),
              ),
            );
          },
          icon: const Icon(Icons.history, size: 18),
          label: Text('查看记录 ${ids.length > 1 ? ids.indexOf(id) + 1 : ''}'),
        ),
      if (course is Map) ...[
        Text(
          course['title'] as String,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        FilledButton.icon(
          key: ValueKey('recommended-${course['id']}'),
          onPressed: () async {
            if (voiceScreen) await endVoiceConversation();
            if (mounted) await widget.open('course:${course['id']}');
          },
          icon: const Icon(Icons.play_arrow),
          label: const Text('开始跟练'),
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: () => s.rateCourse(course['id'] as String, true),
              child: const Text('适合我'),
            ),
            TextButton(
              onPressed: () => s.rateCourse(course['id'] as String, false),
              child: const Text('不太适合'),
            ),
          ],
        ),
      ],
    ];
  }

  Widget voiceWaveform() => SizedBox(
    key: const Key('dictation-waveform'),
    height: 42,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < 21; i++)
          Container(
            width: 3,
            height: 3 + daily.voiceLevel * (8 + (i % 5) * 5),
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ],
    ),
  );

  Widget voiceConversationScreen() => SafeArea(
    child: Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: IconButton(
            key: const Key('voice-end'),
            tooltip: '结束语音对话',
            onPressed: endVoiceConversation,
            icon: const Icon(Icons.close),
          ),
        ),
        const Spacer(),
        AnimatedScale(
          key: const Key('voice-orb-scale'),
          scale:
              1 +
              (daily.recordingStatus == 'recording'
                  ? daily.voiceLevel * .3
                  : 0),
          duration: const Duration(milliseconds: 120),
          child: const SizedBox(
            key: Key('voice-orb'),
            width: 190,
            height: 190,
            child: TaijiMark(size: 190),
          ),
        ),
        const SizedBox(height: 36),
        Text(
          serviceMessage != null && !voiceChatProcessing
              ? serviceMessage!
              : voiceMuted
              ? '麦克风已关闭'
              : voiceChatStage.isNotEmpty
              ? voiceChatStage
              : daily.recordingStatus == 'recording'
              ? '正在聆听'
              : daily.speechStatus == 'speaking'
              ? '正在回答'
              : '点麦克风继续',
          textAlign: TextAlign.center,
        ),
        if (s.fitnessEnabled && s.chat.lastOrNull?['role'] == 'assistant')
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            child: SingleChildScrollView(
              child: Column(children: fitnessActionWidgets(s.chat.last)),
            ),
          ),
        if (daily.speechStatus != 'idle')
          TextButton(
            key: const Key('voice-stop-reply'),
            onPressed: () => stopReplySpeech(),
            child: const Text('停止朗读'),
          ),
        const Spacer(),
        IconButton.filled(
          key: const Key('voice-mute'),
          tooltip: voiceMuted || (!voiceChatActive && !voiceChatProcessing)
              ? '继续聆听'
              : '静音',
          onPressed: toggleVoiceMute,
          icon: Icon(voiceMuted ? Icons.mic_off : Icons.mic),
        ),
        const SizedBox(height: 30),
      ],
    ),
  );

  List<Widget> policy() => kIsWeb
      ? [
          title('隐私与数据', '本人私网与服务电脑'),
          caption(
            '网页的健康、训练、聊天与个人档案副本保存在你的 Mac mini。手机原资料保留，Apple 健康由手机读取后主动同步；网页不能直接读取 Apple 健康。\n\n相机画面和实时关节点只在打开网页的设备上处理，不发送给模型供应商。主动开启的录音会经本人服务电脑发送给 MiniMax 转写；聊天及云朗读继续使用 MiniMax 国内官方。单独启用 Jev 后，仅将该用途所需摘要发送给 TypeSafe，在美国处理；可以随时关闭。原有健康与旧聊天不会因私网同步自动获得模型处理授权。\n\n模型密钥只保存在服务电脑的系统钥匙串，不保存在浏览器。退出页面或取消会停止本次录音与待播内容。关闭网页后不能保证相机、语音持续运行；提醒由手机同步后使用原生通知。\n\nJSON 和结构 CSV 包含聊天；导出交给本人选择的下载或分享位置。清除网页资料会清除服务电脑的本项目记录备份和档案副本，不删除手机原库或 Apple 健康原件。没有广告或健康营销。',
          ),
        ]
      : [
          title('隐私政策', '2026年11月5日 · 本机可离线阅读'),
          const Text(
            '开发者：太极应用团队\n支持邮箱：support@example.invalid\n\n本App无需账户。健康记录经本人同意及系统授权只读，睡眠、运动分钟、步数与锻炼在本机用于节律分类和回顾，不写入Apple健康，不上传健康库。原始健康副本在成功同步时按最近45天裁剪；摘要、目标、历史、聊天和练习记录保留到本人删除。静置不自动定时清除。\n\n跟练画面仅在 iPhone 本机由 MediaPipe 或 Apple Vision 处理，不上传；拍摄课程是单独的主动操作，视频保存在本机。暂停、离页、锁屏或后台停止跟练相机，回来需主动继续。外部课程链接仅在主动播放时连接来源。麦克风由主动录音触发，最多15秒；停止说话后录音会发送至 MiniMax 转写，离页会清理临时录音。\n\n本人主动启用 Jev 后，睡眠时长与目标、近期运动均值及基线、睡眠中点偏差会发送给 TypeSafe Jev，在美国处理并可能产生费用；可以在八态依据中关闭。未启用时不发送这些摘要。主动启用 Jev 动作提醒后，部位匹配度、偏差持续时间和提醒间隔会发送给 TypeSafe，不发送相机画面、视频或关节坐标；练习页可关闭。联网聊天文字、录音转写和主动朗读直接发送至 MiniMax 国内官方；语音连续对话会携带本次对话的近期文字，经允许的训练与日摘要、对话偏好可用于AI报告、历史问答与记忆整理；可在我的AI档案关闭。原有健康库和相机画面不自动发送。MiniMax 密钥存放于本机钥匙串，第三方留存以其政策为准。系统朗读、本地音景与文字输入可离线使用。\n\n完整JSON/结构CSV含聊天、目标、摘要、判定和训练；逐日CSV只含日摘要。导出由本人选择分享去向，导出不是已验证的恢复备份。清理副本不删除Apple健康原件、系统权限或另存文件。可以在iPhone设置中关闭健康、相机、麦克风、通知权限；在App中断开云语音配对。没有广告、追踪或健康营销。\n\n八态和动作计数是日常辅助，不能诊断或代替专业教学。',
          ),
          TextButton(
            onPressed: () => widget.open('support'),
            child: const Text('联系支持'),
          ),
        ];
  List<Widget> support() => [
    title('帮助与支持', '太极应用团队'),
    const SelectableText('support@example.invalid'),
    const SizedBox(height: 12),
    const Text(
      '反馈时请提供关于页中的版本号、操作步骤与错误类别。不要发送健康数值、聊天正文、录音、相机画面或任何密钥。\n\n健康授权在“我的 → 设备与数据源”中主动请求；系统不告知App所有读取授权状态，空结果不能推断拒绝。Apple Watch经配对iPhone的健康库提供历史记录。\n\n联网语音需先在太极AI助手中配置 MiniMax 国内平台密钥；未配置时可用系统朗读。',
    ),
  ];

  List<Widget> onboarding() => [
    title('一动一静，\n自有节律', '太极 · 你的本地日常伙伴'),
    const Center(child: Companion(size: 220)),
    const SizedBox(height: 20),
    Surface(
      landscape: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading('先看记录，再做安排'),
          caption(
            kIsWeb
                ? '睡眠、运动与作息构成八种日常节律状态。它不是健康等级，也不是医学诊断。\n\n资料保存在你的服务电脑，手机原资料保留。开始使用不会自动打开相机或发送健康资料。'
                : '睡眠、运动与作息构成八种日常节律状态。它不是健康等级，也不是医学诊断。\n\n数据保存在这台 iPhone；启动时不读取健康、不打开摄像头。无需注册。',
          ),
        ],
      ),
    ),
    primary(
      '开始使用',
      () => s.chooseMode(DataMode.healthkit),
      key: const Key('choose-real'),
    ),
    TextButton(
      onPressed: () => widget.open('health'),
      child: const Text('了解数据如何使用'),
    ),
  ];
  List<Widget> today() => [
    imageHeading('此刻，慢下来', '练太极 · 调作息 · 稳身心'),
    if (!kIsWeb)
      Center(
        child: TextButton(
          key: const Key('home-state'),
          onPressed: () => widget.open('detail'),
          child: Text(
            s.snapshot.state == null
                ? '坤 · 暂定（资料不足） · 查看依据'
                : '${s.stateName} · 查看依据',
          ),
        ),
      ),
    illustratedPrimary(
      kIsWeb && s.active != null ? '返回上次跟练' : '开始太极',
      () => widget.open(kIsWeb && s.active != null ? 'practice' : 'courses'),
    ),
    LayoutBuilder(
      builder: (context, constraints) {
        Widget card(
          String label,
          String sub,
          IconData icon,
          String route,
          Key key,
        ) => Surface(
          child: InkWell(
            key: key,
            onTap: () => widget.open(route),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 28),
                const SizedBox(height: 6),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                caption(sub),
              ],
            ),
          ),
        );
        final cards = [
          card(
            'AI 陪伴',
            '聊天 · 语音',
            Icons.chat_bubble_outline,
            'companion',
            const Key('tab-companion'),
          ),
          card(
            '健康报告',
            '睡眠 · 活动',
            Icons.bar_chart,
            'records',
            const Key('tab-records'),
          ),
        ];
        return MediaQuery.textScalerOf(context).scale(1) > 1.6
            ? Column(children: cards)
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: cards[0]),
                  const SizedBox(width: 10),
                  Expanded(child: cards[1]),
                ],
              );
      },
    ),
  ];
  List<Widget> detail() => [
    title('八态依据', '每一爻，都有记录可循'),
    hero(compact: true, snapshot: reportSnapshot),
    metrics(snapshot: reportSnapshot),
    Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading(
            reportSnapshot.state == null
                ? '状态占位 · 资料不足'
                : reportSnapshot.assessmentProvider == 'jev'
                ? 'Jev 判断'
                : '本机规则判断',
          ),
          caption(s.jevError ?? '可选择启用 Jev 判断今日状态；未启用时使用本机规则。'),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                key: const Key('configure-jev'),
                onPressed: () async {
                  await message(await widget.bridge.configureJev());
                },
                child: const Text('设置 Jev 密钥'),
              ),
              TextButton(
                onPressed: s.jevBusy
                    ? null
                    : () async {
                        final status = await widget.bridge.jevStatus();
                        if (!status.ok || status.data['connected'] != true) {
                          if (mounted) await info('Jev 判断', '请先设置 Jev 密钥。');
                          return;
                        }
                        if (status.data['consent'] != true) {
                          final consent = await widget.bridge.authorizeJev();
                          if (!consent.ok) return;
                        }
                        await s.refreshJev(
                          JevStateService(widget.bridge.evaluateJev),
                        );
                      },
                child: Text(s.jevBusy ? '判断中…' : '启用或更新 Jev'),
              ),
              TextButton(
                onPressed: () async {
                  await widget.bridge.disableJev();
                  s.clearJev();
                },
                child: const Text('关闭 Jev'),
              ),
            ],
          ),
        ],
      ),
    ),
    Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading('三个维度 · 一个清晰依据'),
          for (final e in [
            ('睡眠目标', reportSnapshot.sleep),
            ('近期运动', reportSnapshot.activity),
            ('作息规律', reportSnapshot.regularity),
          ])
            ListTile(
              leading: CircleAvatar(
                backgroundColor: sage,
                child: Icon(
                  e.$1 == '睡眠目标'
                      ? Icons.nights_stay_outlined
                      : e.$1 == '近期运动'
                      ? Icons.directions_walk
                      : Icons.schedule,
                  color: green,
                ),
              ),
              title: Text(
                e.$1,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(metricExplanation(e.$1, e.$2)),
            ),
        ],
      ),
    ),
    heading('认识八态'),
    Wrap(
      spacing: 6,
      runSpacing: 6,
      children: EightState.values
          .map(
            (state) => ActionChip(
              label: Text('${state.chineseName} · ${state.label}'),
              onPressed: () => info(
                '${state.chineseName} · ${state.label}',
                '这是日常节律分类，不是好坏等级。点击只查看说明，不会更改你的状态。\n${stateDescription(state)}',
              ),
            ),
          )
          .toList(),
    ),
    const SizedBox(height: 16),
    caption('日常节律分类，不代表身体是否健康。工程原型阈值未经健康效果验证。'),
    TextButton(
      onPressed: () => widget.open('goal'),
      child: const Text('调整个人睡眠目标'),
    ),
    primary('查看今日方案', () => widget.open('plan'), key: const Key('open-plan')),
  ];
  List<Widget> plan() => [
    title('今日方案', '安排可以选择，休息也有位置'),
    Surface(child: Text(s.planReason)),
    Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading('01  起势 · 文字步骤'),
          caption('工程文字步骤 · 版本 0.1\n尚未经教学审核，不是标准课程或医学处方。'),
          const SizedBox(height: 12),
          RadioGroup<String>(
            groupValue: s.selectedPlan,
            onChanged: (v) {
              if (v != null) s.selectPlan(v);
            },
            child: Column(
              children: [
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'qishi-3',
                  title: const Text('舒缓版 · 3 分钟'),
                  subtitle: const Text('按文字步骤，自主跟练'),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'qishi-1',
                  title: const Text('短版 · 1 分钟'),
                  subtitle: const Text('时间更少，也可随时结束'),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'rest',
                  title: const Text('今天先休息'),
                  subtitle: const Text('不创建训练记录'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading('02  安静片刻'),
          caption('可在陪伴页主动选择本地音景，也可以无声休息。'),
          TextButton(
            key: const Key('plan-open-soundscape'),
            onPressed: () => widget.open('companion'),
            child: const Text('打开本地音景'),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: s.restDone,
            onChanged: (v) => s.completeRest(v ?? false),
            title: const Text('我已完成一次休息'),
            subtitle: const Text('手动非计分记录，与训练分开保存'),
          ),
        ],
      ),
    ),
    primary(
      s.selectedPlan == 'rest' ? '保留休息安排' : '前往训练准备',
      s.selectedPlan == 'rest'
          ? () => info('休息安排已保留', '今天不创建训练，不增加运动量。你随时可以回来更换。')
          : openOrdinaryPrepare,
      key: const Key('plan-start'),
    ),
    TextButton(
      onPressed: () => Navigator.of(context).pop(),
      child: const Text('暂时跳过，返回'),
    ),
    caption('选择不等于完成；跟练完成状态只来自已保存的会话。'),
  ];
  Widget trainingControls() => Wrap(
    spacing: 12,
    children: [
      FilledButton.icon(
        key: const Key('pause-resume'),
        style: FilledButton.styleFrom(
          shape: const StadiumBorder(),
          minimumSize: const Size(124, 56),
          side: const BorderSide(color: Colors.white),
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
        ),
        onPressed: s.trainingBusy || s.hasPendingFinish
            ? null
            : () async {
                if (s.active!.status == TrainingStatus.running) {
                  await s.pauseTraining();
                  await daily.stopSpeech();
                } else {
                  await s.resumeTraining(camera: widget.bridge);
                }
              },
        icon: Icon(
          s.active!.status == TrainingStatus.running
              ? Icons.pause
              : Icons.play_arrow,
        ),
        label: Text(s.active!.status == TrainingStatus.running ? '暂停' : '继续'),
      ),
      OutlinedButton.icon(
        key: const Key('finish-training'),
        style: OutlinedButton.styleFrom(
          shape: const StadiumBorder(),
          minimumSize: const Size(124, 56),
          side: const BorderSide(color: Colors.white),
          backgroundColor: Colors.white,
          foregroundColor: Colors.black,
        ),
        onPressed: s.trainingBusy
            ? null
            : () async {
                final intent = s.voiceIntent;
                final finished = await s.finishTraining();
                await daily.stopSpeech();
                if (finished &&
                    mounted &&
                    s.voiceIntent == intent &&
                    (ModalRoute.of(context)?.isCurrent ?? false)) {
                  await widget.open('result');
                }
              },
        icon: const Icon(Icons.stop),
        label: Text(s.hasPendingFinish ? '重试保存结束' : '结束'),
      ),
    ],
  );
  String get cameraHint =>
      const {
        'tracking': '已识别单人全身 · 请自然缓慢抬臂再落臂',
        'no_person': kIsWeb ? '请固定摄像头，让单人全身入镜' : '请把手机放稳，让单人全身入镜',
        'multiple_people': '画面中有多人，本段不计数',
        'low_confidence': '关键点不清晰，请调整距离与光线；本段不计数',
        'recognition_error': '本段未能识别，不计数',
        'interrupted': '相机已中断，请主动继续',
      }[s.cameraData['status']] ??
      '等待单人全身入镜';
  bool get previewRouteCurrent =>
      mounted && (ModalRoute.of(context)?.isCurrent ?? false);
  Future<void> openPreview() async {
    if (!previewRouteCurrent || previewOpening) return;
    previewOpening = true;
    final generation = countdownGeneration;
    if (kIsWeb) {
      final selected = await widget.bridge.cameraSource();
      if (!previewRouteCurrent || generation != countdownGeneration) {
        previewOpening = false;
        return;
      }
      if (selected.ok) cameraSource = selected.data['source'] as String;
    }
    if (s.practiceCourseId != null) {
      final video = await widget.bridge.prepareCourseVideo(s.practiceCourseId!);
      if (!previewRouteCurrent || generation != countdownGeneration) {
        previewOpening = false;
        return;
      }
      if (!video.ok) {
        setState(() {
          previewOpening = false;
          previewError = video.message;
        });
        return;
      }
    }
    final result = await widget.bridge.startCamera('preview');
    previewOpening = false;
    if (!previewRouteCurrent || generation != countdownGeneration) {
      await widget.bridge.stopCamera();
      return;
    }
    setState(() {
      previewReady = result.ok;
      previewError = result.ok ? null : result.message;
      final aspect = result.data['frameAspect'];
      if (aspect is num) previewAspect = aspect.toDouble();
    });
    if (!result.ok) await message(result);
  }

  Future<void> changeCameraSource(String? source) async {
    if (source == null || previewOpening || countdown > 0) return;
    final generation = ++countdownGeneration;
    setState(() {
      previewOpening = true;
      previewReady = false;
      previewError = null;
    });
    final selected = await widget.bridge.cameraSource(source);
    if (!previewRouteCurrent || generation != countdownGeneration) {
      await widget.bridge.stopCamera();
      return;
    }
    setState(() {
      previewOpening = false;
      if (selected.ok) cameraSource = selected.data['source'] as String;
      previewError = selected.ok ? null : selected.message;
    });
    if (selected.ok) await openPreview();
  }

  Future<void> startCountdown() async {
    final generation = ++countdownGeneration;
    for (var value = 3; value > 0; value--) {
      if (!mounted || generation != countdownGeneration) return;
      setState(() => countdown = value);
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!mounted || generation != countdownGeneration) return;
    await widget.start();
    if (mounted) setState(() => countdown = 0);
  }

  Future<void> startCameraTraining() async {
    if (!previewReady) await openPreview();
    if (mounted && previewReady) await startCountdown();
  }

  Widget fullScreenTraining() {
    final preparing = widget.route == 'prepare' && s.active == null;
    final needsDuration =
        s.active == null &&
        s.practiceCourseId == null &&
        s.selectedPlan == 'rest';
    final running =
        !preparing &&
        s.active?.status == TrainingStatus.running &&
        !s.hasPendingFinish;
    final points = running ? s.currentCameraPoints : <String, dynamic>{};
    final valid =
        running && points.isNotEmpty && s.cameraData['status'] == 'tracking';
    final phase = s.cameraData['phase'];
    if (!trainingVoiceEnabled &&
        running &&
        (ModalRoute.of(context)?.isCurrent ?? false) &&
        s.practiceCourseId == null &&
        valid &&
        (phase == 'low' || phase == 'raised') &&
        phase != spokenTrainingPhase &&
        (spokenTrainingAt == null ||
            DateTime.now().difference(spokenTrainingAt!).inSeconds >= 4)) {
      spokenTrainingPhase = phase as String;
      spokenTrainingAt = DateTime.now();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !trainingVoiceEnabled &&
            s.active?.status == TrainingStatus.running) {
          unawaited(
            daily.speak(
              phase == 'low' ? '放松肩膀，缓缓抬起双臂。' : '轻轻呼吸，双臂缓缓落下。',
              s.volume,
            ),
          );
        }
      });
    }
    String score(dynamic value) =>
        running &&
            (valid || s.cameraData['matchReason'] == 'ready') &&
            value is num &&
            value.isFinite &&
            value >= 0 &&
            value <= 100
        ? '${value.round()}'
        : '—';
    final parts = s.cameraData['matchParts'];
    final scores = parts is Map ? parts : const {};
    String courseHint() {
      final observed = <(String, num)>[];
      for (final item in const [
        ('手臂', 'arms'),
        ('躯干', 'torso'),
        ('腿部', 'legs'),
      ]) {
        final value = scores[item.$2];
        if (value is num && value.isFinite && value >= 0 && value <= 100) {
          observed.add((item.$1, value));
        }
      }
      if (observed.isEmpty) {
        return switch (s.cameraData['matchReason']) {
          'person' => '正在寻找清晰的全身动作，请调整距离和光线。',
          'reference' => '课程动作参考未就绪。',
          'playback' => '视频准备播放中，动作评分稍后开始。',
          'warming' => '正在采集连续动作，请跟随视频。',
          'unavailable' => '当前画面暂不能比较，请继续跟随视频。',
          _ => '正等待可比动作，请保持全身入镜。',
        };
      }
      observed.sort((a, b) => a.$2.compareTo(b.$2));
      return '可对照示范检查${observed.first.$1}动作。';
    }

    final aspect = s.cameraData['frameAspect'];
    final hint = preparing
        ? (previewError ?? (kIsWeb ? '固定摄像头，让全身入镜后再开始。' : '固定手机，让全身入镜。'))
        : s.hasPendingFinish
        ? '结果待保存，请重试结束。'
        : running
        ? (s.practiceCourseTitle == null ? cameraHint : courseHint())
        : '已暂停，相机已停止；准备好后可继续。';
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final overlay = Stack(
      fit: StackFit.expand,
      children: [
        if (running || (preparing && previewReady))
          CameraPreview(
            points: points,
            fullScreen: true,
            frameAspect: preparing && kIsWeb
                ? previewAspect
                : aspect is num
                ? aspect.toDouble()
                : .75,
          )
        else
          const ColoredBox(color: Color(0xFF282828)),
        SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: SizedBox(
                  height: constraints.maxHeight.clamp(
                    MediaQuery.textScalerOf(context).scale(540),
                    double.infinity,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              key: const Key('training-back'),
                              tooltip: preparing ? '返回上一页' : '结束并返回首页',
                              onPressed: () async {
                                if (preparing) {
                                  await Navigator.of(context).maybePop();
                                } else if (s.trainingBusy) {
                                  await widget.open('today');
                                } else if (await s.finishTraining() &&
                                    mounted) {
                                  await daily.stopSpeech();
                                  if (!mounted) return;
                                  await widget.open('today');
                                }
                              },
                              icon: const Icon(
                                Icons.arrow_back,
                                color: Colors.white,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                preparing
                                    ? '训练准备'
                                    : (s.practiceCourseTitle ?? '太极跟练'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            Text(
                              preparing
                                  ? '—'
                                  : durationLabel(
                                      s.hasPendingFinish
                                          ? s.pendingFinishDuration
                                          : s.activeDuration,
                                    ),
                              key: const Key('training-timer'),
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                        if (preparing && kIsWeb)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.only(top: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: .72),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  key: const Key('camera-source'),
                                  value: cameraSource,
                                  dropdownColor: const Color(0xFF282828),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                  ),
                                  iconEnabledColor: Colors.white,
                                  items: const [
                                    DropdownMenuItem(
                                      value: 'local',
                                      child: Text('本机摄像头'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'lan',
                                      child: Text('硬件摄像头'),
                                    ),
                                  ],
                                  onChanged: previewOpening || countdown > 0
                                      ? null
                                      : changeCameraSource,
                                ),
                              ),
                            ),
                          ),
                        if (s.practiceCourseId != null && !wide)
                          Align(
                            alignment: Alignment.topRight,
                            child: SizedBox(
                              key: const Key('training-course-video'),
                              width: 148,
                              height: 111,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: const CourseVideoPreview(),
                              ),
                            ),
                          ),
                        if (countdown > 0)
                          Text(
                            '$countdown',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 72,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        const Spacer(),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: .72),
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${score(s.cameraData['matchScore'])} 分',
                                  key: const Key('match-score'),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const Text(
                                  '动作匹配参考',
                                  style: TextStyle(color: Colors.white70),
                                ),
                                if (kIsWeb &&
                                    !preparing &&
                                    s.practiceCourseId != null)
                                  TrainingScoreSummary(
                                    summary: s.activeScoreSummary,
                                  ),
                                for (final item in const [
                                  ('手臂', 'arms'),
                                  ('躯干', 'torso'),
                                  ('腿部', 'legs'),
                                ])
                                  Text(
                                    '${item.$1}  ${score(scores[item.$2])}',
                                    key: ValueKey('match-${item.$2}'),
                                    style: const TextStyle(color: Colors.white),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (running && s.practiceCourseId == null)
                          Text(
                            '阶段：${points.isEmpty ? '等待识别' : const {'low': '落臂', 'raised': '抬臂', 'moving': '移动过渡'}[s.cameraData['phase']] ?? '等待识别'}',
                            style: const TextStyle(color: Colors.white),
                          ),
                        const Spacer(),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: .92),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            trainingVoiceEnabled
                                ? '语音：${serviceMessage ?? (voiceChatProcessing
                                          ? voiceChatStage
                                          : daily.recordingStatus == 'recording'
                                          ? '正在聆听，可说暂停、继续、结束保存'
                                          : '等待下一条指令')}'
                                : '提示：$hint',
                          ),
                        ),
                        if (s.hasPendingFinish)
                          Text(
                            '待保存：${durationLabel(s.pendingFinishDuration)}${s.practiceCourseId == null ? ' · ${s.pendingFinishCycles} 次' : ''}；关闭 App 会丢失尚未保存的结果。',
                            style: const TextStyle(color: Colors.white),
                          ),
                        Text(
                          preparing
                              ? '尚未开始'
                              : s.hasPendingFinish
                              ? '本次已结束 · 结果待保存'
                              : running
                              ? '本次跟练进行中'
                              : '已暂停 · 等待继续',
                          key: const Key('training-status'),
                          style: const TextStyle(color: Colors.white),
                        ),
                        Wrap(
                          alignment: WrapAlignment.center,
                          children: [
                            trainingVoiceControl(),
                            if (s.practiceCourseId != null)
                              TextButton.icon(
                                key: const Key('jev-coach-toggle'),
                                onPressed: _toggleJevCoach,
                                icon: Icon(
                                  jevCoachEnabled
                                      ? Icons.notifications_active_outlined
                                      : Icons.notifications_none,
                                  color: Colors.white,
                                ),
                                label: Text(
                                  jevCoachEnabled ? '关闭动作提醒' : '启用动作提醒',
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ),
                            TextButton.icon(
                              onPressed: daily.speechStatus != 'idle'
                                  ? () => stopReplySpeech()
                                  : () => info(
                                      '动作要点',
                                      s.practiceCourseId == null
                                          ? '手机竖放固定，保持单人全身入镜。起势时双臂自然垂下，再缓慢前抬至肩附近并落下。'
                                          : '手机竖放固定，保持单人全身入镜。跟随本课示范，留意手臂、躯干和腿部的位置；看不清的部位会显示横杠。',
                                    ),
                              icon: Icon(
                                daily.speechStatus != 'idle'
                                    ? Icons.stop_circle_outlined
                                    : Icons.info_outline,
                                color: Colors.white,
                              ),
                              label: Text(
                                daily.speechStatus != 'idle' ? '停止朗读' : '动作要点',
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            if (preparing) ...[
                              if (needsDuration)
                                TextButton(
                                  onPressed: () => s.selectPlan('qishi-1'),
                                  child: const Text(
                                    '选择 1 分钟',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                              FilledButton.icon(
                                key: const Key('start-training'),
                                style: FilledButton.styleFrom(
                                  shape: const StadiumBorder(),
                                  minimumSize: const Size(124, 56),
                                  side: const BorderSide(color: Colors.white),
                                  backgroundColor: Colors.black,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed:
                                    needsDuration ||
                                        previewOpening ||
                                        countdown > 0
                                    ? null
                                    : startCameraTraining,
                                icon: const Icon(
                                  Icons.videocam_outlined,
                                  size: 24,
                                ),
                                label: const Text('开始'),
                              ),
                              OutlinedButton.icon(
                                onPressed: null,
                                style: OutlinedButton.styleFrom(
                                  shape: const StadiumBorder(),
                                  minimumSize: const Size(124, 56),
                                  side: const BorderSide(color: Colors.white54),
                                ),
                                icon: const Icon(
                                  Icons.stop_circle_outlined,
                                  color: Colors.white54,
                                ),
                                label: const Text(
                                  '结束',
                                  style: TextStyle(color: Colors.white54),
                                ),
                              ),
                              if (needsDuration)
                                TextButton(
                                  onPressed: () => s.selectPlan('qishi-3'),
                                  child: const Text(
                                    '选择 3 分钟',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                            ] else
                              trainingControls(),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
    if (!wide || s.practiceCourseId == null) return overlay;
    return Row(
      children: [
        Expanded(flex: 6, child: overlay),
        Expanded(
          flex: 5,
          child: ColoredBox(
            key: const Key('training-wide-demonstration'),
            color: Colors.black,
            child: SafeArea(
              child: Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.all(18),
                    child: Text(
                      '课程示范',
                      style: TextStyle(color: Colors.white, fontSize: 20),
                    ),
                  ),
                  const Expanded(
                    child: Center(
                      child: SizedBox(
                        key: Key('training-course-video'),
                        child: CourseVideoPreview(),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(
                      s.practiceCourseTitle ?? '',
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> practice() => [
    imageHeading('太极跟练', kIsWeb ? '起势 · 本机动作识别' : '起势 · 手机本地识别', compact: true),
    Surface(
      landscape: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final body = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '留一点时间，缓缓起落',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const Text('先站稳，双臂缓缓前抬，再缓缓落下；按自己的节奏进行。'),
              const SizedBox(height: 8),
              caption('动作计数仍需审核，不提供专业纠错或健康评分。'),
            ],
          );
          if (MediaQuery.textScalerOf(context).scale(1) > 1.6) return body;
          return Row(
            children: [
              ExcludeSemantics(
                child: Image.asset(
                  'assets/art/practitioner.png',
                  width: 110,
                  height: 90,
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: body),
            ],
          );
        },
      ),
    ),
    LayoutBuilder(
      builder: (context, constraints) {
        Widget card(String label, IconData icon, VoidCallback action) =>
            Expanded(
              child: Surface(
                padding: EdgeInsets.zero,
                child: InkWell(
                  onTap: action,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 18,
                      horizontal: 8,
                    ),
                    child: Column(
                      children: [
                        Icon(icon, size: 30),
                        const SizedBox(height: 6),
                        Text(
                          label,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            card(
              '教学模式',
              Icons.play_circle_outline,
              () => widget.open('courses'),
            ),
          ],
        );
      },
    ),
    illustratedPrimary(
      '开始跟练',
      () => widget.open('training-courses'),
      key: const Key('practice-prepare'),
    ),
    OutlinedButton.icon(
      key: const Key('weekly-plan-open'),
      onPressed: () => widget.open('weekly-plan'),
      icon: const Icon(Icons.calendar_month_outlined),
      label: const Text('本周训练与复盘'),
    ),
    const ReferenceScene(scene: 'footer'),
  ];
  List<Widget> result() {
    final row = s.sessions
        .where((e) => e['id'] == s.resultSessionId && e['status'] == 'finished')
        .lastOrNull;
    final courseResult = row?['course_id'] != null;
    return [
      title(
        '本次结果',
        row == null
            ? '尚无本次已保存记录'
            : courseResult
            ? '${row['course_title'] ?? '课程'}记录已保存'
            : '起势记录已保存',
      ),
      Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              durationLabel(
                Duration(
                  milliseconds: row?['active_milliseconds'] as int? ?? 0,
                ),
              ),
              style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w600),
            ),
            caption('主动练习时长 · 不含暂停'),
            const Divider(height: 30),
            if (courseResult) ...[
              Text(
                '最近一次有效动作匹配度 ${row?['last_match_score'] == null ? '—' : '${(row!['last_match_score'] as num).round()} 分'}',
              ),
              caption('仅供对照视频参考，不代表专业动作评价。'),
            ] else ...[
              Text('完整起落 ${row?['valid_cycles'] ?? '—'} 次'),
              Text(
                '可用画面比例 ${row?['coverage'] == null ? '—' : '${((row!['coverage'] as num) * 100).round()}%'}',
              ),
              caption('识别模板版本：${row?['template_version'] ?? '未记录'}'),
              Text(
                '周期完成 C：${row?['completion_fraction'] == null ? '未评估（未留存目标周期）' : '${((row!['completion_fraction'] as num) * 100).round()}%'}',
              ),
              caption(
                '本次目标周期：${row?['target_cycles'] ?? '未记录'}；周期完成度不代表建议时长完成或动作质量。',
              ),
              const Text('节奏 T：未校准，暂不评价'),
              const Text('幅度 A′：未校准，暂不评价'),
              caption('动作评分 —\n缺少已校准的节奏与幅度区间，不生成综合分。计数与可用画面比例不代表标准动作质量。'),
            ],
          ],
        ),
      ),
      if (s.fitnessEnabled && row != null)
        TrainingRecordTile(store: s, row: row),
      primary('查看训练记录', () => widget.open('training-history')),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('返回跟练'),
      ),
      caption('本机训练与 Apple 活动分开记录，不叠加为全天运动量。'),
    ];
  }

  List<Widget> records() {
    final today = civilDate(s.clock());
    final DateTime start, end;
    if (period < 2) {
      final days = period == 0 ? 1 : 7;
      end = today.subtract(Duration(days: days * offset));
      start = end.subtract(Duration(days: days - 1));
    } else {
      final months = period == 2 ? 1 : 6;
      final nextMonth = DateTime.utc(
        today.year,
        today.month + 1 - months * offset,
      );
      start = DateTime.utc(nextMonth.year, nextMonth.month - months);
      end = offset == 0 ? today : nextMonth.subtract(const Duration(days: 1));
    }
    final span = end.difference(start).inDays + 1;
    bool inPeriod(DateTime date) => !date.isBefore(start) && !date.isAfter(end);
    final savedDays = s.reportDays;
    final savedSessions = s.sessions;
    final savedSnapshots = s.snapshots;
    // Check the entire store before filtering by period. A gap is not an empty account.
    final preview =
        reportPreviewEnabled &&
        !s.loadFailed &&
        !s.healthSyncing &&
        !s.healthCommitting &&
        s.pendingHealth == null &&
        !s.hasCurrentSourceReceipt &&
        s.lastRead == null &&
        s.healthReceipt.isEmpty &&
        s.restDays.isEmpty &&
        s.error == null &&
        savedDays.isEmpty &&
        savedSessions.isEmpty &&
        savedSnapshots.isEmpty &&
        s.active == null;
    final reportMode = preview ? DataMode.demo : s.mode;
    final reportDays = preview ? previewDays(today) : savedDays;
    final periodRows =
        reportDays
            .where((d) => d.mode == reportMode && inPeriod(d.date))
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    final scopes = <String, HealthDay>{};
    for (final day in periodRows) {
      scopes.putIfAbsent(jsonEncode([day.source, day.zone]), () => day);
    }
    final selectedScope = scopes.containsKey(periodScope)
        ? periodScope
        : scopes.keys.firstOrNull;
    final anchor = scopes[selectedScope];
    final source = anchor?.source ?? '', zone = anchor?.zone ?? '';
    final rows = periodRows
        .where((d) => d.source == source && d.zone == zone)
        .toList();
    final stats = PeriodStatistics.calculate(
      rows,
      start: start,
      end: end,
      source: source,
      zone: zone,
      mode: reportMode,
    );
    final byDate = <DateTime, HealthDay>{};
    final conflicts = <DateTime>{};
    for (final day in rows) {
      final previous = byDate[day.date];
      if (previous != null && !sameHealthValues(previous, day)) {
        conflicts.add(day.date);
      }
      byDate.putIfAbsent(day.date, () => day);
    }
    for (final date in conflicts) {
      byDate.remove(date);
    }
    final sessions = savedSessions.where((session) {
      final at = DateTime.tryParse(session['started_at'] as String? ?? '');
      return session['status'] == 'finished' &&
          at != null &&
          inPeriod(civilDate(at.toLocal()));
    }).toList();
    final duration = Duration(
      milliseconds: sessions.fold<int>(
        0,
        (sum, session) => sum + (session['active_milliseconds'] as int),
      ),
    );
    final todaySnapshot = reportSnapshot;
    final historyStart = period <= 1
        ? end.subtract(const Duration(days: 6))
        : start;
    final history = <DateTime, Map<String, dynamic>>{};
    Map<String, dynamic>? latestScoped;
    DateTime? latestDate;
    final ordered =
        (s.fitnessEnabled ? <Map<String, dynamic>>[] : savedSnapshots)..sort(
          (a, b) =>
              DateTime.parse(a['as_of'] as String)
                  .compareTo(DateTime.parse(b['as_of'] as String)),
        );
    for (final item in ordered) {
      final date = civilDate(DateTime.parse(item['as_of'] as String).toLocal());
      if (!date.isBefore(historyStart) &&
          !date.isAfter(end) &&
          (anchor == null ||
              item['source'] == source && item['zone'] == zone)) {
        history[date] = item;
      }
      if (!inPeriod(date)) continue;
      if (item['source'] == source && item['zone'] == zone) {
        latestScoped = item;
        latestDate = date;
      }
    }
    if (s.fitnessEnabled) {
      for (final day in savedDays) {
        if (!day.date.isBefore(historyStart) && !day.date.isAfter(end)) {
          history[day.date] = StateEngine()
              .evaluate(
                savedDays,
                asOf: day.date,
                sleepGoalMinutes: s.goal ?? 480,
              )
              .toJson();
        }
      }
    }
    final showToday =
        inPeriod(today) &&
        anchor != null &&
        todaySnapshot.source == source &&
        todaySnapshot.zone == zone;
    final regularityDate = showToday ? today : latestDate;
    final shift = showToday
        ? todaySnapshot.regularity.raw
        : (latestScoped?['regularity'] as Map?)?['raw'] as num?;
    final hasHistorical = rows.any((d) => d.revisionStatus == 'not_reconciled');
    final days = [for (var i = 0; i < span; i++) start.add(Duration(days: i))];
    final cards = [
      _reportMetric(
        '睡眠时长',
        Icons.bedtime_outlined,
        minutesLabel(stats.averageSleepMinutes),
        Text('日均主睡眠 · ${stats.sleepValidDays}/$span 天'),
        valueKey: const Key('sleep-average'),
        trend: _reportTrend([
          for (final date in days) byDate[date]?.sleepMinutes,
        ]),
      ),
      _reportMetric(
        '活动时长',
        Icons.directions_walk,
        stats.totalExerciseMinutes == null
            ? '—'
            : '${stats.totalExerciseMinutes!.round()} 分钟',
        Wrap(
          children: [
            const Text('运动'),
            Text('累计 · ${stats.exerciseValidDays}/$span 天'),
          ],
        ),
        trend: _reportTrend([
          for (final date in days) byDate[date]?.exerciseMinutes,
        ]),
      ),
      _reportMetric(
        '太极训练',
        Icons.self_improvement,
        s.loadFailed ? '—' : '${sessions.length} 次',
        Text(
          s.loadFailed
              ? '训练记录读取失败'
              : sessions.isEmpty
              ? '尚无已完成训练'
              : '共 ${durationLabel(duration)}',
        ),
      ),
      _reportMetric(
        '作息规律',
        Icons.schedule,
        shift == null ? '—' : '偏移 ${shift.round()} 分钟',
        Text(
          shift == null || regularityDate == null
              ? '缺少可比的睡眠记录'
              : '${shortDate(regularityDate)} 睡眠中点较平时',
        ),
      ),
    ];
    const labels = ['日', '周', '月', '六个月'];
    return [
      const ReferenceScene(scene: 'report'),
      const Text(
        '健康报告',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: green,
          fontFamily: kIsWeb ? 'TaijiSans' : 'Songti SC',
          fontSize: 27,
          fontWeight: FontWeight.w700,
        ),
      ),
      if (preview)
        const Text(
          '演示数据 · 仅供预览，不会保存',
          key: Key('report-preview'),
          textAlign: TextAlign.center,
          style: TextStyle(color: green, fontWeight: FontWeight.w600),
        )
      else
        const Text(
          '看见你的日常节律',
          textAlign: TextAlign.center,
          style: TextStyle(color: muted, fontSize: 13, letterSpacing: 2),
        ),
      const SizedBox(height: 7),
      LayoutBuilder(
        builder: (context, box) {
          if (MediaQuery.textScalerOf(context).scale(1) > 1.5 ||
              box.maxWidth < 285) {
            return Wrap(
              spacing: 6,
              children: [
                for (var i = 0; i < labels.length; i++)
                  ChoiceChip(
                    label: Text(labels[i]),
                    selected: period == i,
                    onSelected: (_) => setState(() {
                      period = i;
                      offset = 0;
                    }),
                  ),
              ],
            );
          }
          return SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [
              for (var i = 0; i < labels.length; i++)
                ButtonSegment(value: i, label: Text(labels[i])),
            ],
            selected: {period},
            onSelectionChanged: (v) => setState(() {
              period = v.single;
              offset = 0;
            }),
          );
        },
      ),
      const SizedBox(height: 4),
      Surface(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        landscape: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: const Key('state-detail'),
              onTap: () => widget.open('detail'),
              child: Column(
                children: [
                  Center(
                    child: Bagua(
                      state: todaySnapshot.state ?? EightState.kun,
                      size: 112,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    todaySnapshot.state?.chineseName ?? '坤',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: kIsWeb ? 'TaijiSans' : 'Songti SC',
                      fontWeight: FontWeight.w700,
                      fontSize: 25,
                      color: green,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              period == 3 ? '状态历史 · 已定态天数' : '状态历史',
              style: const TextStyle(fontSize: 13, color: muted),
            ),
            ReportHistory(
              period: period,
              start: start,
              end: end,
              today: today,
              saved: history,
              current:
                  showToday || (inPeriod(today) && (preview || anchor == null))
                  ? todaySnapshot
                  : null,
            ),
          ],
        ),
      ),
      if (scopes.length > 1)
        DropdownButtonFormField<String>(
          key: ValueKey('period-scope-$start-$end-$selectedScope'),
          initialValue: selectedScope,
          isExpanded: true,
          decoration: const InputDecoration(labelText: '本期间来源与时区（分别统计）'),
          items: [
            for (final (index, e) in scopes.entries.indexed)
              DropdownMenuItem(
                value: e.key,
                child: Text(
                  '来源组${index + 1} · ${s.describeSource(e.value.source)} / ${e.value.zone}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) => setState(() => periodScope = v),
        ),
      Row(
        children: [
          IconButton(
            tooltip: '上一期间',
            onPressed: () => setState(() => offset++),
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: Text(
              '${start.year}年${shortDate(start)} — ${start.year == end.year ? "" : "${end.year}年"}${shortDate(end)}',
              key: const Key('report-range'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          IconButton(
            tooltip: '下一期间',
            onPressed: offset == 0 ? null : () => setState(() => offset--),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
      LayoutBuilder(
        builder: (context, box) {
          if (MediaQuery.textScalerOf(context).scale(1) > 1.45 ||
              box.maxWidth < 280) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: cards,
            );
          }
          return Wrap(
            spacing: 9,
            children: [
              for (final card in cards)
                SizedBox(width: (box.maxWidth - 9) / 2, child: card),
            ],
          );
        },
      ),
      if (hasHistorical) caption('含历史快照，超出同步窗口的数据可能已有更改。'),
      if (s.fitnessEnabled && !preview) ...[
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '运动记录',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              for (final record
                  in (List<Map<String, dynamic>>.of(sessions)..sort(
                        (a, b) => (b['started_at'] as String).compareTo(
                          a['started_at'] as String,
                        ),
                      ))
                      .take(5))
                TrainingRecordTile(store: s, row: record),
              TextButton(
                onPressed: () => widget.open('training-history'),
                child: const Text('查看全部运动记录'),
              ),
            ],
          ),
        ),
        FitnessReportCard(
          store: s,
          reportKey:
              'health:${start.toIso8601String().substring(0, 10)}:${end.toIso8601String().substring(0, 10)}',
          contextValue: s.healthReportContext(start, end),
          generate: () => s.generateHealthReport(start, end),
        ),
      ],
      const ReferenceScene(scene: 'footer'),
    ];
  }

  Widget _reportMetric(
    String title,
    IconData icon,
    String value,
    Widget note, {
    Key? valueKey,
    Widget? trend,
  }) => Surface(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: green),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          value,
          key: valueKey,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: green,
          ),
        ),
        DefaultTextStyle(
          style: const TextStyle(color: muted, fontSize: 12),
          child: note,
        ),
        ?trend,
      ],
    ),
  );

  Widget? _reportTrend(List<double?> values) {
    if (values.length < 2 || !values.any((v) => v != null)) return null;
    // Wide periods are binned by mean of recorded days; empty intervals stay blank.
    final columns = values.length.clamp(1, 12);
    final means = <double?>[];
    for (var i = 0; i < columns; i++) {
      final sample = values
          .sublist(
            i * values.length ~/ columns,
            (i + 1) * values.length ~/ columns,
          )
          .whereType<double>();
      means.add(
        sample.isEmpty ? null : sample.reduce((a, b) => a + b) / sample.length,
      );
    }
    final high = means.whereType<double>().fold<double>(
      1,
      (max, value) => value > max ? value : max,
    );
    return ExcludeSemantics(
      child: SizedBox(
        height: 22,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final value in means)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: value == null
                      ? const SizedBox.shrink()
                      : Container(
                          height: 2 + value / high * 16,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(2),
                            color: const Color(0xFF929292),
                          ),
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> companion() => [
    const SizedBox(height: 12),
    Row(
      children: [
        const TaijiMark(size: 42),
        const SizedBox(width: 12),
        const Expanded(
          child: Text(
            '慢慢聊，慢慢来',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          tooltip: daily.voiceAvailable ? '更换 MiniMax 密钥' : '连接 MiniMax',
          onPressed: () async {
            await message(await widget.bridge.configureMiniMax());
            await daily.refresh();
          },
          icon: const Icon(Icons.key_outlined),
        ),
        IconButton(
          key: const Key('sound-settings'),
          tooltip: '声音设置',
          onPressed: openSoundSettings,
          icon: const Icon(Icons.volume_up_outlined),
        ),
      ],
    ),
    const SizedBox(height: 18),
    if (s.chat.isEmpty && pendingChatText == null) ...[
      const Text(
        '有什么想聊的？',
        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 6),
      const Text('可以问我关于训练和日常节律的问题。', style: TextStyle(color: muted)),
      const SizedBox(height: 14),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final suggestion in ['今天适合练什么？', '看看最近的训练', '给我一些练习建议'])
            ActionChip(
              label: Text(suggestion),
              onPressed: () {
                input.text = suggestion;
                input.selection = TextSelection.collapsed(
                  offset: input.text.length,
                );
                inputFocus.requestFocus();
              },
            ),
        ],
      ),
      const SizedBox(height: 20),
    ],
    for (final item in s.chat.where(
      (item) =>
          item['role'] != 'assistant' ||
          item['source'] == 'action' ||
          item['source'] == 'remote' ||
          item['source'] == 'failed',
    ))
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: item['role'] == 'user'
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        children: [
          if (item['role'] != 'user') ...[
            const TaijiMark(size: 32),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 310),
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: item['role'] == 'user' ? green : Colors.white,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item['role'] == 'assistant'
                        ? plainReply(item['text'] as String)
                        : item['text'] as String,
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.6,
                      color: item['role'] == 'user' ? Colors.white : green,
                    ),
                  ),
                  if (s.fitnessEnabled) ...fitnessActionWidgets(item),
                  if (item['role'] == 'assistant' && item['source'] == 'failed')
                    caption('回复未完成，请重试'),
                  if (item['role'] == 'assistant')
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        children: [
                          IconButton(
                            tooltip: '复制回复',
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(
                                  text: plainReply(item['text'] as String),
                                ),
                              );
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('已复制回复')),
                                );
                              }
                            },
                            icon: const Icon(Icons.copy_rounded, size: 18),
                          ),
                          IconButton(
                            tooltip: '朗读这段回复',
                            onPressed: () => readReply(
                              plainReply(item['text'] as String),
                              cloudAllowed:
                                  item['source'] != 'action' ||
                                  item['cloud_speech'] == true,
                            ),
                            icon: const Icon(
                              Icons.volume_up_outlined,
                              size: 18,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (item['role'] == 'user') ...[
            const SizedBox(width: 8),
            const CircleAvatar(
              radius: 16,
              backgroundColor: green,
              child: Icon(Icons.person_outline, size: 20, color: Colors.white),
            ),
          ],
        ],
      ),
    if (pendingChatText != null)
      Align(
        alignment: Alignment.centerRight,
        child: Container(
          key: const Key('pending-chat-message'),
          constraints: const BoxConstraints(maxWidth: 310),
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: green,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(
            pendingChatText!,
            style: const TextStyle(color: Colors.white, height: 1.6),
          ),
        ),
      ),
    if (pendingChatText != null)
      const Padding(
        padding: EdgeInsets.only(left: 40, bottom: 12),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text('正在思考…', style: TextStyle(color: muted)),
          ],
        ),
      ),
  ];
  Future<void> openSoundSettings() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          refreshSoundSheet = () {
            if (context.mounted) refresh(() {});
          };
          return SafeArea(
            child: FractionallySizedBox(
              heightFactor: .8,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    heading('声音与音景'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('系统朗读'),
                          selected: !cloudVoice,
                          onSelected: (_) async {
                            final stopped = await daily.stopSpeech();
                            if (!mounted) return;
                            if (!stopped.ok) {
                              await message(stopped);
                              return;
                            }
                            setState(() => cloudVoice = false);
                            refreshSoundSheet?.call();
                          },
                        ),
                        if (daily.cloudAvailable)
                          ChoiceChip(
                            key: const Key('cloud-voice-select'),
                            label: const Text('温柔声音（联网）'),
                            selected: cloudVoice,
                            onSelected: (_) async {
                              await selectCloudVoice();
                              refreshSoundSheet?.call();
                            },
                          ),
                      ],
                    ),
                    if (cloudVoice) ...[
                      caption('温暖女声 · 主动朗读才联网'),
                      TextButton.icon(
                        key: const Key('cloud-voice-preview'),
                        onPressed: () => readReply(voicePreview),
                        icon: const Icon(Icons.hearing_outlined),
                        label: const Text('试听温柔声音'),
                      ),
                      TextButton(
                        key: const Key('cloud-voice-stop'),
                        onPressed: () async => message(await stopReplySpeech()),
                        child: const Text('停止朗读'),
                      ),
                    ],
                    if (!daily.cloudAvailable) caption('云语音尚未连接，可使用系统朗读。'),
                    if (serviceMessage != null) Text(serviceMessage!),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final text in [
                          '为什么是这个状态',
                          '查看方案',
                          '播放沏茶音乐',
                          '停止播放音乐',
                        ])
                          ActionChip(
                            label: Text(text),
                            onPressed: () => sendChat(text),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    primary('查看今日方案', () => widget.open('plan')),
                    TextButton(
                      onPressed: () async => message(await stopReplySpeech()),
                      child: const Text('停止语音播报'),
                    ),
                    caption(
                      daily.statusMessage != null
                          ? '语音状态待查询'
                          : daily.speechStatus == 'generating'
                          ? '温柔声音生成中…'
                          : daily.speechStatus == 'speaking'
                          ? (cloudVoice ? '温柔声音正在朗读' : '系统正在朗读')
                          : '当前未朗读',
                    ),
                    if (daily.statusMessage != null) ...[
                      Text(
                        daily.statusMessage!,
                        key: const Key('audio-status-error'),
                      ),
                      TextButton(
                        key: const Key('audio-status-refresh'),
                        onPressed: daily.refresh,
                        child: const Text('重新查询音频状态'),
                      ),
                    ],
                    ExpansionTile(
                      key: const Key('music-panel'),
                      title: const Text('本地音景'),
                      children: musicControls(),
                    ),
                    caption('未连接云模型 · 音景为本机合成声音，不宣称治疗或助眠效果。'),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    refreshSoundSheet = null;
  }

  List<Widget> profile() => [
    Stack(
      children: [
        const Positioned(
          right: 0,
          top: 0,
          width: 210,
          child: ReferenceScene(scene: 'profile'),
        ),
        title('我的', '一人的空间，简单而安定'),
      ],
    ),
    InkWell(
      onTap: () => widget.open('companion'),
      child: Surface(
        color: sage,
        landscape: true,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        bottomMargin: 8,
        child: Row(
          children: [
            const Companion(size: 85),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [heading('太极小伙伴'), caption('你的太极健康伙伴')],
              ),
            ),
          ],
        ),
      ),
    ),
    if (s.fitnessEnabled)
      row(
        '我的AI档案',
        '记忆、偏好与持续了解',
        Icons.auto_awesome_outlined,
        () => widget.open('memory'),
        key: const Key('personal-memory'),
        compact: true,
      ),
    if (s.fitnessEnabled)
      row(
        '运动记录',
        '每次练习与评分总结',
        Icons.history,
        () => widget.open('training-history'),
        compact: true,
      ),
    row(
      '设备与数据源',
      'Apple 健康记录与来源说明',
      Icons.watch_outlined,
      () => widget.open('device'),
      key: const Key('device'),
      compact: true,
    ),
    row(
      '睡眠目标',
      s.goal == null ? '尚未确认个人目标' : '已确认 ${minutesLabel(s.goal?.toDouble())}',
      Icons.nights_stay_outlined,
      () => widget.open('goal'),
      key: const Key('goal'),
      compact: true,
    ),
    row(
      '隐私与数据',
      '导出与本机副本管理',
      Icons.storage_rounded,
      () => widget.open('privacy'),
      key: const Key('privacy'),
      compact: true,
    ),
    row(
      '系统设置',
      '语音音量、减弱动效与提醒',
      Icons.tune_rounded,
      () => widget.open('settings'),
      compact: true,
    ),
    row('关于太极', '查看实际版本与构建号', Icons.info_outline_rounded, () async {
      final version = await widget.bridge.appInfo();
      if (!mounted) return;
      await info(
        '太极 · 每日节律',
        '版本 ${version.data['version'] ?? '未知'}（${version.data['build'] ?? '未知'}）\n八态用于日常节律记录，不是医学诊断。动作素材及计数准确性仍需验收。',
      );
    }, compact: true),
  ];
  List<Widget> device() => [
    title('设备与数据源', '读取历史记录，不代表设备在线'),
    Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading('Apple 健康'),
          caption(
            '最近成功同步尝试：${s.lastRead ?? '尚未同步'}\n当前模式：本机真实记录\n选定来源：${sourceLabel(s.snapshot.source)}\n时区：${s.snapshot.zone ?? '尚无可用记录'}\n\nApple Watch → 配套 iPhone 的 Apple 健康 → 本 App。没有手表在线状态或实时连接。',
          ),
        ],
      ),
    ),
    primary('阅读用途与同步', () => widget.open('health')),
  ];
  List<Widget> health() => [
    title('只读健康记录', '在你选择之后，才请求权限'),
    Surface(
      child: caption(
        '将读取 Apple 健康中的睡眠、Apple 运动分钟、步数及运动记录，用于本地节律分类和回顾。不会写入 Apple 健康。\n\n无数据、读取失败和拒绝读取不能混为一谈。系统不向 App 明示所有读取授权状态。\n\n只读取最近 45 天并在本机保存。每次打开 App 后，先完成下方用途同意与系统权限流程，再主动同步。没有健康记录也能阅读文字步骤与使用文字陪伴。',
      ),
    ),
    primary('同意用途并请求健康读取', () async {
      message(await widget.bridge.requestHealth());
    }, key: const Key('request-health')),
    if (s.healthReceipt.isNotEmpty)
      Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            heading('最近成功查询回执'),
            Text(
              '本次返回 ${s.healthReceipt['returned_samples'] ?? '未知'} 条样本、更改删除 ${s.healthReceipt['returned_deletions'] ?? '未知'} 条',
            ),
            caption(
              '本机窗口内的原始记录（可能沿用缓存）：睡眠 ${(s.healthReceipt['types'] as Map?)?['sleep'] ?? 0} 条，运动分钟 ${(s.healthReceipt['types'] as Map?)?['exercise'] ?? 0} 条，步数 ${(s.healthReceipt['types'] as Map?)?['steps'] ?? 0} 条，锻炼 ${(s.healthReceipt['types'] as Map?)?['workout'] ?? 0} 条。\n本次有 ${s.healthReceipt['summary_days']} 天含至少一类日摘要；步数和锻炼不叠加进八态。没有新更改不能证明权限仍开放。',
            ),
          ],
        ),
      ),
    ...sourceChoices(),
    if (s.healthSyncing)
      OutlinedButton(
        onPressed: s.healthCommitting ? null : s.stopHealthSync,
        child: Text(s.healthCommitting ? '正在保存，请等待完成' : '停止同步并撤回本 App 同步同意'),
      )
    else
      OutlinedButton(
        onPressed: s.busy
            ? null
            : () async {
                final ok = await s.syncHealth(
                  widget.bridge,
                  sleepSource: chosenSources['sleep'],
                  exerciseSource: chosenSources['exercise'],
                  stepsSource: chosenSources['steps'],
                  workoutSource: chosenSources['workout'],
                );
                if (mounted) {
                  message(
                    BridgeReply(
                      ok ? 'ok' : 'error',
                      s.error ?? '健康记录已保存；读取记录不代表手表在线。',
                    ),
                  );
                }
              },
        child: const Text('主动同步健康记录'),
      ),
    if (!s.healthSyncing)
      TextButton(
        onPressed: () async {
          await widget.bridge.cancelHealthSync();
          if (mounted) {
            message(const BridgeReply('ok', '已撤回本 App 同步同意；再次同步前需重新请求。'));
          }
        },
        child: const Text('撤回本 App 同步同意'),
      ),
    caption('原始时区缺失或与当前时区不可比时，保留睡眠时长，作息规律保持未知。没有样本不会填 0。'),
    TextButton(
      onPressed: () => widget.open('device'),
      child: const Text('查看来源说明'),
    ),
  ];
  List<Widget> sourceChoices() => [
    for (final type in ['sleep', 'exercise', 'steps', 'workout'])
      if (s.currentHealthSources(type).isNotEmpty ||
          s.sourceForType(type) != null)
        DropdownButtonFormField<String>(
          key: ValueKey('health-source-$type-${s.lastRead}'),
          isExpanded: true,
          initialValue: chosenSources[type] ?? s.sourceForType(type),
          decoration: InputDecoration(
            labelText:
                '${const {'sleep': '睡眠', 'exercise': '运动分钟', 'steps': '步数', 'workout': '锻炼'}[type]}来源（下次同步采用）',
          ),
          items: [
            if (s.sourceForType(type) != null &&
                !s
                    .currentHealthSources(type)
                    .any((r) => r['id'] == s.sourceForType(type)))
              DropdownMenuItem(
                value: s.sourceForType(type),
                child: Text(
                  s.hasCurrentSourceReceipt
                      ? '已选来源本次无记录，保留原选择'
                      : '来源清单待重新同步，保留原选择',
                ),
              ),
            ...s
                .currentHealthSources(type)
                .map(
                  (source) => DropdownMenuItem(
                    value: source['id'] as String,
                    child: Text(
                      '${s.sourceOptionLabel(type, source['id'] as String)}${source['watch'] == true ? ' · 可核验 Watch 来源' : ''}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
          ],
          onChanged: s.busy
              ? null
              : (v) {
                  if (v != null) setState(() => chosenSources[type] = v);
                },
        ),
  ];
  List<Widget> goal() => [
    title('睡眠目标', '由你确认，而不是系统替你设定'),
    Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading(
            s.goal == null
                ? '真实模式尚未设定'
                : '当前 ${minutesLabel(s.goal?.toDouble())}',
          ),
          caption('个人目标用于睡眠完成比例计算，不是医疗建议。变更保留生效版本，已保存历史判定不覆盖。'),
          const SizedBox(height: 18),
          DropdownButtonFormField<int>(
            initialValue: goalChoice,
            decoration: const InputDecoration(
              labelText: '个人睡眠目标',
              border: OutlineInputBorder(),
            ),
            items: [
              for (var m = 180; m <= 720; m += 30)
                DropdownMenuItem(
                  value: m,
                  child: Text(minutesLabel(m.toDouble())),
                ),
            ],
            onChanged: (v) {
              if (v != null) goalChoice = v;
            },
          ),
          const SizedBox(height: 18),
          primary('确认并保存目标', () async {
            if (await s.setGoal(goalChoice) && mounted) Navigator.pop(context);
          }, key: const Key('save-goal')),
          caption('已保存 ${s.goalVersions.length} 个生效版本。'),
        ],
      ),
    ),
  ];
  List<Widget> privacy() => [
    title('隐私与数据', '这台 iPhone，保存你的副本'),
    row(
      '隐私政策',
      '查看本机与联网语音的数据用途',
      Icons.privacy_tip_outlined,
      () => widget.open('policy'),
    ),
    row(
      '帮助与支持',
      'support@example.invalid',
      Icons.help_outline,
      () => widget.open('support'),
    ),
    caption('完整JSON/结构CSV包含本机聊天、目标、日摘要、判定和训练。逐日CSV只含日摘要；导出不是可恢复备份。'),
    OutlinedButton(
      key: const Key('export-daily-csv'),
      onPressed: daily.exportBusy || s.loadFailed
          ? null
          : () async =>
                message(await daily.export('daily_csv', s.exportPayload())),
      child: const Text('导出逐日 CSV'),
    ),
    TextButton(
      onPressed: () async => message(await widget.bridge.disconnectVoice()),
      child: const Text('移除本机 MiniMax 密钥'),
    ),
    Surface(
      child: caption(
        '健康记录、本地会话、目标版本和文字对话保存在本机 SQLite。数据库目录不参与备份，并启用 iOS 文件保护。无账号、无云同步。\n\n仅使用本机真实记录；没有记录时不自动生成样本。',
      ),
    ),
    heading('导出本机记录'),
    caption('包含来源、时区、模式、规则版本与本地历史。文件可能包含敏感信息，请在系统分享页自行选择去向。取消不会显示导出成功。'),
    if (s.loadFailed) caption('本地记录尚未成功读取，请先重试读取再导出。'),
    if (daily.exportBusy)
      const Padding(padding: EdgeInsets.all(8), child: Text('等待系统分享结果…')),
    const SizedBox(height: 10),
    Row(
      children: [
        Expanded(
          child: OutlinedButton(
            key: const Key('export-json'),
            onPressed: s.loadFailed || daily.exportBusy
                ? null
                : () => exportCurrent('json'),
            child: const Text('导出 JSON'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton(
            key: const Key('export-csv'),
            onPressed: s.loadFailed || daily.exportBusy
                ? null
                : () => exportCurrent('csv'),
            child: const Text('导出 CSV'),
          ),
        ),
      ],
    ),
    TextButton(
      onPressed: s.loadFailed
          ? null
          : () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('当前本地副本预览'),
                content: SizedBox(
                  width: 400,
                  child: SingleChildScrollView(
                    child: SelectableText(
                      const JsonEncoder.withIndent('  ')
                          .convert(s.exportPayload()),
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('关闭'),
                  ),
                ],
              ),
            ),
      child: const Text('查看待导出内容'),
    ),
    const SizedBox(height: 18),
    Surface(
      color: const Color(0xFFEEEEEE),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading('清除本地数据'),
          caption(
            '删除本 App 保存的本机副本、训练、目标与对话，同时停止音频、关闭本 App 提醒并清理导出缓存。不会删除 Apple 健康原始记录或你已另存的文件。',
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            key: const Key('delete-local'),
            onPressed: s.healthCommitting ? null : confirmDelete,
            child: const Text('删除本地数据'),
          ),
        ],
      ),
    ),
  ];
  Future<void> confirmDelete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('仅删除本 App 副本'),
        content: const Text(
          '本机保存的健康副本、目标、训练和对话将被清除，同时删除本机语音配对和录音、停止音频、关闭本 App 提醒并清理临时导出。Apple 健康原始记录与你已另存的文件不受影响。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const Key('confirm-delete'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (yes == true) {
      await widget.bridge.stopCamera();
      await widget.bridge.stopSpeech();
      if (await s.clearLocal() && mounted) {
        Navigator.popUntil(context, (r) => r.isFirst);
      }
    }
  }

  List<Widget> settings() => [
    title('系统设置', '简单设置，自在使用'),
    Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading('语音音量'),
          Slider(
            value: pendingVolume ?? s.volume,
            label: '${(s.volume * 100).round()}%',
            onChanged: (v) => setState(() => pendingVolume = v),
            onChangeEnd: (v) async {
              await s.updateSettings(speechVolume: v);
              if (mounted) setState(() => pendingVolume = null);
            },
          ),
          caption('使用 iPhone 系统中文语音；朗读开始后显示实际状态。'),
        ],
      ),
    ),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('减弱动效'),
      subtitle: const Text('当前界面使用静态插画，无持续动画'),
      value: s.reducedMotion,
      onChanged: (v) => s.updateSettings(motion: v),
    ),
    row(
      '提醒与勿扰',
      '由你主动选择，启动不请求通知',
      Icons.notifications_none_rounded,
      () => widget.open('reminders'),
    ),
    row(
      '权限说明',
      '健康与相机均按需请求',
      Icons.shield_outlined,
      () => widget.open('health'),
    ),
  ];
  Future<void> exportCurrent(String format) async {
    if (s.loadFailed) {
      await message(const BridgeReply('error', '请先重试读取本地记录再导出'));
      return;
    }
    await message(await daily.export(format, s.exportPayload()));
  }

  List<Widget> musicControls() => [
    heading('选择音景'),
    caption('随包合成 · 仅在前台播放 · 后台或音频中断会暂停，回到前台需主动播放'),
    DropdownButton<String>(
      key: const Key('music-track'),
      value: musicTrack,
      isExpanded: true,
      items: const [
        DropdownMenuItem(value: 'tea', child: Text('沏茶')),
        DropdownMenuItem(value: 'rest', child: Text('小憩')),
        DropdownMenuItem(value: 'sleep', child: Text('夜间')),
      ],
      onChanged: (value) {
        if (value != null) {
          setState(() => musicTrack = value);
          refreshSoundSheet?.call();
        }
      },
    ),
    Text(
      '音景状态：${daily.statusMessage != null ? '待查询' : const {'playing': '播放中', 'paused': '已暂停', 'stopped': '已停止'}[daily.musicStatus] ?? '待查询'}',
    ),
    Slider(
      key: const Key('music-volume'),
      value: musicVolume,
      label: '${(musicVolume * 100).round()}%',
      onChanged: (v) {
        setState(() => musicVolume = v);
        refreshSoundSheet?.call();
      },
      onChangeEnd: (v) async {
        if (daily.musicStatus == 'playing') {
          await message(
            await daily.music('play', daily.trackId ?? musicTrack, v),
          );
        }
      },
    ),
    Wrap(
      spacing: 8,
      children: [
        FilledButton(
          key: const Key('music-play'),
          onPressed: () async =>
              message(await daily.music('play', musicTrack, musicVolume)),
          child: const Text('播放音景'),
        ),
        OutlinedButton(
          key: const Key('music-pause'),
          onPressed: () async =>
              message(await daily.music('pause', musicTrack, musicVolume)),
          child: const Text('暂停'),
        ),
        TextButton(
          key: const Key('music-stop'),
          onPressed: () async =>
              message(await daily.music('stop', musicTrack, musicVolume)),
          child: const Text('停止音景'),
        ),
      ],
    ),
  ];
  String dailyClockLabel(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
  Future<void> chooseReminderTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: reminderHour, minute: reminderMinute),
    );
    if (picked == null || !mounted) return;
    setState(() {
      reminderHour = picked.hour;
      reminderMinute = picked.minute;
    });
  }

  Future<void> saveReminder(bool enabled) async {
    setState(() => reminderBusy = true);
    try {
      await message(
        await daily.setReminder(
          enabled: enabled,
          hour: reminderHour,
          minute: reminderMinute,
          quietEnabled: false,
          quietStart: quietStart,
          quietEnd: quietEnd,
        ),
      );
    } finally {
      if (mounted) setState(() => reminderBusy = false);
    }
  }

  List<Widget> reminders() => [
    title('提醒设置', '把安排留给自己决定'),
    Text(
      daily.reminder['query_error'] != null
          ? '提醒状态查询失败，请重新查询；旧状态不代表当前系统安排。'
          : daily.reminder.isEmpty
          ? '正在查询系统状态…'
          : daily.reminder['enabled'] == true
          ? '系统已安排每日提醒'
          : '当前没有有效每日提醒',
    ),
    if (daily.reminder['authorization'] == 'denied')
      caption('请在 iPhone 设置中允许通知。'),
    if (daily.reminder['query_error'] != null)
      caption(daily.reminder['query_error'] as String),
    if (daily.reminder['next_fire'] != null)
      caption(
        '下次提醒：${DateTime.tryParse(daily.reminder['next_fire'] as String)?.toLocal() ?? daily.reminder['next_fire']}',
      ),
    OutlinedButton(
      key: const Key('reminder-time'),
      onPressed: reminderBusy ? null : () => chooseReminderTime(),
      child: Text('每日 ${dailyClockLabel(reminderHour * 60 + reminderMinute)}'),
    ),
    FilledButton(
      key: const Key('reminder-enable'),
      onPressed: reminderBusy ? null : () => saveReminder(true),
      child: Text(reminderBusy ? '正在等待系统结果…' : '保存并开启每日提醒'),
    ),
    OutlinedButton(
      key: const Key('reminder-disable'),
      onPressed: reminderBusy ? null : () => saveReminder(false),
      child: const Text('关闭每日提醒'),
    ),
    TextButton(
      onPressed: reminderBusy ? null : refreshDaily,
      child: const Text('重新查询系统状态'),
    ),
  ];
}

String minutesLabel(double? minutes) {
  if (minutes == null) return '—';
  final total = minutes.round();
  return '${total ~/ 60}小时${total % 60}分';
}

String durationLabel(Duration value) =>
    '${(value.inSeconds ~/ 60).toString().padLeft(2, '0')}:${(value.inSeconds % 60).toString().padLeft(2, '0')}';
String dateLabel(DateTime d) => '${d.year}年${d.month}月${d.day}日';
String shortDate(DateTime d) => '${d.month}月${d.day}日';
String reason(String r) =>
    const {
      'goal_not_set': '个人睡眠目标尚未确认',
      'sleep_missing': '当日主睡眠记录不足',
      'recent_activity_missing': '近 3 个完整日运动记录不足',
      'activity_history_insufficient': '运动历史基线不足 14 日',
      'activity_baseline_nonpositive': '运动参考中位数无法比较',
      'midpoint_missing': '当日睡眠中点缺失',
      'regularity_history_insufficient': '可比睡眠中点不足 7 晚',
      'incomparable_source_or_zone': '来源或时区变化，暂不比较',
      'conflicting_samples': '样本存在冲突，暂不比较',
      'conflicting_stages': '睡眠与清醒时段重叠，主睡眠暂不计算',
      'ambiguous_main_sleep': '存在同长主睡眠候选，暂不选择',
      'sleep_not_finished': '主睡眠尚未结束',
    }[r] ??
    '记录不足或不可比（$r）';
String stateDescription(EightState state) => switch (state) {
  EightState.qian => '维持已选安排，不追加训练。',
  EightState.dui => '降低主动训练提示，可选安静陪伴。',
  EightState.li => '可选基础短练，不自动提高强度。',
  EightState.zhen => '提供短模板与规律作息提醒。',
  EightState.xun => '可选减量或休息，不继续加练。',
  EightState.kan => '休息陪伴优先，不鼓励加量。',
  EightState.gen => '可选轻量内容，留意睡眠目标与作息。',
  EightState.kun => '安静陪伴与休息安排，没有必须完成的任务。',
};

String sourceLabel(String? source) => source == null || source.isEmpty
    ? '尚无可用记录'
    : source.startsWith('demo.')
    ? '统一演示样本（非真实记录）'
    : source.startsWith('healthkit:')
    ? 'Apple 健康（睡眠与运动来源分别保留）'
    : source;
String clockLabel(double? minutes) {
  if (minutes == null) return '暂无';
  final total = minutes.round() % 1440;
  return '${(total ~/ 60).toString().padLeft(2, '0')}:${(total % 60).toString().padLeft(2, '0')}';
}
