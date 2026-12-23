import { useCallback, useEffect, useRef, useState } from 'react';
import {
  cleanTextForSpeech,
  normalizeVoiceLanguage,
} from '../utils/glideModels.js';
import { parseWakeWord } from '../utils/wakeWord.js';

function playWakeChime() {
  if (typeof window === 'undefined') return;
  try {
    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    if (!AudioCtx) return;
    const ctx = new AudioCtx();
    const now = ctx.currentTime;
    const playTone = (freq, start, dur) => {
      const osc = ctx.createOscillator();
      const gain = ctx.createGain();
      osc.type = 'sine';
      osc.frequency.setValueAtTime(freq, start);
      gain.gain.setValueAtTime(0.0001, start);
      gain.gain.exponentialRampToValueAtTime(0.09, start + 0.015);
      gain.gain.exponentialRampToValueAtTime(0.0001, start + dur);
      osc.connect(gain);
      gain.connect(ctx.destination);
      osc.start(start);
      osc.stop(start + dur + 0.02);
    };
    playTone(660, now, 0.09);
    playTone(880, now + 0.08, 0.12);
    setTimeout(() => {
      ctx.close?.().catch?.(() => {});
    }, 350);
  } catch {
    // Ignore Web Audio restrictions.
  }
}

function clampRate(multiplier) {
  return Math.min(1.8, Math.max(0.25, multiplier));
}

function getSpeechRecognitionCtor() {
  if (typeof window === 'undefined') return null;
  return window.SpeechRecognition || window.webkitSpeechRecognition || null;
}

const PREMIUM_VOICE_HINTS = [
  'aria',
  'jenny',
  'guy',
  'ava',
  'allison',
  'samantha',
  'daniel',
  'karen',
  'moira',
  'serena',
  'rishi',
  'google us english',
  'google uk english',
  'libby',
  'sonia',
  'ryan',
  'neerja',
  'prabhat',
];

const MALAYALAM_VOICE_HINTS = [
  'midhun',
  'sobhana',
  'google',
  'malayalam',
  'മലയാളം',
];

function scoreVoice(voice, targetLanguage = 'en-US') {
  if (!voice) return -1000;
  const lang = String(voice.lang || '').toLowerCase();
  const name = String(voice.name || '').toLowerCase();
  const target = normalizeVoiceLanguage(targetLanguage);
  let score = 0;

  if (target === 'ml-IN') {
    if (lang === 'ml-in') score += 80;
    else if (lang.startsWith('ml')) score += 65;
    else score -= 120;
    if (MALAYALAM_VOICE_HINTS.some((hint) => name.includes(hint))) score += 55;
  } else {
    if (lang === 'en-us') score += 50;
    else if (lang === 'en-gb') score += 45;
    else if (lang === 'en-in') score += 44;
    else if (lang.startsWith('en')) score += 35;
    else score -= 40;
    if (PREMIUM_VOICE_HINTS.some((hint) => name.includes(hint))) score += 45;
  }

  if (name.includes('natural')) score += 120;
  if (name.includes('neural')) score += 110;
  if (name.includes('online')) score += 90;
  if (name.includes('google')) score += 85;
  if (name.includes('premium') || name.includes('enhanced')) score += 70;

  if (name.includes('espeak') || name.includes('compact') || name.includes('eloquence')) {
    score -= 80;
  }
  if (voice.default) score += 5;

  return score;
}

function getRecognitionLang(language) {
  const norm = normalizeVoiceLanguage(language);
  // Chrome STT has no true "auto" tag; ml-IN hears both Malayalam and English input.
  return norm === 'en-US' ? 'en-US' : 'ml-IN';
}
function getAllBrowserVoices() {
  if (typeof window === 'undefined' || !('speechSynthesis' in window)) return [];
  try {
    return window.speechSynthesis.getVoices() || [];
  } catch {
    return [];
  }
}

function getSortedVoicesForLanguage(language = 'en-US', allVoices = null) {
  const target = normalizeVoiceLanguage(language);
  const all = allVoices ?? getAllBrowserVoices();
  if (!all.length) return [];
  const prefix = target === 'ml-IN' ? 'ml' : 'en';
  const matched = all.filter((v) => String(v.lang || '').toLowerCase().startsWith(prefix));
  if (target === 'ml-IN') {
    return [...matched].sort((a, b) => scoreVoice(b, target) - scoreVoice(a, target));
  }
  const list = matched.length > 0 ? matched : all;
  return [...list].sort((a, b) => scoreVoice(b, target) - scoreVoice(a, target));
}

