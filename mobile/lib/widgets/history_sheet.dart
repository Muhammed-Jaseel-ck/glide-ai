import 'package:material_ui/material_ui.dart';

import '../models/glide_models.dart';
import '../theme/glide_theme.dart';

String formatEntryTime(DateTime dt) {
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

({String label, IconData icon, Color color}) describeConversationKind(
  ConversationKind kind,
) {
  switch (kind) {
    case ConversationKind.voice:
      return (
        label: 'Voice',
        icon: Icons.mic_rounded,
        color: GlideColors.accent,
      );
    case ConversationKind.text:
      return (
        label: 'Command',
        icon: Icons.chat_bubble_outline_rounded,
        color: GlideColors.accent,
      );
    case ConversationKind.document:
      return (
        label: 'Document',
        icon: Icons.description_outlined,
        color: GlideColors.accent,
      );
    case ConversationKind.scene:
      return (
        label: 'Scene',
        icon: Icons.camera_alt_outlined,
        color: GlideColors.success,
      );
    case ConversationKind.ocr:
      return (
        label: 'OCR',
        icon: Icons.document_scanner_outlined,
        color: GlideColors.warning,
      );
    case ConversationKind.code:
      return (
        label: 'Code Help',
        icon: Icons.code_rounded,
        color: GlideColors.violet,
      );
    case ConversationKind.task:
      return (
        label: 'Task',
        icon: Icons.check_circle_outline_rounded,
        color: GlideColors.success,
      );
    case ConversationKind.error:
      return (
        label: 'Alert',
        icon: Icons.error_outline_rounded,
        color: GlideColors.dangerSoft,
      );
    case ConversationKind.system:
      return (
        label: 'Glide',
        icon: Icons.graphic_eq_rounded,
        color: GlideColors.textSecondary,
      );
  }
}

Future<void> showConversationHistorySheet(
  BuildContext context, {
  required List<ConversationEntry> entries,
  required ValueChanged<String> onSpeak,
  required ValueChanged<String> onCopy,
  required VoidCallback onClear,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: GlideColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      side: BorderSide(color: GlideColors.border),
    ),
    builder: (BuildContext sheetContext) {
      return _ConversationHistorySheetContent(
        entries: entries,
        onSpeak: onSpeak,
        onCopy: onCopy,
        onClear: () {
          onClear();
          Navigator.of(sheetContext).pop();
        },
      );
    },
  );
}

class _ConversationHistorySheetContent extends StatelessWidget {
  const _ConversationHistorySheetContent({
    required this.entries,
    required this.onSpeak,
    required this.onCopy,
    required this.onClear,
  });

  final List<ConversationEntry> entries;
  final ValueChanged<String> onSpeak;
  final ValueChanged<String> onCopy;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.78;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 680),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: GlideColors.borderStrong,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Row(
                children: <Widget>[
                  Semantics(
                    header: true,
                    child: const Text(
                      'Recent Activity',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        color: GlideColors.textPrimary,
                      ),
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
                    ),
                    child: Text(
                      '${entries.length}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: GlideColors.textSecondary,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (entries.isNotEmpty)
                    Semantics(
                      button: true,
                      label: 'Clear conversation history',
                      child: TextButton(
                        onPressed: onClear,
                        style: TextButton.styleFrom(
                          foregroundColor: GlideColors.dangerSoft,
                        ),
                        child: const Text('Clear'),
                      ),
                    ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: 'Close history',
                    icon: const Icon(
                      Icons.close_rounded,
                      color: GlideColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (entries.isEmpty)
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: GlideColors.bg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: GlideColors.borderSubtle),
                  ),
                  child: const Column(
                    children: <Widget>[
                      Icon(
                        Icons.history_rounded,
                        size: 28,
                        color: GlideColors.textMuted,
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Your voice, document, scene, and code exchanges will appear here.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          color: GlideColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (BuildContext context, int index) {
                      return _HistoryEntryTile(
                        entry: entries[index],
                        onSpeak: onSpeak,
                        onCopy: onCopy,
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact inline recent activity card displayed on wide desktop viewports.
class RecentActivityCard extends StatelessWidget {
  const RecentActivityCard({
    super.key,
    required this.entries,
    required this.onSpeak,
    required this.onCopy,
    required this.onOpenAll,
  });

  final List<ConversationEntry> entries;
  final ValueChanged<String> onSpeak;
  final ValueChanged<String> onCopy;
  final VoidCallback onOpenAll;

  @override
  Widget build(BuildContext context) {
    final preview = entries.take(3).toList();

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
          Row(
            children: <Widget>[
              Semantics(
                header: true,
                child: const Text(
                  'Recent Activity',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: GlideColors.textPrimary,
                  ),
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: onOpenAll,
                child: Text(
                  entries.isEmpty ? 'Open' : 'View all (${entries.length})',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (preview.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Ask Glide a question, scan text, or upload a file to build your session history.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: GlideColors.textSecondary,
                ),
              ),
            )
          else
            ...preview.map(
              (ConversationEntry entry) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _HistoryEntryTile(
                  entry: entry,
                  onSpeak: onSpeak,
                  onCopy: onCopy,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HistoryEntryTile extends StatelessWidget {
  const _HistoryEntryTile({
    required this.entry,
    required this.onSpeak,
    required this.onCopy,
  });

  final ConversationEntry entry;
  final ValueChanged<String> onSpeak;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final badge = describeConversationKind(entry.kind);

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: GlideColors.bg.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: GlideColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(badge.icon, size: 14, color: badge.color),
              const SizedBox(width: 6),
              Text(
                badge.label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: badge.color,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                formatEntryTime(entry.timestamp),
                style: const TextStyle(
                  fontSize: 11,
                  color: GlideColors.textMuted,
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: () => onSpeak(entry.reply),
                tooltip: 'Replay aloud',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.volume_up_rounded,
                  size: 16,
                  color: GlideColors.textSecondary,
                ),
              ),
              IconButton(
                onPressed: () => onCopy(entry.reply),
                tooltip: 'Copy reply',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.copy_rounded,
                  size: 15,
                  color: GlideColors.textSecondary,
                ),
              ),
            ],
          ),
          if (entry.prompt != null && entry.prompt!.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              entry.prompt!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: GlideColors.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 5),
          Text(
            entry.reply,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.45,
              color: GlideColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
