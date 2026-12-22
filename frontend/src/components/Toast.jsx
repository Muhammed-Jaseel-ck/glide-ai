import { AlertCircle, Check } from 'lucide-react';

export function Toast({ toast }) {
  if (!toast) return null;
  return (
    <div
      className={`glide-toast${toast.isError ? ' err' : ''}`}
      role="status"
      aria-live="polite"
    >
      {toast.isError ? (
        <AlertCircle size={15} aria-hidden="true" />
      ) : (
        <Check size={15} aria-hidden="true" />
      )}
      <span>{toast.message}</span>
    </div>
  );
}
