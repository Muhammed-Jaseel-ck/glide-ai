enum TaskFilter { all, active, completed }

enum VoiceState { ready, listening, thinking, speaking, offline }

enum ConversationKind {
  voice,
  text,
  document,
  scene,
  ocr,
  code,
  task,
  system,
  error,
}

class TaskItem {
  const TaskItem({
    required this.id,
    required this.title,
    required this.completed,
    this.createdAt,
  });

  final int id;
  final String title;
  final bool completed;
  final String? createdAt;

  factory TaskItem.fromJson(Map<String, dynamic> json) {
    return TaskItem(
      id: (json['id'] as num).toInt(),
      title: (json['title'] ?? '').toString(),
      completed: json['completed'] == true,
      createdAt: json['created_at'] as String?,
    );
  }
}

class ActiveDocumentInfo {
  const ActiveDocumentInfo({
    required this.name,
    this.charCount,
    this.wordCount,
  });

  final String name;
  final int? charCount;
  final int? wordCount;

  String get metaSummary {
    if (wordCount != null && wordCount! > 0) {
      final noun = wordCount == 1 ? 'word' : 'words';
      return '$wordCount $noun loaded';
    }
    if (charCount != null && charCount! > 0) {
      return '$charCount chars loaded';
    }
    return 'Active context';
  }
}

class HealthStatus {
  const HealthStatus({
    required this.connected,
    this.activeDocument,
    this.pendingConfirmation = false,
    this.pendingDescription,
    this.groqConfigured,
    this.geminiConfigured,
    this.latencyMs,
  });

  final bool connected;
  final ActiveDocumentInfo? activeDocument;
  final bool pendingConfirmation;
  final String? pendingDescription;
  final bool? groqConfigured;
  final bool? geminiConfigured;
  final int? latencyMs;

  factory HealthStatus.fromJson(Map<String, dynamic> json, {int? latencyMs}) {
    final docInfoJson = json['active_document_info'];
    final docName = json['active_document'] as String?;
    ActiveDocumentInfo? docInfo;
    if (docInfoJson is Map<String, dynamic> && docInfoJson['name'] != null) {
      docInfo = ActiveDocumentInfo(
        name: docInfoJson['name'].toString(),
        charCount: (docInfoJson['char_count'] as num?)?.toInt(),
        wordCount: (docInfoJson['word_count'] as num?)?.toInt(),
      );
    } else if (docName != null && docName.isNotEmpty) {
      docInfo = ActiveDocumentInfo(name: docName);
    }

    final aiJson = json['ai_configured'];
    bool? groqOk;
    bool? geminiOk;
    if (aiJson is Map<String, dynamic>) {
      groqOk = aiJson['groq'] == true;
      geminiOk = aiJson['gemini'] == true;
    }

    return HealthStatus(
      connected: true,
      activeDocument: docInfo,
      pendingConfirmation: json['pending_confirmation'] == true,
      pendingDescription: json['pending_description'] as String?,
      groqConfigured: groqOk,
      geminiConfigured: geminiOk,
      latencyMs: latencyMs,
    );
  }
}

class AssistResponse {
  const AssistResponse({
    required this.reply,
    this.requiresConfirmation = false,
    this.pendingDescription,
    this.tasksChanged = false,
    this.provider,
  });

  final String reply;
  final bool requiresConfirmation;
  final String? pendingDescription;
  final bool tasksChanged;
  final String? provider;

  factory AssistResponse.fromJson(Map<String, dynamic> json) {
    return AssistResponse(
      reply: (json['reply'] ?? 'Done.').toString(),
      requiresConfirmation: json['requires_confirmation'] == true,
      pendingDescription: json['pending_description'] as String?,
      tasksChanged: json['new_task'] != null ||
          json['tasks_changed'] == true ||
          json['action_executed'] == true,
      provider: json['provider'] as String?,
    );
  }
}

class CodeHelpResponse {
  const CodeHelpResponse({
    required this.spokenSummary,
    required this.codeFix,
    this.source,
    this.provider,
  });

  final String spokenSummary;
  final String codeFix;
  final String? source;
  final String? provider;

