import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/glide_models.dart';

class GlideApiException implements Exception {
  const GlideApiException(this.message, {this.statusCode, this.isNetwork = false});

  final String message;
  final int? statusCode;
  final bool isNetwork;

  @override
  String toString() => message;
}

class GlideApiClient {
  GlideApiClient({
    required this.baseUrl,
    http.Client? httpClient,
    this.onSlowWake,
  }) : _client = httpClient ?? http.Client();

  String baseUrl;
  final http.Client _client;
  final VoidCallback? onSlowWake;

  bool _serverWoken = false;
  DateTime? _lastWakeAnnouncement;

  void setBaseUrl(String url) {
    baseUrl = url.trim().replaceAll(RegExp(r'/+$'), '');
    _serverWoken = false;
  }

  void dispose() {
    _client.close();
  }

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<T> _runWithTimeout<T>(
    Future<T> Function(Duration timeout) action, {
    bool announceSlowWake = true,
  }) async {
    final timeout = _serverWoken
        ? const Duration(seconds: 45)
        : const Duration(seconds: 65);
    var completed = false;
    Timer? slowTimer;

    if (announceSlowWake && onSlowWake != null) {
      slowTimer = Timer(const Duration(seconds: 5), () {
        if (completed) return;
        final now = DateTime.now();
        final recentlyAnnounced = _lastWakeAnnouncement != null &&
            now.difference(_lastWakeAnnouncement!) < const Duration(seconds: 20);
        if (!recentlyAnnounced) {
          _lastWakeAnnouncement = now;
          onSlowWake?.call();
        }
      });
    }

    try {
      final result = await action(timeout).timeout(timeout);
      _serverWoken = true;
      return result;
    } on GlideApiException {
      rethrow;
    } on TimeoutException {
      throw GlideApiException(
        'The Glide server at $baseUrl took too long to respond.',
        isNetwork: true,
      );
    } catch (_) {
      throw GlideApiException(
        'Could not reach the Glide backend at $baseUrl. Make sure the server is running.',
        isNetwork: true,
      );
    } finally {
      completed = true;
      slowTimer?.cancel();
    }
  }

