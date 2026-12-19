import {
  CheckCircle2,
  Circle,
  Inbox,
  ListChecks,
  Plus,
  RefreshCw,
  Trash2,
} from 'lucide-react';
import { useState } from 'react';

export function TasksPanel({
  tasks,
  filter,
  isRefreshing,
  isCreatingTask,
  isBusy,
  busyTaskIds,
  onFilterChanged,
  onRefresh,
  onCreateTask,
  onToggleTask,
  onRequestDeleteTask,
  onRequestClearCompleted,
}) {
  const [title, setTitle] = useState('');

  const total = tasks.length;
  const completedCount = tasks.filter((t) => t.completed).length;
  const activeCount = total - completedCount;
  const progress = total === 0 ? 0 : Math.round((completedCount / total) * 100);

  const visible = tasks.filter((t) => {
    if (filter === 'active') return !t.completed;
    if (filter === 'completed') return t.completed;
    return true;
  });

  async function handleSubmit(e) {
    e.preventDefault();
    const cleaned = title.trim();
    if (!cleaned || isCreatingTask) return;
    const ok = await onCreateTask(cleaned);
    if (ok) setTitle('');
  }

  let emptyMessage = 'No tasks yet. Add one above or ask Glide by voice.';
  let EmptyIcon = Inbox;
  if (filter === 'active') {
    emptyMessage = 'All caught up! No active tasks remaining.';
    EmptyIcon = CheckCircle2;
  } else if (filter === 'completed') {
    emptyMessage = 'No completed tasks yet.';
    EmptyIcon = ListChecks;
  }

  return (
    <section className="panel-card" aria-label="Tasks">
      <div className="panel-header">
        <h2 className="panel-title">Tasks</h2>
        <span className="count-badge">
          {total === 0 ? '0' : `${completedCount}/${total}`}
        </span>
        <span className="panel-header-spacer" />

        {completedCount > 0 && (
          <button
            type="button"
            className="btn-ghost danger"
            disabled={isBusy}
            onClick={onRequestClearCompleted}
            aria-label={`Clear ${completedCount} completed tasks`}
          >
            Clear done
          </button>
        )}

        <button
          type="button"
          className="icon-btn compact"
          disabled={isRefreshing}
          onClick={onRefresh}
          title="Refresh tasks"
          aria-label="Refresh tasks"
        >
          {isRefreshing ? (
            <span className="spinner" style={{ color: 'var(--accent)' }} />
          ) : (
            <RefreshCw size={18} />
          )}
        </button>
      </div>

      {total > 0 && (
        <div
          className="progress-track"
          role="progressbar"
          aria-valuenow={progress}
          aria-valuemin={0}
          aria-valuemax={100}
          aria-label="Task completion progress"
        >
          <div className="progress-fill" style={{ width: `${progress}%` }} />
        </div>
      )}

      <form className="quick-add-form" onSubmit={handleSubmit}>
        <input
          type="text"
          className="glide-input"
          value={title}
          onChange={(e) => setTitle(e.target.value)}
          placeholder="Add a task directly…"
          aria-label="Quick add a task"
        />
        <button
          type="submit"
          className="quick-add-btn"
          disabled={isCreatingTask || !title.trim()}
          aria-label="Add task"
          title="Add task"
        >
          {isCreatingTask ? <span className="spinner" /> : <Plus size={22} />}
        </button>
      </form>

      {total > 0 && (
        <div className="filter-row" role="group" aria-label="Filter tasks">
          {[
            { id: 'all', label: `All (${total})` },
            { id: 'active', label: `Active (${activeCount})` },
            { id: 'completed', label: `Done (${completedCount})` },
          ].map((pill) => (
            <button
              key={pill.id}
              type="button"
              className={`filter-pill${filter === pill.id ? ' selected' : ''}`}
              aria-pressed={filter === pill.id}
              aria-label={`Filter tasks: ${pill.label}`}
              onClick={() => onFilterChanged(pill.id)}
            >
              {pill.label}
            </button>
          ))}
        </div>
      )}

      {visible.length === 0 ? (
        <div className="empty-state">
          <EmptyIcon size={24} aria-hidden="true" />
          <span>{emptyMessage}</span>
        </div>
      ) : (
        <div className="tasks-list" role="list">
          {visible.map((task) => {
            const busy = busyTaskIds.has(task.id);
            return (
              <div key={task.id} className="task-row" role="listitem">
                <button
                  type="button"
                  className={`task-toggle-btn${task.completed ? ' done' : ''}`}
                  disabled={busy}
                  aria-pressed={task.completed}
                  aria-label={`Task ${task.title}, ${
                    task.completed ? 'completed' : 'active'
                  }. Click to toggle`}
                  onClick={() => onToggleTask(task)}
                >
                  {busy ? (
                    <span
                      className="spinner"
                      style={{ color: 'var(--accent)', flexShrink: 0 }}
                    />
                  ) : task.completed ? (
                    <CheckCircle2
                      size={20}
                      style={{ color: 'var(--success)', flexShrink: 0 }}
                      aria-hidden="true"
                    />
                  ) : (
                    <Circle
                      size={20}
                      style={{ color: 'var(--text-muted)', flexShrink: 0 }}
                      aria-hidden="true"
                    />
                  )}
                  <span className="task-title">{task.title}</span>
                </button>
                <button
                  type="button"
                  className="icon-btn compact"
                  style={{ marginRight: 6, color: 'var(--text-muted)' }}
                  disabled={isBusy || busy}
                  title="Delete task"
                  aria-label={`Delete task ${task.title}`}
                  onClick={() => onRequestDeleteTask(task)}
                >
                  <Trash2 size={18} />
                </button>
              </div>
            );
          })}
        </div>
      )}
    </section>
  );
}
