import { useCallback, useEffect, useRef, useState } from 'react';
import { cleanTextForSpeech } from '../utils/glideModels.js';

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

function scoreVoice(voice) {
  if (!voice) return -1000;
  const lang = String(voice.lang || '').toLowerCase();
  const name = String(voice.name || '').toLowerCase();
  let score = 0;

  if (lang === 'en-us') score += 50;
  else if (lang === 'en-gb') score += 45;
  else if (lang === 'en-in') score += 44;
  else if (lang.startsWith('en')) score += 35;
  else score -= 40;

  if (name.includes('natural')) score += 120;
  if (name.includes('neural')) score += 110;
  if (name.includes('online')) score += 90;
  if (name.includes('google')) score += 85;
  if (name.includes('premium') || name.includes('enhanced')) score += 70;
  if (PREMIUM_VOICE_HINTS.some((hint) => name.includes(hint))) score += 45;

  if (name.includes('espeak') || name.includes('compact') || name.includes('eloquence')) {
    score -= 80;
  }
  if (voice.default) score += 5;

  return score;
}

function getSortedEnglishVoices() {
  if (typeof window === 'undefined' || !('speechSynthesis' in window)) return [];
  try {
    const all = window.speechSynthesis.getVoices() || [];
    const english = all.filter((v) => String(v.lang || '').toLowerCase().startsWith('en'));
    const list = english.length > 0 ? english : all;
    return [...list].sort((a, b) => scoreVoice(b) - scoreVoice(a));
  } catch {
    return [];
  }
}

export function useSpeech(voiceSettings) {
  const [isSpeaking, setIsSpeaking] = useState(false);
  const [isListening, setIsListening] = useState(false);
  const [recognizedWords, setRecognizedWords] = useState('');
  const [availableVoices, setAvailableVoices] = useState(() => getSortedEnglishVoices());

  const voiceSettingsRef = useRef(voiceSettings);
  voiceSettingsRef.current = voiceSettings;

  const voicesRef = useRef(availableVoices);
  voicesRef.current = availableVoices;

  const speakGenRef = useRef(0);
  const speakResolveRef = useRef(null);
  const speakFallbackTimerRef = useRef(null);

  const recognitionRef = useRef(null);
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
      const sorted = getSortedEnglishVoices();
      setAvailableVoices(sorted);
      voicesRef.current = sorted;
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

  const pickBestVoice = useCallback(() => {
    const list = voicesRef.current.length > 0 ? voicesRef.current : getSortedEnglishVoices();
    if (!list.length) return null;
    const preferredName = String(voiceSettingsRef.current.voiceName || '').trim();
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
    async (text, { force = false, rateOverride = null, voiceNameOverride = null } = {}) => {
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
          const synth = window.speechSynthesis;
          // Chrome/Android can leave speechSynthesis paused across tab switches.
          if (synth.paused) synth.resume();

          const utterance = new SpeechSynthesisUtterance(cleaned);
          const list = voicesRef.current.length > 0 ? voicesRef.current : getSortedEnglishVoices();
          const chosenVoice = voiceNameOverride
            ? list.find((v) => v.name === voiceNameOverride) || pickBestVoice()
            : pickBestVoice();

          if (chosenVoice) {
            utterance.voice = chosenVoice;
            utterance.lang = chosenVoice.lang || 'en-US';
          } else {
            utterance.lang = 'en-US';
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
          const maxDurationMs = Math.max(
            4500,
            Math.round((wordCount * 480) / Math.max(0.6, rate)) + 3500
          );
          speakFallbackTimerRef.current = setTimeout(() => {
            finish(true);
          }, maxDurationMs);

          setIsSpeaking(true);
          synth.speak(utterance);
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

  const startListening = useCallback(
    ({ onResult, onFinal, onEnd, onError, pauseMs = 1050, maxListenMs = 30000 } = {}) => {
      const SpeechRecognition = getSpeechRecognitionCtor();
      if (!SpeechRecognition) {
        return false;
      }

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
      recognition.lang = 'en-US';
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
    [finalizeSession, stopSpeaking]
  );

  useEffect(() => {
    return () => {
      stopSpeaking();
      submittedRef.current = true;
      finalizeSession({ submitPending: false, notifyEnd: false });
    };
  }, [finalizeSession, stopSpeaking]);

  return {
    isSpeaking,
    isListening,
    recognizedWords,
    availableVoices,
    speechSupported: Boolean(getSpeechRecognitionCtor()),
    speak,
    stopSpeaking,
    startListening,
    stopListening,
    cancelListening,
  };
}
