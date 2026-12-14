import { audio } from '@kit.AudioKit';
import { deviceInfo } from '@kit.BasicServicesKit';

let activeVoiceSession = false;
let activeNarrationSession = false;

function isApi2601AudioSceneAvailable(): boolean {
  try {
    return typeof deviceInfo.apiAvailable === 'function' && deviceInfo.apiAvailable('26.0.1');
  } catch (_) {
    return false;
  }
}

export async function activateVoiceMessageAudioSession(): Promise<void> {
  try {
    const mgr = audio.getAudioManager().getSessionManager();
    if (isApi2601AudioSceneAvailable()) {
      try {
        mgr.setAudioSessionScene(audio.AudioSessionScene.AUDIO_SESSION_SCENE_VOICE_MESSAGE);
      } catch (_) {
      }
    }
    await mgr.activateAudioSession({
      concurrencyMode: audio.AudioConcurrencyMode.CONCURRENCY_PAUSE_OTHERS
    });
    activeVoiceSession = true;
    activeNarrationSession = false;
  } catch (_) {
  }
}

export async function activateMediaNarrationAudioSession(): Promise<void> {
  try {
    const mgr = audio.getAudioManager().getSessionManager();
    try {
      mgr.setAudioSessionScene(audio.AudioSessionScene.AUDIO_SESSION_SCENE_MEDIA);
    } catch (_) {
    }
    await mgr.activateAudioSession({
      concurrencyMode: audio.AudioConcurrencyMode.CONCURRENCY_DUCK_OTHERS
    });
    activeNarrationSession = true;
  } catch (_) {
  }
}

export async function deactivateManagedAudioSession(kind: 'voice' | 'narration' | 'any' = 'any'): Promise<void> {
  if (kind === 'voice' && !activeVoiceSession) {
    return;
  }
  if (kind === 'narration' && !activeNarrationSession) {
    return;
  }
  if (kind === 'voice') {
    activeVoiceSession = false;
  } else if (kind === 'narration') {
    activeNarrationSession = false;
  } else {
    activeVoiceSession = false;
    activeNarrationSession = false;
  }
  if (activeVoiceSession || activeNarrationSession) {
    return;
  }
  try {
    const mgr = audio.getAudioManager().getSessionManager();
    if (mgr.isAudioSessionActivated()) {
      await mgr.deactivateAudioSession();
    }
  } catch (_) {
  }
}