  factory CodeHelpResponse.fromJson(Map<String, dynamic> json) {
    return CodeHelpResponse(
      spokenSummary:
          (json['spoken_summary'] ?? json['reply'] ?? '').toString(),
      codeFix: (json['code_fix'] ?? '').toString(),
      source: json['source'] as String?,
      provider: json['provider'] as String?,
    );
  }
}

class DocumentUploadResponse {
  const DocumentUploadResponse({
    required this.document,
    required this.summary,
  });

  final ActiveDocumentInfo document;
  final String summary;

  factory DocumentUploadResponse.fromJson(
    Map<String, dynamic> json,
    String fallbackName,
  ) {
    return DocumentUploadResponse(
      document: ActiveDocumentInfo(
        name: (json['document_name'] ?? fallbackName).toString(),
        charCount: (json['char_count'] as num?)?.toInt(),
        wordCount: (json['word_count'] as num?)?.toInt(),
      ),
      summary:
          (json['summary'] ?? json['reply'] ?? 'Document loaded.').toString(),
    );
  }
}

class ConfirmationStageResponse {
  const ConfirmationStageResponse({
    required this.reply,
    required this.requiresConfirmation,
    this.pendingDescription,
  });

  final String reply;
  final bool requiresConfirmation;
  final String? pendingDescription;

  factory ConfirmationStageResponse.fromJson(Map<String, dynamic> json) {
    final requires = json['requires_confirmation'] == true;
    final reply = (json['reply'] ?? 'Confirm action?').toString();
    return ConfirmationStageResponse(
      reply: reply,
      requiresConfirmation: requires,
      pendingDescription: requires
          ? (json['pending_description'] ?? reply).toString()
          : null,
    );
  }
}

class ConversationEntry {
  const ConversationEntry({
    required this.id,
    required this.kind,
    required this.reply,
    required this.timestamp,
    this.prompt,
    this.meta,
  });

  final String id;
  final ConversationKind kind;
  final String reply;
  final DateTime timestamp;
  final String? prompt;
  final String? meta;
}

class VoiceSettings {
  const VoiceSettings({
    this.autoSpeak = true,
    this.speechRateMultiplier = 1.0,
  });

  final bool autoSpeak;

  /// User-facing multiplier from 0.6 (slow) to 1.5 (fast).
  final double speechRateMultiplier;

  VoiceSettings copyWith({
    bool? autoSpeak,
    double? speechRateMultiplier,
  }) {
    return VoiceSettings(
      autoSpeak: autoSpeak ?? this.autoSpeak,
      speechRateMultiplier: speechRateMultiplier ?? this.speechRateMultiplier,
    );
  }
}

class StructuredCodeSummary {
  const StructuredCodeSummary({
    this.scope,
    this.functionName,
    this.issue,
    this.fix,
  });

  final String? scope;
  final String? functionName;
  final String? issue;
  final String? fix;

  bool get hasStructuredParts =>
      scope != null || functionName != null || issue != null || fix != null;

  /// Parses the backend's 4-part spoken summary format when present.
  static StructuredCodeSummary? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final scopeMatch = RegExp(
      r'Scope(?:\s+or\s+File)?:\s*(.*?)(?=\s*Function:|\s*Issue:|\s*Fix:|$)',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(trimmed);
    final fnMatch = RegExp(
      r'Function:\s*(.*?)(?=\s*Issue:|\s*Fix:|$)',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(trimmed);
    final issueMatch = RegExp(
      r'Issue:\s*(.*?)(?=\s*Fix:|$)',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(trimmed);
    final fixMatch = RegExp(
      r'Fix:\s*(.*)$',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(trimmed);

    final summary = StructuredCodeSummary(
      scope: _cleanPart(scopeMatch?.group(1)),
      functionName: _cleanPart(fnMatch?.group(1)),
      issue: _cleanPart(issueMatch?.group(1)),
      fix: _cleanPart(fixMatch?.group(1)),
    );

    if (!summary.hasStructuredParts ||
        (summary.issue == null && summary.fix == null)) {
      return null;
    }
    return summary;
  }

  static String? _cleanPart(String? value) {
    final text = value?.trim();
    if (text == null || text.isEmpty) return null;
    return text;
  }
}
