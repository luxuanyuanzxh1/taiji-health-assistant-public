let microphoneActive=false;

export function microphoneAudioSession(active) {
  microphoneActive=active;
  applyAudioSession(active?'play-and-record':'playback');
}

export function playbackAudioSession() {
  if(!microphoneActive)applyAudioSession('playback');
}

function applyAudioSession(type) {
  try {
    const session=globalThis.navigator?.audioSession;
    if(session)session.type=type;
  } catch {}
}
