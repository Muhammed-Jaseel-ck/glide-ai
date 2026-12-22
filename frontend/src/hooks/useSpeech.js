import { useCallback, useEffect, useRef, useState } from 'react';

function clampRate(multiplier) {
  return Math.min(1.8, Math.max(0.25, multiplier));
}

function getSpeechRecognitionCtor() {
  if (typeof window === 'undefined') return null;
  return window.SpeechRecognition || window.webkitSpeechRecognition || null;
}

export function useSpeech(voiceSettings) {
  const [isSpeaking, setIsSpeaking] = useState(false);
  const [isListening, setIsListening] = useState(false);
  const [recognizedWords, setRecognizedWords] = useState('');

  const voiceSettingsRef = useRef(voiceSettings);
  voiceSettingsRef.current = voiceSettings;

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

  const clearSpeakFallback = useCallback(() => {
    if (speakFallbackTimerRef.current !== null) {
      clearTimeout(speakFallbackTimerRef.current);
      speakFallbackTimerRef.current = null;
    }
  }, []);

  const resolvePendingSpeak = useCallback((completed) => {
    clearSpeakFallback();
    if (speakResolveRef.current) {
      const done = speakResolveRef.current;
      speakResolveRef.current = null;
      done(completed);
    }
  }, [clearSpeakFallback]);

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
   * Speaks text via Web Speech Synthesis.
   * Resolves to `true` when playback finishes normally, or `false` if skipped/cancelled/unavailable.
   */
  const speak = useCallback(
    async (text, { force = false, rateOverride = null } = {}) => {
      if (!force && !voiceSettingsRef.current.autoSpeak) return false;
      const trimmed = String(text ?? '').trim();
      if (!trimmed) return false;
      if (typeof window === 'undefined' || !('speechSynthesis' in window)) return false;

      stopSpeaking();
      const generation = speakGenRef.current;

      // Short delay after cancel() prevents Web Speech API interruption errors.
      await new Promise((resolve) => setTimeout(resolve, 120));
      if (generation !== speakGenRef.current) return false;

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
          const utterance = new SpeechSynthesisUtterance(trimmed);
          utterance.lang = 'en-US';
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
          const wordCount = trimmed.split(/\s+/).length;
          const maxDurationMs = Math.max(4500, Math.round((wordCount * 480) / Math.max(0.6, rate)) + 3500);
          speakFallbackTimerRef.current = setTimeout(() => {
            finish(true);
          }, maxDurationMs);

          setIsSpeaking(true);
          window.speechSynthesis.speak(utterance);
        } catch {
          finish(false);
        }
      });
    },
    [resolvePendingSpeak, stopSpeaking]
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
    ({ onResult, onFinal, onEnd, onError, pauseMs = 3000, maxListenMs = 30000 } = {}) => {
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
        let fullTranscript = '';
        let hasFinal = false;
        for (let i = 0; i < event.results.length; i += 1) {
          const result = event.results[i];
          if (result && result[0]) {
            fullTranscript += result[0].transcript;
            if (result.isFinal) hasFinal = true;
          }
        }
        const cleaned = fullTranscript.trim();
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
    speechSupported: Boolean(getSpeechRecognitionCtor()),
    speak,
    stopSpeaking,
    startListening,
    stopListening,
    cancelListening,
  };
}
