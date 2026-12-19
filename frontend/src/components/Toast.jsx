import { AlertCircle, CheckCircle2 } from 'lucide-react';

export function Toast({ toast }) {
  if (!toast) return null;
  return (
    <div className="glide-toast" role="status" aria-live="polite">
      {toast.isError ? (
        <AlertCircle size={18} className="err" aria-hidden="true" />
      ) : (
        <CheckCircle2 size={18} className="ok" aria-hidden="true" />
      )}
      <span>{toast.message}</span>
    </div>
  );
}
