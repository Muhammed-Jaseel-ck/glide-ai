import {
  AlertCircle,
  AudioLines,
  Camera,
  CheckCircle2,
  Code2,
  Copy,
  FileText,
  History,
  MessageSquare,
  Mic,
  ScanText,
  Volume2,
  X,
} from 'lucide-react';
import { useEffect } from 'react';
import {
  describeConversationKind,
  formatEntryTime,
} from '../utils/glideModels.js';

function KindIcon({ kind, color }) {
  const props = { size: 14, style: { color, flexShrink: 0 }, 'aria-hidden': true };
  switch (kind) {
    case 'voice':
      return <Mic {...props} />;
    case 'text':
      return <MessageSquare {...props} />;
    case 'document':
      return <FileText {...props} />;
    case 'scene':
      return <Camera {...props} />;
    case 'ocr':
      return <ScanText {...props} />;
    case 'code':
      return <Code2 {...props} />;
    case 'task':
      return <CheckCircle2 {...props} />;
    case 'error':
      return <AlertCircle {...props} />;
    default:
      return <AudioLines {...props} />;
  }
}

function HistoryEntryTile({ entry, onSpeak, onCopy }) {
  const badge = describeConversationKind(entry.kind);

  return (
    <article className="history-entry">
      <div className="history-entry-header">
        <KindIcon kind={entry.kind} color={badge.color} />
        <span className="history-kind-label" style={{ color: badge.color }}>
          {badge.label}
        </span>
        <span className="history-time">{formatEntryTime(entry.timestamp)}</span>
        <span className="panel-header-spacer" />
        <button
          type="button"
          className="icon-btn compact"
          title="Replay aloud"
          aria-label="Replay entry aloud"
          onClick={() => onSpeak(entry.reply)}
        >
          <Volume2 size={15} />
        </button>
        <button
          type="button"
          className="icon-btn compact"
          title="Copy reply"
          aria-label="Copy entry reply"
          onClick={() => onCopy(entry.reply)}
        >
          <Copy size={14} />
        </button>
      </div>

      {entry.prompt && entry.prompt.trim() && (
        <div className="history-entry-prompt">{entry.prompt}</div>
      )}

      <div className="history-entry-reply">{entry.reply}</div>
    </article>
  );
}

export function RecentActivityCard({ entries, onSpeak, onCopy, onOpenAll }) {
  const preview = entries.slice(0, 3);

  return (
    <section className="panel-card" aria-label="Recent Activity">
      <div className="panel-header">
        <h2 className="panel-title sm">Recent Activity</h2>
        <span className="panel-header-spacer" />
        <button type="button" className="btn-ghost" onClick={onOpenAll}>
          {entries.length === 0 ? 'Open' : `View all (${entries.length})`}
        </button>
      </div>

      {preview.length === 0 ? (
        <p
          style={{
            margin: '12px 0 6px',
            fontSize: 13.5,
            color: 'var(--text-secondary)',
          }}
        >
          Ask Glide a question, scan text, or upload a file to build your session
          history.
        </p>
      ) : (
        <div className="history-list">
          {preview.map((entry) => (
            <HistoryEntryTile
              key={entry.id}
              entry={entry}
              onSpeak={onSpeak}
              onCopy={onCopy}
            />
          ))}
        </div>
      )}
    </section>
  );
}

export function HistorySheet({ open, entries, onSpeak, onCopy, onClear, onClose }) {
  useEffect(() => {
    if (!open) return undefined;
    const handleKey = (e) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        onClose();
      }
    };
    window.addEventListener('keydown', handleKey, true);
    return () => window.removeEventListener('keydown', handleKey, true);
  }, [open, onClose]);

  if (!open) return null;

  return (
    <div
      className="modal-backdrop"
      role="dialog"
      aria-modal="true"
      aria-labelledby="history-sheet-title"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div className="modal-sheet" style={{ maxHeight: '78dvh' }}>
        <div className="sheet-handle" aria-hidden="true" />
        <div className="panel-header">
          <h2 id="history-sheet-title" className="modal-title">
            Recent Activity
          </h2>
          <span className="count-badge">{entries.length}</span>
          <span className="panel-header-spacer" />
          {entries.length > 0 && (
            <button
              type="button"
              className="btn-ghost danger"
              aria-label="Clear conversation history"
              onClick={() => {
                onClear();
                onClose();
              }}
            >
              Clear
            </button>
          )}
          <button
            type="button"
            className="icon-btn compact"
            title="Close history"
            aria-label="Close history"
            onClick={onClose}
          >
            <X size={20} />
          </button>
        </div>

        {entries.length === 0 ? (
          <div className="empty-state" style={{ marginTop: 14 }}>
            <History size={28} aria-hidden="true" />
            <span>
              Your voice, document, scene, and code exchanges will appear here.
            </span>
          </div>
        ) : (
          <div className="history-list" style={{ overflowY: 'auto', marginTop: 14 }}>
            {entries.map((entry) => (
              <HistoryEntryTile
                key={entry.id}
                entry={entry}
                onSpeak={onSpeak}
                onCopy={onCopy}
              />
            ))}
          </div>
        )}
      </div>
    </div>
  );
}
