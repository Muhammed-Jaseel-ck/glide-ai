import 'package:material_ui/material_ui.dart';

import '../models/glide_models.dart';
import '../theme/glide_theme.dart';

/// Professional, accessible Task Manager panel with inline quick-add,
/// completion progress bar, filter chips, per-task busy indicators,
/// and guarded delete / clear-completed actions.
class TasksPanel extends StatefulWidget {
  const TasksPanel({
    super.key,
    required this.tasks,
    required this.filter,
    required this.isRefreshing,
    required this.isCreatingTask,
    required this.isBusy,
    required this.busyTaskIds,
    required this.onFilterChanged,
    required this.onRefresh,
    required this.onCreateTask,
    required this.onToggleTask,
    required this.onRequestDeleteTask,
    required this.onRequestClearCompleted,
  });

  final List<TaskItem> tasks;
  final TaskFilter filter;
  final bool isRefreshing;
  final bool isCreatingTask;
  final bool isBusy;
  final Set<int> busyTaskIds;
  final ValueChanged<TaskFilter> onFilterChanged;
  final VoidCallback onRefresh;
  final Future<bool> Function(String title) onCreateTask;
  final ValueChanged<TaskItem> onToggleTask;
  final ValueChanged<TaskItem> onRequestDeleteTask;
  final VoidCallback onRequestClearCompleted;

  @override
  State<TasksPanel> createState() => _TasksPanelState();
}

class _TasksPanelState extends State<TasksPanel> {
  final TextEditingController _quickAddController = TextEditingController();

  @override
  void dispose() {
    _quickAddController.dispose();
    super.dispose();
  }

  Future<void> _submitQuickAdd() async {
    final title = _quickAddController.text.trim();
    if (title.isEmpty || widget.isCreatingTask) return;
    final ok = await widget.onCreateTask(title);
    if (ok && mounted) {
      _quickAddController.clear();
    }
  }

