import { Copy, History, Volume2 } from 'lucide-react';
import {
  describeConversationKind,
  formatEntryTime,
  getRetentionOption,
} from '../utils/glideModels.js';

export function ActivityTabPanel({
  entries,
  retentionId,
  onOpenSettings,
  onSpeak,
  onCopy,
  onClear,
}) {
  const retention = getRetentionOption(retentionId);
  const retentionText =
    retention.ms == null
      ? 'Saved on this device until cleared'
      : `Auto-deletes after ${retention.label} · Saved on this device`;

  return (
    <section aria-label="History">
      <div className="page-header">
        <h2 className="page-title">History</h2>
        <span className="count-pill">{entries.length}</span>
        <span className="spacer" />
        {entries.length > 0 && (
          <button
            type="button"
            className="btn-ghost danger"
            aria-label="Clear conversation history"
            onClick={onClear}
          >
            Clear
          </button>
        )}
      </div>

      <div className="history-retention-note">
        <span>{retentionText}</span>
        {onOpenSettings && (
          <>
            <span aria-hidden="true">·</span>
            <button
              type="button"
              className="inline-link-btn"
              onClick={onOpenSettings}
            >
              Change
            </button>
          </>
        )}
      </div>

      {entries.length === 0 ? (
        <div className="empty-state">
          <History size={24} strokeWidth={1.6} aria-hidden="true" />
          <span>Your voice, document, scene, and code replies will appear here.</span>
        </div>
      ) : (
        <div className="clean-list">
          {entries.map((entry) => {
            const badge = describeConversationKind(entry.kind);
            return (
              <article key={entry.id} className="history-row">
                <div className="history-row-meta">
                  <span
                    className="history-dot"
                    style={{ background: badge.color }}
                    aria-hidden="true"
                  />
                  <span className="history-kind">{badge.label}</span>
                  <span className="history-time">
                    {formatEntryTime(entry.timestamp)}
                  </span>
                  <span className="spacer" />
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
                  <div className="history-prompt">{entry.prompt}</div>
                )}

                <div className="history-reply">{entry.reply}</div>
              </article>
            );
          })}
        </div>
      )}
    </section>
  );
}