export function useSpeech(voiceSettings) {
  const activeLanguage = normalizeVoiceLanguage(voiceSettings?.language);
  const [isSpeaking, setIsSpeaking] = useState(false);
  const [isListening, setIsListening] = useState(false);
  const [isWakeListening, setIsWakeListening] = useState(false);
  const [recognizedWords, setRecognizedWords] = useState('');
  const [allVoices, setAllVoices] = useState(() => getAllBrowserVoices());
  const [availableVoices, setAvailableVoices] = useState(() =>
    getSortedVoicesForLanguage(activeLanguage)
  );
  const [malayalamVoices, setMalayalamVoices] = useState(() =>
    getSortedVoicesForLanguage('ml-IN')
  );

  const voiceSettingsRef = useRef(voiceSettings);
  voiceSettingsRef.current = voiceSettings;

  const allVoicesRef = useRef(allVoices);
  allVoicesRef.current = allVoices;

  const voicesRef = useRef(availableVoices);
  voicesRef.current = availableVoices;

  const speakGenRef = useRef(0);
  const speakResolveRef = useRef(null);
  const speakFallbackTimerRef = useRef(null);

  const recognitionRef = useRef(null);
  const wakeRecognitionRef = useRef(null);
  const wakeActiveRef = useRef(false);
  const wakeRestartTimerRef = useRef(null);
  const wakeErrorCountRef = useRef(0);
  const wakeCallbacksRef = useRef({ onWake: null, onError: null });
  const maxListenTimerRef = useRef(null);
  const pauseTimerRef = useRef(null);
  const latestTranscriptRef = useRef('');
  const submittedRef = useRef(false);
  const sessionCallbacksRef = useRef({
    onResult: null,
    onFinal: null,
    onEnd: null,
    onError: null,
  });

  useEffect(() => {
    if (typeof window === 'undefined' || !('speechSynthesis' in window)) return undefined;
    const refreshVoices = () => {
      const browserVoices = getAllBrowserVoices();
      setAllVoices(browserVoices);
      allVoicesRef.current = browserVoices;
      const lang = normalizeVoiceLanguage(voiceSettingsRef.current?.language);
      const sorted = getSortedVoicesForLanguage(lang, browserVoices);
      setAvailableVoices(sorted);
      voicesRef.current = sorted;
      setMalayalamVoices(getSortedVoicesForLanguage('ml-IN', browserVoices));
    };
    refreshVoices();
    const synth = window.speechSynthesis;
    if (typeof synth.addEventListener === 'function') {
      synth.addEventListener('voiceschanged', refreshVoices);
      return () => synth.removeEventListener('voiceschanged', refreshVoices);
    }
    synth.onvoiceschanged = refreshVoices;
    return () => {
      if (synth.onvoiceschanged === refreshVoices) synth.onvoiceschanged = null;
    };
  }, []);

  useEffect(() => {
    const sorted = getSortedVoicesForLanguage(activeLanguage, allVoicesRef.current);
    setAvailableVoices(sorted);
    voicesRef.current = sorted;
  }, [activeLanguage, allVoices]);

  const pickBestVoice = useCallback((language = null, preferredOverride = null) => {
    const targetLang = normalizeVoiceLanguage(
      language ?? voiceSettingsRef.current?.language
    );
    const list = getSortedVoicesForLanguage(targetLang, allVoicesRef.current);
    if (!list.length) return null;
    const preferredName = String(
      preferredOverride ?? voiceSettingsRef.current?.voiceName ?? ''
    ).trim();
    if (preferredName) {
      const match = list.find((v) => v.name === preferredName);
      if (match) return match;
    }
    return list[0];
  }, []);

  const clearSpeakFallback = useCallback(() => {
    if (speakFallbackTimerRef.current !== null) {
      clearTimeout(speakFallbackTimerRef.current);
      speakFallbackTimerRef.current = null;
    }
  }, []);

  const resolvePendingSpeak = useCallback(
    (completed) => {
      clearSpeakFallback();
      if (speakResolveRef.current) {
        const done = speakResolveRef.current;
        speakResolveRef.current = null;
        done(completed);
      }
    },
    [clearSpeakFallback]
  );

  const clearTimers = useCallback(() => {
    if (maxListenTimerRef.current !== null) {
      clearTimeout(maxListenTimerRef.current);
      maxListenTimerRef.current = null;
    }
    if (pauseTimerRef.current !== null) {
      clearTimeout(pauseTimerRef.current);
      pauseTimerRef.current = null;
    }
  }, []);

  const stopSpeaking = useCallback(() => {
    speakGenRef.current += 1;
    setIsSpeaking(false);
    resolvePendingSpeak(false);
    if (typeof window !== 'undefined' && 'speechSynthesis' in window) {
      try {
        window.speechSynthesis.cancel();
      } catch {
        // Ignore synthesis cancel errors.
      }
    }
  }, [resolvePendingSpeak]);

  /**
   * Speaks text clearly via the highest-quality available browser voice.
   * Resolves to `true` when playback finishes normally, or `false` if skipped/cancelled/unavailable.
   */
  const speak = useCallback(
    async (
      text,
      {
        force = false,
        rateOverride = null,
        voiceNameOverride = null,
        languageOverride = null,
      } = {}
    ) => {
      if (!force && !voiceSettingsRef.current.autoSpeak) return false;
      const cleaned = cleanTextForSpeech(text);
      if (!cleaned) return false;
      if (typeof window === 'undefined' || !('speechSynthesis' in window)) return false;

      const synth = window.speechSynthesis;
      const hadActiveSpeech = synth.speaking || synth.pending;
      stopSpeaking();
      const generation = speakGenRef.current;

      // Only delay after cancel() when actively interrupting speech to prevent Web Speech errors.
      if (hadActiveSpeech) {
        await new Promise((resolve) => setTimeout(resolve, 120));
        if (generation !== speakGenRef.current) return false;
      }

      return new Promise((resolve) => {
        speakResolveRef.current = resolve;

        const finish = (completed) => {
          if (generation !== speakGenRef.current) {
            resolvePendingSpeak(false);
            return;
          }
          setIsSpeaking(false);
          resolvePendingSpeak(completed);
        };

        try {
          const hasMalayalamScript = /[\u0D00-\u0D7F]/.test(cleaned);
          const targetLang = hasMalayalamScript
            ? 'ml-IN'
            : normalizeVoiceLanguage(
                languageOverride ?? voiceSettingsRef.current?.language
              );

          const activeSynth = window.speechSynthesis;
          // Chrome/Android can leave speechSynthesis paused across tab switches.
          if (activeSynth.paused) activeSynth.resume();

          const utterance = new SpeechSynthesisUtterance(cleaned);
          const chosenVoice = pickBestVoice(targetLang, voiceNameOverride);

          if (chosenVoice) {
            utterance.voice = chosenVoice;
            utterance.lang = chosenVoice.lang || targetLang;
          } else {
            utterance.lang = targetLang;
          }

          const rate = clampRate(
            rateOverride ?? voiceSettingsRef.current.speechRateMultiplier
          );
          utterance.rate = rate;
          utterance.volume = 1.0;
          utterance.pitch = 1.0;

          utterance.onstart = () => {
            if (generation === speakGenRef.current) setIsSpeaking(true);
          };
          utterance.onend = () => finish(true);
          utterance.onerror = () => finish(false);

          // Safety timer in case mobile/desktop browsers drop utterance.onend.
          const wordCount = cleaned.split(/\s+/).length;
          const msPerWord = targetLang === 'ml-IN' ? 760 : 480;
          const maxDurationMs = Math.max(
            4500,
            Math.round((wordCount * msPerWord) / Math.max(0.6, rate)) + 3500
          );
          speakFallbackTimerRef.current = setTimeout(() => {
            finish(true);
          }, maxDurationMs);

          setIsSpeaking(true);
          activeSynth.speak(utterance);
        } catch {
          finish(false);
        }
      });
    },
    [pickBestVoice, resolvePendingSpeak, stopSpeaking]
  );

  const finalizeSession = useCallback(
    ({ submitPending = false, notifyEnd = true, errorCode = null } = {}) => {
      clearTimers();
      const active = recognitionRef.current;
      recognitionRef.current = null;
      if (active) {
        try {
          active.onresult = null;
          active.onend = null;
          active.onerror = null;
          active.abort();
        } catch {
          // Ignore abort errors.
        }
      }
      setIsListening(false);
      const pending = latestTranscriptRef.current.trim();
      const { onFinal, onEnd } = sessionCallbacksRef.current;
      if (submitPending && pending && !submittedRef.current) {
        submittedRef.current = true;
        onFinal?.(pending);
      }
      if (notifyEnd) {
        onEnd?.({ hadSpeech: Boolean(pending), submitted: submittedRef.current, errorCode });
      }
    },
    [clearTimers]
  );

  const stopListening = useCallback(() => {
    const active = recognitionRef.current;
    if (!active) {
      setIsListening(false);
      return '';
    }
    const pending = latestTranscriptRef.current.trim();
    clearTimers();
    recognitionRef.current = null;
    try {
      active.onresult = null;
      active.onend = null;
      active.onerror = null;
      active.stop();
    } catch {
      // Ignore stop errors.
    }
    setIsListening(false);
    if (pending && !submittedRef.current) {
      submittedRef.current = true;
      sessionCallbacksRef.current.onFinal?.(pending);
    }
    sessionCallbacksRef.current.onEnd?.({
      hadSpeech: Boolean(pending),
      submitted: submittedRef.current,
      errorCode: null,
    });
    return pending;
  }, [clearTimers]);

  const cancelListening = useCallback(() => {
    submittedRef.current = true;
    finalizeSession({ submitPending: false, notifyEnd: true });
  }, [finalizeSession]);

  const stopWakeWordListening = useCallback(() => {
    wakeActiveRef.current = false;
    wakeErrorCountRef.current = 0;
    if (wakeRestartTimerRef.current !== null) {
      clearTimeout(wakeRestartTimerRef.current);
      wakeRestartTimerRef.current = null;
    }
    const active = wakeRecognitionRef.current;
    wakeRecognitionRef.current = null;
    if (active) {
      try {
        active.onresult = null;
        active.onend = null;
        active.onerror = null;
        active.abort();
      } catch {
        // Ignore abort errors.
      }
    }
    setIsWakeListening(false);
  }, []);

  const startWakeWordListening = useCallback(
    ({ onWake, onError } = {}) => {
      const SpeechRecognition = getSpeechRecognitionCtor();
      if (!SpeechRecognition) return false;

      if (wakeRestartTimerRef.current !== null) {
        clearTimeout(wakeRestartTimerRef.current);
        wakeRestartTimerRef.current = null;
      }
      const prev = wakeRecognitionRef.current;
      wakeRecognitionRef.current = null;
      if (prev) {
        try {
          prev.onresult = null;
          prev.onend = null;
          prev.onerror = null;
          prev.abort();
        } catch {
          // Ignore abort errors.
        }
      }

      wakeCallbacksRef.current = { onWake, onError };
      wakeActiveRef.current = true;
      wakeErrorCountRef.current = 0;

      const launchRecognizer = () => {
        if (!wakeActiveRef.current || recognitionRef.current) return;
        const recognition = new SpeechRecognition();
        recognition.lang = getRecognitionLang(
          voiceSettingsRef.current?.language
        );
        recognition.interimResults = true;
        recognition.continuous = true;
        recognition.maxAlternatives = 1;

        let triggered = false;

        recognition.onresult = (event) => {
          if (!wakeActiveRef.current || triggered) return;
          const startIdx = Math.max(0, event.resultIndex ?? 0);
          let combined = '';
          for (let i = startIdx; i < event.results.length; i += 1) {
            const res = event.results[i];
            if (res && res[0]) {
              combined += ` ${String(res[0].transcript || '')}`;
            }
          }
          const { matched, command } = parseWakeWord(combined);
          if (matched) {
            triggered = true;
            wakeErrorCountRef.current = 0;
            playWakeChime();
            // Pause wake listener cleanly before handing off to command listening.
            wakeActiveRef.current = false;
            wakeRecognitionRef.current = null;
            setIsWakeListening(false);
            try {
              recognition.onresult = null;
              recognition.onend = null;
              recognition.onerror = null;
              recognition.abort();
            } catch {
              // Ignore abort errors.
            }
            wakeCallbacksRef.current.onWake?.(command);
          }
        };

        recognition.onerror = (event) => {
          const errCode = event?.error || 'unknown';
          if (
            errCode === 'not-allowed' ||
            errCode === 'service-not-allowed' ||
            errCode === 'audio-capture'
          ) {
            stopWakeWordListening();
            wakeCallbacksRef.current.onError?.(errCode);
            return;
          }
          if (errCode !== 'no-speech' && errCode !== 'aborted') {
            wakeErrorCountRef.current += 1;
          }
        };

        recognition.onend = () => {
          if (wakeRecognitionRef.current === recognition) {
            wakeRecognitionRef.current = null;
          }
          if (!wakeActiveRef.current || triggered) {
            if (!wakeActiveRef.current) setIsWakeListening(false);
            return;
          }
          if (wakeErrorCountRef.current >= 5) {
            stopWakeWordListening();
            wakeCallbacksRef.current.onError?.('too-many-errors');
            return;
          }
          const delay = wakeErrorCountRef.current > 0 ? 1200 : 250;
          wakeRestartTimerRef.current = setTimeout(() => {
            wakeRestartTimerRef.current = null;
            launchRecognizer();
          }, delay);
        };

        try {
          wakeRecognitionRef.current = recognition;
          setIsWakeListening(true);
          recognition.start();
        } catch {
          wakeRecognitionRef.current = null;
          setIsWakeListening(false);
          wakeErrorCountRef.current += 1;
          if (wakeErrorCountRef.current >= 3) {
            stopWakeWordListening();
            wakeCallbacksRef.current.onError?.('start-failed');
          }
        }
      };

      launchRecognizer();
      return true;
    },
    [stopWakeWordListening]
  );

  const startListening = useCallback(
    ({
      onResult,
      onFinal,
      onEnd,
      onError,
      pauseMs = 1050,
      maxListenMs = 30000,
      languageOverride = null,
    } = {}) => {
      const SpeechRecognition = getSpeechRecognitionCtor();
      if (!SpeechRecognition) {
        return false;
      }

      stopWakeWordListening();
      stopSpeaking();
      if (recognitionRef.current) {
        submittedRef.current = true;
        finalizeSession({ submitPending: false, notifyEnd: false });
      }

      sessionCallbacksRef.current = { onResult, onFinal, onEnd, onError };
      latestTranscriptRef.current = '';
      submittedRef.current = false;
      setRecognizedWords('');

      const recognition = new SpeechRecognition();
      recognition.lang = getRecognitionLang(
        languageOverride ?? voiceSettingsRef.current?.language
      );
      recognition.interimResults = true;
      recognition.continuous = true;
      recognition.maxAlternatives = 1;

      recognition.onresult = (event) => {
        const parts = [];
        let hasFinal = false;
        for (let i = 0; i < event.results.length; i += 1) {
          const result = event.results[i];
          if (result && result[0]) {
            const piece = String(result[0].transcript || '').trim();
            if (piece) parts.push(piece);
            if (result.isFinal) hasFinal = true;
          }
        }
        const cleaned = parts.join(' ').trim();
        latestTranscriptRef.current = cleaned;
        setRecognizedWords(cleaned);
        sessionCallbacksRef.current.onResult?.(cleaned, hasFinal);

        if (pauseTimerRef.current !== null) clearTimeout(pauseTimerRef.current);
        if (cleaned) {
          pauseTimerRef.current = setTimeout(() => {
            finalizeSession({ submitPending: true, notifyEnd: true });
          }, pauseMs);
        }

        if (hasFinal && cleaned && !submittedRef.current) {
          finalizeSession({ submitPending: true, notifyEnd: true });
        }
      };

      recognition.onerror = (event) => {
        const errCode = event?.error || 'unknown';
        sessionCallbacksRef.current.onError?.(errCode);
        finalizeSession({ submitPending: false, notifyEnd: true, errorCode: errCode });
      };

      recognition.onend = () => {
        if (recognitionRef.current === recognition) {
          finalizeSession({ submitPending: true, notifyEnd: true });
        }
      };

      try {
        recognitionRef.current = recognition;
        setIsListening(true);
        recognition.start();
        maxListenTimerRef.current = setTimeout(() => {
          finalizeSession({ submitPending: true, notifyEnd: true });
        }, maxListenMs);
        return true;
      } catch {
        recognitionRef.current = null;
        setIsListening(false);
        return false;
      }
    },
    [finalizeSession, stopSpeaking, stopWakeWordListening]
  );

  useEffect(() => {
    return () => {
      stopWakeWordListening();
      stopSpeaking();
      submittedRef.current = true;
      finalizeSession({ submitPending: false, notifyEnd: false });
    };
  }, [finalizeSession, stopSpeaking, stopWakeWordListening]);

  const getVoicesForLanguage = useCallback(
    (language) => getSortedVoicesForLanguage(language, allVoicesRef.current),
    []
  );

  return {
    isSpeaking,
    isListening,
    isWakeListening,
    recognizedWords,
    availableVoices,
    hasMalayalamVoice: malayalamVoices.length > 0,
    getVoicesForLanguage,
    speechSupported: Boolean(getSpeechRecognitionCtor()),
    speak,
    stopSpeaking,
    startListening,
    stopListening,
    cancelListening,
    startWakeWordListening,
    stopWakeWordListening,
    playWakeChime,
  };
}