  List<TaskItem> _filteredTasks() {
    switch (widget.filter) {
      case TaskFilter.all:
        return widget.tasks;
      case TaskFilter.active:
        return widget.tasks.where((TaskItem t) => !t.completed).toList();
      case TaskFilter.completed:
        return widget.tasks.where((TaskItem t) => t.completed).toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.tasks.length;
    final completedCount =
        widget.tasks.where((TaskItem t) => t.completed).length;
    final activeCount = total - completedCount;
    final progress = total == 0 ? 0.0 : completedCount / total;
    final visible = _filteredTasks();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: GlideColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: GlideColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Header
          Row(
            children: <Widget>[
              Semantics(
                header: true,
                child: Row(
                  children: <Widget>[
                    const Text(
                      'Tasks',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: GlideColors.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: GlideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: GlideColors.borderSubtle),
                      ),
                      child: Text(
                        total == 0 ? '0' : '$completedCount/$total',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: GlideColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (completedCount > 0)
                Semantics(
                  button: true,
                  label: 'Clear $completedCount completed tasks',
                  hint: 'Requests confirmation before deleting completed tasks',
                  child: TextButton(
                    onPressed: widget.isBusy
                        ? null
                        : widget.onRequestClearCompleted,
                    style: TextButton.styleFrom(
                      foregroundColor: GlideColors.dangerSoft,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: const Size(44, 34),
                    ),
                    child: const Text(
                      'Clear done',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              Semantics(
                button: true,
                label: 'Refresh tasks',
                child: IconButton(
                  onPressed: widget.isRefreshing ? null : widget.onRefresh,
                  tooltip: 'Refresh tasks',
                  icon: widget.isRefreshing
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: GlideColors.accent,
                          ),
                        )
                      : const Icon(
                          Icons.refresh_rounded,
                          size: 20,
                          color: GlideColors.textSecondary,
                        ),
                ),
              ),
            ],
          ),

          // Progress bar when tasks exist
          if (total > 0) ...<Widget>[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: GlideColors.surfaceRaised,
                valueColor: const AlwaysStoppedAnimation<Color>(
                  GlideColors.success,
                ),
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Inline quick add input
          Row(
            children: <Widget>[
              Expanded(
                child: Semantics(
                  textField: true,
                  label: 'Quick add a task',
                  child: TextField(
                    controller: _quickAddController,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submitQuickAdd(),
                    style: const TextStyle(
                      fontSize: 14,
                      color: GlideColors.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Add a task directly…',
                      hintStyle: const TextStyle(
                        color: GlideColors.textMuted,
                        fontSize: 13.5,
                      ),
                      filled: true,
                      fillColor: GlideColors.bg,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: GlideColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                          color: GlideColors.accent,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Semantics(
                button: true,
                label: 'Add task',
                child: SizedBox(
                  height: 42,
                  width: 42,
                  child: FilledButton(
                    onPressed: widget.isCreatingTask ? null : _submitQuickAdd,
                    style: FilledButton.styleFrom(
                      backgroundColor: GlideColors.surfaceRaised,
                      foregroundColor: GlideColors.accent,
                      padding: EdgeInsets.zero,
                      side: const BorderSide(color: GlideColors.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: widget.isCreatingTask
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: GlideColors.accent,
                            ),
                          )
                        : const Icon(Icons.add_rounded, size: 22),
                  ),
                ),
              ),
            ],
          ),

          // Filter chips
          if (total > 0) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                _FilterPill(
                  label: 'All ($total)',
                  selected: widget.filter == TaskFilter.all,
                  onTap: () => widget.onFilterChanged(TaskFilter.all),
                ),
                _FilterPill(
                  label: 'Active ($activeCount)',
                  selected: widget.filter == TaskFilter.active,
                  onTap: () => widget.onFilterChanged(TaskFilter.active),
                ),
                _FilterPill(
                  label: 'Done ($completedCount)',
                  selected: widget.filter == TaskFilter.completed,
                  onTap: () => widget.onFilterChanged(TaskFilter.completed),
                ),
              ],
            ),
          ],

          const SizedBox(height: 12),

          // Task rows or empty state
          if (visible.isEmpty)
            _buildEmptyState()
          else
            Container(
              decoration: BoxDecoration(
                color: GlideColors.bg.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: GlideColors.borderSubtle),
              ),
              child: ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: visible.length,
                separatorBuilder: (_, _) => const Divider(
                  height: 1,
                  color: GlideColors.borderSubtle,
                ),
                itemBuilder: (BuildContext context, int index) {
                  final task = visible[index];
                  final busy = widget.busyTaskIds.contains(task.id);
                  return _TaskRow(
                    task: task,
                    busy: busy,
                    disableDelete: widget.isBusy || busy,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(index == 0 ? 14 : 0),
                      bottom: Radius.circular(
                        index == visible.length - 1 ? 14 : 0,
                      ),
                    ),
                    onToggle: () => widget.onToggleTask(task),
                    onDelete: () => widget.onRequestDeleteTask(task),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    String message;
    IconData icon;
    switch (widget.filter) {
      case TaskFilter.active:
        message = 'All caught up! No active tasks remaining.';
        icon = Icons.task_alt_rounded;
      case TaskFilter.completed:
        message = 'No completed tasks yet.';
        icon = Icons.checklist_rounded;
      case TaskFilter.all:
        message = 'No tasks yet. Add one above or ask Glide by voice.';
        icon = Icons.inbox_outlined;
    }

    return Semantics(
      label: message,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
        decoration: BoxDecoration(
          color: GlideColors.bg.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: GlideColors.borderSubtle),
        ),
        child: Column(
          children: <Widget>[
            Icon(icon, color: GlideColors.textMuted, size: 24),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                color: GlideColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: 'Filter tasks: $label',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? GlideColors.accent.withValues(alpha: 0.16)
                : GlideColors.bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? GlideColors.accent.withValues(alpha: 0.55)
                  : GlideColors.borderSubtle,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: selected
                  ? GlideColors.accent
                  : GlideColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.task,
    required this.busy,
    required this.disableDelete,
    required this.borderRadius,
    required this.onToggle,
    required this.onDelete,
  });

  final TaskItem task;
  final bool busy;
  final bool disableDelete;
  final BorderRadius borderRadius;
  final VoidCallback onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Semantics(
            button: true,
            toggled: task.completed,
            label:
                'Task ${task.title}, ${task.completed ? "completed" : "active"}',
            hint: 'Tap to toggle completion status',
            child: InkWell(
              borderRadius: BorderRadius.only(
                topLeft: borderRadius.topLeft,
                bottomLeft: borderRadius.bottomLeft,
              ),
              onTap: busy ? null : onToggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                child: Row(
                  children: <Widget>[
                    if (busy)
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: GlideColors.accent,
                        ),
                      )
                    else
                      Icon(
                        task.completed
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked_rounded,
                        color: task.completed
                            ? GlideColors.success
                            : GlideColors.textMuted,
                        size: 21,
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        task.title,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          color: task.completed
                              ? GlideColors.textMuted
                              : GlideColors.textPrimary,
                          decoration: task.completed
                              ? TextDecoration.lineThrough
                              : TextDecoration.none,
                          decorationColor: GlideColors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Semantics(
          button: true,
          label: 'Delete task ${task.title}',
          hint: 'Requests confirmation to delete this task',
          child: IconButton(
            onPressed: disableDelete ? null : onDelete,
            tooltip: 'Delete task',
            icon: const Icon(
              Icons.delete_outline_rounded,
              color: GlideColors.textMuted,
              size: 19,
            ),
          ),
        ),
      ],
    );
  }
}
