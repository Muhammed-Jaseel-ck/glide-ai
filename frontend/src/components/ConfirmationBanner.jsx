import { AlertTriangle, Check, Code2, FileText, X } from 'lucide-react';
import { formatDocumentMeta } from '../utils/glideModels.js';

export function ActiveDocumentBanner({
  document,
  isLoading,
  onClear,
  onAskAboutDoc,
}) {
  return (
    <section
      className="doc-chip-bar"
      aria-label={`Active document: ${document.name}`}
    >
      <span className="doc-chip-icon" aria-hidden="true">
        <FileText size={17} />
      </span>
      <div className="doc-chip-info">
        <div className="doc-chip-name">{document.name}</div>
        <div className="doc-chip-meta">{formatDocumentMeta(document)}</div>
      </div>
      {onAskAboutDoc && (
        <button
          type="button"
          className="icon-btn compact"
          disabled={isLoading}
          onClick={onAskAboutDoc}
          title="Open in Code Help"
          aria-label={`Debug or ask about ${document.name}`}
        >
          <Code2 size={17} />
        </button>
      )}
      <button
        type="button"
        className="icon-btn compact"
        disabled={isLoading}
        onClick={onClear}
        title="Close document"
        aria-label={`Close active document ${document.name}`}
      >
        <X size={17} />
      </button>
    </section>
  );
}

export function ConfirmationBanner({
  description,
  isLoading,
  onConfirm,
  onCancel,
}) {
  return (
    <section
      className="confirm-banner"
      role="alert"
      aria-live="assertive"
      aria-label={`Confirmation required: ${description}`}
    >
      <div className="confirm-header">
        <AlertTriangle
          size={18}
          style={{ color: 'var(--warning)', flexShrink: 0, marginTop: 2 }}
          aria-hidden="true"
        />
        <div>
          <div className="confirm-kicker">Confirmation Required</div>
          <div className="confirm-desc">{description}</div>
        </div>
      </div>
      <div className="confirm-actions">
        <button
          type="button"
          className="btn btn-danger"
          disabled={isLoading}
          onClick={onConfirm}
          aria-label={`Confirm action: ${description}`}
        >
          <Check size={16} aria-hidden="true" />
          Confirm
        </button>
        <button
          type="button"
          className="btn btn-outline"
          disabled={isLoading}
          onClick={onCancel}
          aria-label="Cancel pending action"
        >
          Cancel
        </button>
      </div>
    </section>
  );
}
