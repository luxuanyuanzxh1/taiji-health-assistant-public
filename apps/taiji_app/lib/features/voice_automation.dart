part of 'pages.dart';

extension _VoiceAutomation on _FeaturePageState {
  Future<BridgeReply> stopReplySpeech() async {
    final intent = s.voiceIntent;
    final resume = (voiceScreen || trainingVoiceEnabled) && !voiceMuted;
    resumeAfterSpeechStop = resume;
    voiceReplySpeech?.cancel();
    actions.interruptReply();
    final stopped = await daily.stopSpeech();
    if (!mounted || !voiceCurrent(intent)) return stopped;
    if (!stopped.ok) {
      automationChanged(() {
        voiceMuted = true;
        serviceMessage = stopped.message;
        resumeAfterSpeechStop = false;
      });
    } else if (resume && !voiceChatProcessing) {
      resumeAfterSpeechStop = false;
      await resumeVoiceConversation(playCue: false);
    }
    return stopped;
  }

  VoiceActionController makeActions() => VoiceActionController(
    store: s,
    daily: daily,
    bridge: widget.bridge,
    currentCourse: () => s.practiceCourseId,
    start: () async {
      if (widget.route != 'prepare' ||
          countdown > 0 ||
          s.hasPendingFinish ||
          (s.practiceCourseId == null && s.selectedPlan == 'rest')) {
        return false;
      }
      await startCameraTraining();
      return s.active?.status == TrainingStatus.running;
    },
  );

  Future<void> followActionRoute() async {
    final route = lastActionResult?.route;
    lastActionResult = null;
    if (route == null ||
        !mounted ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return;
    }
    if (trainingVoiceEnabled) await stopTrainingVoice(restore: false);
    if (voiceScreen) await endVoiceConversation();
    if (mounted) unawaited(widget.open(route));
  }

  Future<void> toggleTrainingVoice() async {
    if (trainingVoiceEnabled) {
      await stopTrainingVoice(restore: true);
      return;
    }
    if (!daily.voiceAvailable) {
      await info('语音控制', '请先连接MiniMax，原训练按钮仍可使用。');
      return;
    }
    musicWasPlaying = daily.musicStatus == 'playing';
    final paused = await daily.music('pause', musicTrack, musicVolume);
    if (!mounted) return;
    if (!paused.ok) {
      await message(paused);
      return;
    }
    final mode = await widget.bridge.trainingVoiceMode(true);
    if (!mounted) return;
    if (!mode.ok) {
      await message(mode);
      return;
    }
    automationChanged(() {
      trainingVoiceEnabled = true;
      voiceMuted = false;
      voiceDictation = false;
      serviceMessage = null;
    });
    await resumeVoiceConversation(playCue: false);
    if (!voiceChatActive && mounted) await stopTrainingVoice(restore: true);
  }

  Future<void> stopTrainingVoice({required bool restore}) async {
    final wasPlaying = musicWasPlaying;
    automationChanged(() {
      trainingVoiceEnabled = false;
      voiceChatActive = false;
      voiceMuted = true;
      voiceSawRecording = false;
    });
    actions.cancel();
    s.cancelVoiceIntent();
    voiceReplySpeech?.cancel();
    await widget.bridge.cancelVoice();
    await daily.stopSpeech();
    await widget.bridge.trainingVoiceMode(false);
    s.setVoiceConversationActive(false);
    if (restore &&
        mounted &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        wasPlaying) {
      await daily.music('play', musicTrack, musicVolume);
    }
  }

  Widget trainingVoiceControl() => TextButton.icon(
    key: const Key('training-voice-control'),
    onPressed: toggleTrainingVoice,
    icon: Icon(
      trainingVoiceEnabled ? Icons.mic : Icons.mic_none,
      color: Colors.white,
    ),
    label: Text(
      trainingVoiceEnabled ? '关闭语音' : '开启语音',
      style: const TextStyle(color: Colors.white),
    ),
  );
}
