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
      className="doc-banner"
      aria-label={`Active document: ${document.name}`}
    >
      <div className="doc-banner-icon" aria-hidden="true">
        <FileText size={19} />
      </div>
      <div className="doc-banner-body">
        <div className="doc-banner-name">{document.name}</div>
        <div className="doc-banner-meta">{formatDocumentMeta(document)}</div>
      </div>
      {onAskAboutDoc && (
        <button
          type="button"
          className="icon-btn compact"
          disabled={isLoading}
          onClick={onAskAboutDoc}
          title="Open in Code Help"
          aria-label={`Debug or ask about ${document.name}`}
          style={{ color: 'var(--violet)' }}
        >
          <Code2 size={19} />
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
        <X size={19} />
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
        <div className="confirm-icon" aria-hidden="true">
          <AlertTriangle size={20} />
        </div>
        <div>
          <div className="confirm-kicker">CONFIRMATION REQUIRED</div>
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
          <Check size={18} aria-hidden="true" />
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