  String _extractErrorMessage(String body, int statusCode) {
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map<String, dynamic> && parsed['detail'] != null) {
        return parsed['detail'].toString();
      }
    } catch (_) {
      // Fall through to generic status message.
    }
    return 'Request failed with status $statusCode.';
  }

  Map<String, dynamic> _decodeJsonOrThrow(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw GlideApiException(
        _extractErrorMessage(response.body, response.statusCode),
        statusCode: response.statusCode,
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw const GlideApiException('Unexpected response format from server.');
  }

  Future<HealthStatus> checkHealth({bool announceSlowWake = false}) async {
    final stopwatch = Stopwatch()..start();
    final response = await _runWithTimeout(
      (Duration timeout) => _client.get(_uri('/health')).timeout(timeout),
      announceSlowWake: announceSlowWake,
    );
    stopwatch.stop();
    final data = _decodeJsonOrThrow(response);
    return HealthStatus.fromJson(data, latencyMs: stopwatch.elapsedMilliseconds);
  }

  Future<List<TaskItem>> fetchTasks({bool announceSlowWake = false}) async {
    final response = await _runWithTimeout(
      (Duration timeout) => _client.get(_uri('/tasks')).timeout(timeout),
      announceSlowWake: announceSlowWake,
    );
    final data = _decodeJsonOrThrow(response);
    final rawList = data['tasks'] as List<dynamic>? ?? <dynamic>[];
    return rawList
        .map((dynamic item) => TaskItem.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<({TaskItem task, String reply})> createTask(String title) async {
    final response = await _runWithTimeout(
      (Duration timeout) => _client
          .post(
            _uri('/tasks'),
            headers: const <String, String>{'Content-Type': 'application/json'},
            body: jsonEncode(<String, String>{'title': title}),
          )
          .timeout(timeout),
    );
    final data = _decodeJsonOrThrow(response);
    final task = TaskItem.fromJson(data['task'] as Map<String, dynamic>);
    final reply = (data['reply'] ?? 'Added task ${task.title}.').toString();
    return (task: task, reply: reply);
  }

  Future<({TaskItem task, String reply})> toggleTask(int taskId) async {
    final response = await _runWithTimeout(
      (Duration timeout) =>
          _client.post(_uri('/tasks/$taskId/toggle')).timeout(timeout),
    );
    final data = _decodeJsonOrThrow(response);
    final task = TaskItem.fromJson(data['task'] as Map<String, dynamic>);
    final reply = (data['reply'] ?? 'Task updated.').toString();
    return (task: task, reply: reply);
  }

  Future<ConfirmationStageResponse> requestDeleteTask(int taskId) async {
    final response = await _runWithTimeout(
      (Duration timeout) =>
          _client.post(_uri('/tasks/$taskId/request-delete')).timeout(timeout),
    );
    final data = _decodeJsonOrThrow(response);
    return ConfirmationStageResponse.fromJson(data);
  }

  Future<ConfirmationStageResponse> requestClearCompleted() async {
    final response = await _runWithTimeout(
      (Duration timeout) =>
          _client.post(_uri('/tasks/request-clear-completed')).timeout(timeout),
    );
    final data = _decodeJsonOrThrow(response);
    return ConfirmationStageResponse.fromJson(data);
  }

  Future<AssistResponse> resolvePendingAction(String endpoint) async {
    final normalized = endpoint == 'confirm' ? 'confirm' : 'cancel';
    final response = await _runWithTimeout(
      (Duration timeout) =>
          _client.post(_uri('/$normalized')).timeout(timeout),
    );
    final data = _decodeJsonOrThrow(response);
    return AssistResponse.fromJson(data);
  }

  Future<AssistResponse> sendAssistQuery(String text) async {
    final response = await _runWithTimeout(
      (Duration timeout) => _client
          .post(
            _uri('/assist'),
            headers: const <String, String>{'Content-Type': 'application/json'},
            body: jsonEncode(<String, String>{'text': text}),
          )
          .timeout(timeout),
    );
    final data = _decodeJsonOrThrow(response);
    return AssistResponse.fromJson(data);
  }

  Future<CodeHelpResponse> analyzeCode({
    required String question,
    String? code,
  }) async {
    final cleanedCode = code?.trim();
    final response = await _runWithTimeout(
      (Duration timeout) => _client
          .post(
            _uri('/code-help'),
            headers: const <String, String>{'Content-Type': 'application/json'},
            body: jsonEncode(<String, dynamic>{
              'question': question,
              'code': (cleanedCode == null || cleanedCode.isEmpty)
                  ? null
                  : cleanedCode,
            }),
          )
          .timeout(timeout),
    );
    final data = _decodeJsonOrThrow(response);
    return CodeHelpResponse.fromJson(data);
  }

  Future<DocumentUploadResponse> uploadDocument({
    required String filename,
    required Uint8List bytes,
  }) async {
    final response = await _runWithTimeout((Duration timeout) async {
      final request = http.MultipartRequest('POST', _uri('/document'));
      request.files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: filename),
      );
      final streamed = await _client.send(request).timeout(timeout);
      return http.Response.fromStream(streamed);
    });
    final data = _decodeJsonOrThrow(response);
    return DocumentUploadResponse.fromJson(data, filename);
  }

  Future<String> clearDocument() async {
    final response = await _runWithTimeout(
      (Duration timeout) => _client.delete(_uri('/document')).timeout(timeout),
    );
    final data = _decodeJsonOrThrow(response);
    return (data['reply'] ?? 'Active document removed.').toString();
  }

  Future<String> analyzeVision({
    required String mode,
    required String filename,
    required Uint8List bytes,
  }) async {
    final response = await _runWithTimeout((Duration timeout) async {
      final request = http.MultipartRequest('POST', _uri('/vision'));
      request.fields['mode'] = mode;
      request.files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: filename),
      );
      final streamed = await _client.send(request).timeout(timeout);
      return http.Response.fromStream(streamed);
    });
    final data = _decodeJsonOrThrow(response);
    return (data['reply'] ?? 'Done.').toString();
  }
}

typedef VoidCallback = void Function();
