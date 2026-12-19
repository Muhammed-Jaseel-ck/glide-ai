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
    if (typeof window !== 'undefined' && 'speechSynthesis' in window) {
      try {
        window.speechSynthesis.cancel();
      } catch {
        // Ignore synthesis cancel errors.
      }
    }
  }, []);

  const speak = useCallback(
    async (text, { force = false, rateOverride = null } = {}) => {
      if (!force && !voiceSettingsRef.current.autoSpeak) return;
      const trimmed = String(text ?? '').trim();
      if (!trimmed) return;
      if (typeof window === 'undefined' || !('speechSynthesis' in window)) return;

      stopSpeaking();
      const generation = speakGenRef.current;

      // Short delay after cancel() prevents Web Speech API interruption errors.
      await new Promise((resolve) => setTimeout(resolve, 120));
      if (generation !== speakGenRef.current) return;

      try {
        const utterance = new SpeechSynthesisUtterance(trimmed);
        utterance.lang = 'en-US';
        utterance.rate = clampRate(
          rateOverride ?? voiceSettingsRef.current.speechRateMultiplier
        );
        utterance.volume = 1.0;
        utterance.pitch = 1.0;

        utterance.onstart = () => {
          if (generation === speakGenRef.current) setIsSpeaking(true);
        };
        utterance.onend = () => {
          if (generation === speakGenRef.current) setIsSpeaking(false);
        };
        utterance.onerror = () => {
          if (generation === speakGenRef.current) setIsSpeaking(false);
        };

        setIsSpeaking(true);
        window.speechSynthesis.speak(utterance);
      } catch {
        if (generation === speakGenRef.current) setIsSpeaking(false);
      }
    },
    [stopSpeaking]
  );

  const finalizeSession = useCallback(
    ({ submitPending = false, notifyEnd = true } = {}) => {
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
        onEnd?.();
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
    sessionCallbacksRef.current.onEnd?.();
    if (pending && !submittedRef.current) {
      submittedRef.current = true;
      sessionCallbacksRef.current.onFinal?.(pending);
    }
    return pending;
  }, [clearTimers]);

  const cancelListening = useCallback(() => {
    submittedRef.current = true;
    finalizeSession({ submitPending: false, notifyEnd: true });
  }, [finalizeSession]);

  const startListening = useCallback(
    ({ onResult, onFinal, onEnd, onError } = {}) => {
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
          }, 3000);
        }

        if (hasFinal && cleaned && !submittedRef.current) {
          finalizeSession({ submitPending: true, notifyEnd: true });
        }
      };

      recognition.onerror = (event) => {
        const errCode = event?.error;
        sessionCallbacksRef.current.onError?.(errCode);
        finalizeSession({ submitPending: false, notifyEnd: true });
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
        }, 30000);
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
