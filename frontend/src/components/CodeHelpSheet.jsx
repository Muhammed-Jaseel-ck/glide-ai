import {
  Check,
  ClipboardPaste,
  Copy,
  Eraser,
  FileText,
  FolderOpen,
  Mic,
  MicOff,
  Volume2,
  Wand2,
  X,
} from 'lucide-react';
import { useEffect, useRef, useState } from 'react';
import {
  countLines,
  friendlyProvider,
  parseStructuredCodeSummary,
} from '../utils/glideModels.js';

export function CodeHelpSheet({
  open,
  apiClient,
  aiProvider = 'gemini',
  voiceLanguage = 'en-US',
  activeDocName,
  onSpeak,
  onStopSpeaking,
  startListening,
  stopListening,
  cancelListening,
  isSpeaking,
  onResultRecorded,
  onClose,
}) {
  const [code, setCode] = useState('');
  const [question, setQuestion] = useState('');
  const [loadedFileName, setLoadedFileName] = useState(null);
  const [isAnalyzing, setIsAnalyzing] = useState(false);
  const [isDictating, setIsDictating] = useState(false);
  const [spokenSummary, setSpokenSummary] = useState('');
  const [codeFix, setCodeFix] = useState('');
  const [lastProvider, setLastProvider] = useState(null);
  const [copied, setCopied] = useState(false);

  const fileInputRef = useRef(null);
  const copiedTimerRef = useRef(null);
  const analyzeRef = useRef(null);

  const stopModalAudioAndMic = () => {
    onStopSpeaking();
    if (isDictating) {
      cancelListening();
      setIsDictating(false);
    }
  };

  useEffect(() => {
    return () => {
      if (copiedTimerRef.current) clearTimeout(copiedTimerRef.current);
    };
  }, []);

  useEffect(() => {
    if (!open) return undefined;
    const handleKey = (e) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        if (isSpeaking || isDictating) stopModalAudioAndMic();
        else onClose();
      } else if ((e.ctrlKey || e.metaKey) && e.key === 'Enter') {
        e.preventDefault();
        if (!isAnalyzing) analyzeRef.current?.();
      }
    };
    window.addEventListener('keydown', handleKey, true);
    return () => window.removeEventListener('keydown', handleKey, true);
  });

  if (!open) return null;

  async function handlePaste() {
    try {
      const text = await navigator.clipboard.readText();
      if (!text || !text.trim()) {
        await onSpeak('Clipboard is empty.');
        return;
      }
      setCode(text);
      setLoadedFileName(null);
    } catch {
      await onSpeak('Clipboard access was denied. Paste directly into the code box.');
    }
  }

  async function handleFileChange(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    try {
      const text = await file.text();
      if (!text) return;
      setCode(text);
      setLoadedFileName(file.name);
    } catch {
      await onSpeak('Could not load that code file.');
    }
  }

  function handleClear() {
    setCode('');
    setQuestion('');
    setLoadedFileName(null);
    setSpokenSummary('');
    setCodeFix('');
    setLastProvider(null);
    setCopied(false);
  }

  async function handleToggleDictation() {
    onStopSpeaking();
    if (isDictating) {
      stopListening();
      setIsDictating(false);
      return;
    }

    const started = startListening({
      onResult: (transcript) => setQuestion(transcript),
      onFinal: (transcript) => {
        setQuestion(transcript);
        setIsDictating(false);
      },
      onEnd: () => setIsDictating(false),
      onError: () => {
        setIsDictating(false);
        setSpokenSummary(
          'Unable to start microphone dictation. Please type your debugging question.'
        );
      },
    });

    if (!started) {
      const msg =
        'Microphone speech recognition is unavailable. Please type your debugging question.';
      setSpokenSummary(msg);
      await onSpeak(msg);
      return;
    }

    setIsDictating(true);
  }

  async function handleAnalyze() {
    stopModalAudioAndMic();
    const trimmedQuestion = question.trim();
    if (!trimmedQuestion) {
      const msg = 'Please enter or dictate a debugging question first.';
      setSpokenSummary(msg);
      await onSpeak(msg);
      return;
    }

    setIsAnalyzing(true);
    setCopied(false);

    try {
      const result = await apiClient.analyzeCode({
        question: trimmedQuestion,
        code,
        provider: aiProvider,
        language: voiceLanguage,
      });
      setSpokenSummary(result.spokenSummary);
      setCodeFix(result.codeFix);
      setLastProvider(result.provider);
      setIsAnalyzing(false);
      onResultRecorded(trimmedQuestion, result.spokenSummary);
      await onSpeak(result.spokenSummary);
    } catch (err) {
      const msg =
        err?.message ||
        'Could not reach Coding Copilot. Make sure the Glide backend is running.';
      setSpokenSummary(msg);
      setCodeFix('');
      setIsAnalyzing(false);
      await onSpeak(msg);
    }
  }

  analyzeRef.current = handleAnalyze;

  async function handleCopyFix() {
    if (!codeFix.trim()) return;
    try {
      await navigator.clipboard.writeText(codeFix);
      if (copiedTimerRef.current) clearTimeout(copiedTimerRef.current);
      setCopied(true);
      copiedTimerRef.current = setTimeout(() => setCopied(false), 2000);
      await onSpeak('Code fix copied.');
    } catch {
      await onSpeak('Could not copy code fix.');
    }
  }

  const codeLines = countLines(code);
  const fixLines = countLines(codeFix);
  const structured = parseStructuredCodeSummary(spokenSummary);
  const providerName = friendlyProvider(lastProvider);

  return (
    <div
      className="modal-backdrop"
      role="dialog"
      aria-modal="true"
      aria-labelledby="code-help-title"
      onClick={(e) => {
        if (e.target === e.currentTarget) {
          stopModalAudioAndMic();
          onClose();
        }
      }}
    >
      <div className="modal-sheet">
        <div className="sheet-handle" aria-hidden="true" />
        <div className="modal-header">
          <div>
            <h2 id="code-help-title" className="modal-title">
              Code Help
            </h2>
            <p className="modal-subtitle">Screen-reader-friendly debugging</p>
          </div>
          <button
            type="button"
            className="icon-btn compact"
            title="Close"
            aria-label="Close Code Help"
            onClick={() => {
              stopModalAudioAndMic();
              onClose();
            }}
          >
            <X size={20} />
          </button>
        </div>

        {activeDocName && (
          <div className="active-file-note">
            <FileText size={15} aria-hidden="true" />
            <span>Active file: {activeDocName}</span>
          </div>
        )}

        <div className="code-toolbar">
          <span className="code-label">
            {loadedFileName
              ? `${loadedFileName} · ${codeLines} lines`
              : codeLines > 0
                ? `${codeLines} lines`
                : 'Code snippet'}
          </span>
          <div className="code-btns">
            <button type="button" className="mini-btn" onClick={handlePaste}>
              <ClipboardPaste size={13} aria-hidden="true" />
              Paste
            </button>
            <button
              type="button"
              className="mini-btn"
              onClick={() => fileInputRef.current?.click()}
            >
              <FolderOpen size={13} aria-hidden="true" />
              File
            </button>
            <input
              ref={fileInputRef}
              type="file"
              hidden
              onChange={handleFileChange}
            />
            {(code || question) && (
              <button type="button" className="mini-btn" onClick={handleClear}>
                <Eraser size={13} aria-hidden="true" />
                Clear
              </button>
            )}
          </div>
        </div>

        <textarea
          id="code-snippet-input"
          name="codeSnippet"
          className="code-textarea"
          value={code}
          onChange={(e) => setCode(e.target.value)}
          placeholder="Paste code, load a file, or leave empty to use the active document…"
          aria-label="Code snippet input"
          spellCheck="false"
        />

        <div className="code-question-row">
          <input
            id="code-question-input"
            name="codeQuestion"
            type="text"
            className="field-input"
            value={question}
            onChange={(e) => setQuestion(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && !e.ctrlKey && !e.metaKey) {
                e.preventDefault();
                handleAnalyze();
              }
            }}
            placeholder="Ask what is wrong or how to fix it…"
            aria-label="Debugging question"
          />
          <button
            type="button"
            className={`mic-sq-btn${isDictating ? ' active' : ''}`}
            disabled={isAnalyzing}
            onClick={handleToggleDictation}
            aria-label={
              isDictating
                ? 'Stop dictating question'
                : 'Dictate debugging question'
            }
          >
            {isDictating ? <MicOff size={19} /> : <Mic size={19} />}
          </button>
        </div>

        <button
          type="button"
          className="btn btn-primary"
          style={{ marginTop: 14, width: '100%', minHeight: 48 }}
          disabled={isAnalyzing}
          onClick={handleAnalyze}
        >
          {isAnalyzing ? (
            <>
              <span className="spinner" aria-hidden="true" />
              Analyzing…
            </>
          ) : (
            <>
              <Wand2 size={17} aria-hidden="true" />
              Analyze Code
            </>
          )}
        </button>

        {spokenSummary && (
          <div style={{ marginTop: 18 }}>
            <div className="modal-header" style={{ marginBottom: 8 }}>
              <span className="code-label">
                Diagnosis{providerName ? ` · ${providerName}` : ''}
              </span>
              <button
                type="button"
                className="btn-ghost"
                onClick={() => onSpeak(spokenSummary)}
              >
                <Volume2
                  size={14}
                  style={{ verticalAlign: 'middle', marginRight: 5 }}
                  aria-hidden="true"
                />
                Replay
              </button>
            </div>

            <div className="diagnosis-box" aria-live="polite">
              {structured ? (
                <>
                  {structured.scope && (
                    <div className="diagnosis-row">
                      <div className="diagnosis-key">Scope</div>
                      <div className="diagnosis-val">{structured.scope}</div>
                    </div>
                  )}
                  {structured.functionName && (
                    <div className="diagnosis-row">
                      <div className="diagnosis-key">Function</div>
                      <div className="diagnosis-val">
                        {structured.functionName}
                      </div>
                    </div>
                  )}
                  {structured.issue && (
                    <div className="diagnosis-row">
                      <div className="diagnosis-key">Issue</div>
                      <div className="diagnosis-val">{structured.issue}</div>
                    </div>
                  )}
                  {structured.fix && (
                    <div className="diagnosis-row">
                      <div className="diagnosis-key">Fix</div>
                      <div className="diagnosis-val">{structured.fix}</div>
                    </div>
                  )}
                </>
              ) : (
                <div className="diagnosis-val">{spokenSummary}</div>
              )}
            </div>
          </div>
        )}

        {codeFix && (
          <div style={{ marginTop: 18 }}>
            <div className="code-toolbar" style={{ marginTop: 0 }}>
              <span className="code-label">
                Suggested Fix ({fixLines} {fixLines === 1 ? 'line' : 'lines'})
              </span>
              <div className="code-btns">
                <button
                  type="button"
                  className="btn-ghost"
                  onClick={() => {
                    setCode(codeFix);
                    setLoadedFileName('applied fix');
                  }}
                >
                  Use as input
                </button>
                <button
                  type="button"
                  className="btn btn-success"
                  style={{ minHeight: 34, padding: '0 12px', fontSize: 13 }}
                  onClick={handleCopyFix}
                >
                  {copied ? <Check size={14} /> : <Copy size={14} />}
                  {copied ? 'Copied' : 'Copy Fix'}
                </button>
              </div>
            </div>
            <pre className="code-fix-pre">
              <code>{codeFix}</code>
            </pre>
          </div>
        )}
      </div>
    </div>
  );
}
