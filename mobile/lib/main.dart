import 'dart:async';
import 'dart:convert';

import 'package:accessible_flutter_tts/accessible_flutter_tts.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import 'services/ocr_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GlideApp());
}

class _GlideColors {
  static const Color bg = Color(0xFF0A0D14);
  static const Color dockBg = Color(0xFF0E121B);
  static const Color surface = Color(0xFF131722);
  static const Color surfaceRaised = Color(0xFF1A2030);
  static const Color border = Color(0xFF252D40);
  static const Color borderSubtle = Color(0xFF1D2436);
  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color accent = Color(0xFF38BDF8);
  static const Color accentDarkText = Color(0xFF04131E);
  static const Color success = Color(0xFF34D399);
  static const Color warning = Color(0xFFF59E0B);
  static const Color danger = Color(0xFFEF4444);
  static const Color violet = Color(0xFFA78BFA);
}

class GlideApp extends StatelessWidget {
  const GlideApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Glide AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _GlideColors.bg,
        colorScheme: const ColorScheme.dark(
          primary: _GlideColors.accent,
          onPrimary: _GlideColors.accentDarkText,
          secondary: _GlideColors.success,
          onSecondary: Color(0xFF031A11),
          surface: _GlideColors.surface,
          onSurface: _GlideColors.textPrimary,
          error: _GlideColors.danger,
          onError: Colors.white,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: _GlideColors.bg,
          foregroundColor: _GlideColors.textPrimary,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
      ),
      home: const GlideHomeScreen(),
    );
  }
}

class TaskItem {
  const TaskItem({
    required this.id,
    required this.title,
    required this.completed,
  });

  final int id;
  final String title;
  final bool completed;

  factory TaskItem.fromJson(Map<String, dynamic> json) {
    return TaskItem(
      id: (json['id'] as num).toInt(),
      title: (json['title'] ?? '').toString(),
      completed: json['completed'] == true,
    );
  }
}

class GlideHomeScreen extends StatefulWidget {
  const GlideHomeScreen({super.key});

  @override
  State<GlideHomeScreen> createState() => _GlideHomeScreenState();
}

class _GlideHomeScreenState extends State<GlideHomeScreen> {
  static const bool _hasExplicitBackendEnv = bool.hasEnvironment('BACKEND_URL');
  static const String _defaultBackendUrl = String.fromEnvironment(
    'BACKEND_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );

  static String _resolveInitialBackendUrl() {
    if (_hasExplicitBackendEnv || !kIsWeb) {
      return _defaultBackendUrl;
    }
    final host = Uri.base.host;
    if (host.isEmpty || host == '127.0.0.1' || host == 'localhost') {
      return _defaultBackendUrl;
    }
    return '${Uri.base.scheme}://$host:8000';
  }

  String _backendUrl = _resolveInitialBackendUrl();
  bool _serverWoken = false;
  DateTime? _lastWakeAnnouncement;

  final FlutterTts _tts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();
  final ImagePicker _imagePicker = ImagePicker();
  final TextEditingController _textController = TextEditingController();

  bool _speechInitialized = false;
  bool _isListening = false;
  bool _isLoading = false;
  bool _isSpeaking = false;
  bool _backendConnected = false;
  bool _hasSubmittedUtterance = false;
  bool _requiresConfirmation = false;

  String _statusLabel = 'Ready';
  String _recognizedWords = '';
  String _latestReply =
      'Tap the Talk button below to speak with Glide, or choose Read Doc, Scene, Read Text, or Code Help.';
  String? _activeDocName;
  String? _pendingDescription;
  List<TaskItem> _tasks = <TaskItem>[];

  @override
  void initState() {
    super.initState();
    _initTts();
    _loadInitialState();
  }

  @override
  void dispose() {
    unawaited(_stopSpeaking());
    unawaited(_speech.cancel());
    _textController.dispose();
    super.dispose();
  }

  Future<void> _initTts() async {
    try {
      _tts.setStartHandler(() {
        if (!mounted) return;
        setState(() {
          _isSpeaking = true;
        });
      });
      _tts.setCompletionHandler(() {
        if (!mounted) return;
        setState(() {
          _isSpeaking = false;
        });
      });
      _tts.setCancelHandler(() {
        if (!mounted) return;
        setState(() {
          _isSpeaking = false;
        });
      });
      _tts.setErrorHandler((dynamic _) {
        if (!mounted) return;
        setState(() {
          _isSpeaking = false;
        });
      });
      await _tts.setLanguage('en-US');
      await _tts.setSpeechRate(kIsWeb ? 1.0 : 0.5);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
    } catch (_) {
      // Ignore TTS initialization failures in headless test environments.
    }
  }

  Future<void> _stopSpeaking() async {
    if (mounted && _isSpeaking) {
      setState(() {
        _isSpeaking = false;
      });
    }
    try {
      await _tts.stop();
    } catch (_) {
      // Ignore if platform channel is unavailable.
    }
  }

  Future<void> _handleUniversalStop() async {
    await HapticFeedback.mediumImpact();
    await _stopSpeaking();
    if (_isListening) {
      _hasSubmittedUtterance = true;
      try {
        await _speech.cancel();
      } catch (_) {
        // Ignore if speech plugin is unavailable.
      }
      if (!mounted) return;
      setState(() {
        _isListening = false;
        _statusLabel = 'Ready';
      });
    }
  }

  Future<void> _speak(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    await _stopSpeaking();
    if (kIsWeb) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    try {
      if (mounted) {
        setState(() {
          _isSpeaking = true;
        });
      }
      await _tts.speak(trimmed);
    } catch (_) {
      if (mounted) {
        setState(() {
          _isSpeaking = false;
        });
      }
    }
  }

  Future<T> _runServerRequest<T>(
    Future<T> Function(Duration timeout) action,
  ) async {
    final timeout = _serverWoken
        ? const Duration(seconds: 45)
        : const Duration(seconds: 65);
    var completed = false;

    final slowTimer = Timer(const Duration(seconds: 5), () {
      if (completed || !mounted) return;
      final now = DateTime.now();
      final recentlyAnnounced = _lastWakeAnnouncement != null &&
          now.difference(_lastWakeAnnouncement!) < const Duration(seconds: 20);
      if (!recentlyAnnounced) {
        _lastWakeAnnouncement = now;
        unawaited(_speak('Waking up the Glide server, one moment'));
      }
    });

    try {
      final result = await action(timeout).timeout(timeout);
      _serverWoken = true;
      return result;
    } finally {
      completed = true;
      slowTimer.cancel();
    }
  }

  Future<bool> _ensureSpeechInitialized() async {
    if (_speechInitialized) return true;
    try {
      _speechInitialized = await _speech.initialize(
        onStatus: _handleSpeechStatus,
        onError: (dynamic _) {
          if (!mounted) return;
          setState(() {
            _isListening = false;
            _statusLabel = 'Ready';
          });
        },
      );
    } catch (_) {
      _speechInitialized = false;
    }
    return _speechInitialized;
  }

  Future<void> _loadInitialState() async {
    await Future.wait<void>(<Future<void>>[
      _fetchHealth(),
      _fetchTasks(),
    ]);
  }

  Future<void> _fetchHealth() async {
    try {
      final response = await _runServerRequest(
        (Duration timeout) =>
            http.get(Uri.parse('$_backendUrl/health')).timeout(timeout),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (!mounted) return;
        setState(() {
          _backendConnected = true;
          _activeDocName = data['active_document'] as String?;
          _requiresConfirmation = data['pending_confirmation'] == true;
          _pendingDescription = data['pending_description'] as String?;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _backendConnected = false;
      });
    }
  }

  Future<void> _fetchTasks() async {
    try {
      final response = await _runServerRequest(
        (Duration timeout) =>
            http.get(Uri.parse('$_backendUrl/tasks')).timeout(timeout),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final rawList = (data['tasks'] as List<dynamic>? ?? <dynamic>[]);
        final parsed = rawList
            .map((dynamic e) => TaskItem.fromJson(e as Map<String, dynamic>))
            .toList();
        if (!mounted) return;
        setState(() {
          _backendConnected = true;
          _tasks = parsed;
        });
      }
    } catch (_) {
      // Keep existing task state when backend is unreachable.
    }
  }

  String _extractErrorMessage(String body, int statusCode) {
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map<String, dynamic> && parsed['detail'] != null) {
        return parsed['detail'].toString();
      }
    } catch (_) {
      // Fall back to generic message.
    }
    return 'Request failed with status $statusCode.';
  }

  void _setReply(String message, {String status = 'Ready'}) {
    if (!mounted) return;
    setState(() {
      _latestReply = message;
      _statusLabel = status;
      _isLoading = false;
    });
  }

  Future<void> _sendAssistQuery(String rawText) async {
    final query = rawText.trim();
    if (query.isEmpty) return;

    setState(() {
      _isLoading = true;
      _statusLabel = 'Thinking...';
    });

    try {
      final response = await _runServerRequest(
        (Duration timeout) => http
            .post(
              Uri.parse('$_backendUrl/assist'),
              headers: <String, String>{'Content-Type': 'application/json'},
              body: jsonEncode(<String, String>{'text': query}),
            )
            .timeout(timeout),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final reply = (data['reply'] ?? 'Done.').toString();
        final needsConfirm = data['requires_confirmation'] == true;
        final pendingDesc = data['pending_description'] as String?;
        final shouldRefreshTasks =
            data['new_task'] != null ||
            data['tasks_changed'] == true ||
            data['action_executed'] == true;

        if (!mounted) return;
        setState(() {
          _backendConnected = true;
          _latestReply = reply;
          _statusLabel = 'Ready';
          _isLoading = false;
          _requiresConfirmation = needsConfirm;
          _pendingDescription = needsConfirm ? (pendingDesc ?? reply) : null;
        });
        if (shouldRefreshTasks) {
          await _fetchTasks();
        }
        await _speak(reply);
      } else {
        final err = _extractErrorMessage(response.body, response.statusCode);
        _setReply(err);
        await _speak(err);
      }
    } catch (_) {
      final msg =
          'Could not reach the Glide backend at $_backendUrl. Make sure the server is running.';
      if (!mounted) return;
      setState(() {
        _backendConnected = false;
      });
      _setReply(msg);
      await _speak(msg);
    }
  }

  Future<void> _toggleTask(TaskItem task) async {
    await HapticFeedback.selectionClick();
    await _stopSpeaking();

    try {
      final response = await _runServerRequest(
        (Duration timeout) => http
            .post(Uri.parse('$_backendUrl/tasks/${task.id}/toggle'))
            .timeout(timeout),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final updated = TaskItem.fromJson(data['task'] as Map<String, dynamic>);
        final reply = (data['reply'] ?? 'Task updated.').toString();
        if (!mounted) return;
        setState(() {
          _backendConnected = true;
          _tasks = _tasks
              .map((TaskItem item) => item.id == updated.id ? updated : item)
              .toList();
          _latestReply = reply;
          _statusLabel = 'Ready';
        });
        await _speak(reply);
      } else {
        final err = _extractErrorMessage(response.body, response.statusCode);
        _setReply(err);
        await _speak(err);
      }
    } catch (_) {
      const msg = 'Unable to update task right now.';
      _setReply(msg);
      await _speak(msg);
    }
  }

  Future<void> _requestDeleteTask(TaskItem task) async {
    await HapticFeedback.mediumImpact();
    await _stopSpeaking();

    try {
      final response = await _runServerRequest(
        (Duration timeout) => http
            .post(Uri.parse('$_backendUrl/tasks/${task.id}/request-delete'))
            .timeout(timeout),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final reply = (data['reply'] ?? 'Confirm delete?').toString();
        final pendingDesc = (data['pending_description'] ?? reply).toString();
        if (!mounted) return;
        setState(() {
          _backendConnected = true;
          _requiresConfirmation = data['requires_confirmation'] == true;
          _pendingDescription = _requiresConfirmation ? pendingDesc : null;
          _latestReply = reply;
          _statusLabel = 'Ready';
        });
        await _speak(reply);
      } else {
        final err = _extractErrorMessage(response.body, response.statusCode);
        _setReply(err);
        await _speak(err);
      }
    } catch (_) {
      const msg = 'Unable to request task deletion right now.';
      _setReply(msg);
      await _speak(msg);
    }
  }

  Future<void> _resolvePendingAction(String endpoint) async {
    await HapticFeedback.mediumImpact();
    await _stopSpeaking();

    setState(() {
      _isLoading = true;
      _statusLabel = endpoint == 'confirm' ? 'Confirming...' : 'Cancelling...';
    });

    try {
      final response = await _runServerRequest(
        (Duration timeout) =>
            http.post(Uri.parse('$_backendUrl/$endpoint')).timeout(timeout),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final reply = (data['reply'] ?? 'Done.').toString();
        final tasksChanged =
            data['tasks_changed'] == true || data['action_executed'] == true;
        if (!mounted) return;
        setState(() {
          _backendConnected = true;
          _requiresConfirmation = false;
          _pendingDescription = null;
          _latestReply = reply;
          _statusLabel = 'Ready';
          _isLoading = false;
        });
        if (tasksChanged) {
          await _fetchTasks();
        }
        await _speak(reply);
      } else {
        final err = _extractErrorMessage(response.body, response.statusCode);
        _setReply(err);
        await _speak(err);
      }
    } catch (_) {
      const msg = 'Unable to complete confirmation request right now.';
      _setReply(msg);
      await _speak(msg);
    }
  }

  Future<void> _pickAndUploadDocument() async {
    await HapticFeedback.lightImpact();
    await _stopSpeaking();

    try {
      final PlatformFile? picked = await FilePicker.pickFile(
        type: FileType.any,
      );
      if (picked == null) return;

      final Uint8List bytes = await picked.readAsBytes();
      if (bytes.isEmpty) {
        const msg = 'The selected file was empty.';
        _setReply(msg);
        await _speak(msg);
        return;
      }

      if (!mounted) return;
      setState(() {
        _isLoading = true;
        _statusLabel = 'Reading document...';
      });

      final response = await _runServerRequest((Duration timeout) async {
        final request = http.MultipartRequest(
          'POST',
          Uri.parse('$_backendUrl/document'),
        );
        request.files.add(
          http.MultipartFile.fromBytes(
            'file',
            bytes,
            filename: picked.name,
          ),
        );
        final streamed = await request.send().timeout(timeout);
        return http.Response.fromStream(streamed);
      });

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final summary =
            (data['summary'] ?? data['reply'] ?? 'Document loaded.').toString();
        final docName = (data['document_name'] ?? picked.name).toString();
        if (!mounted) return;
        setState(() {
          _backendConnected = true;
          _activeDocName = docName;
          _latestReply = summary;
          _statusLabel = 'Ready';
          _isLoading = false;
        });
        await _speak(summary);
      } else {
        final err = _extractErrorMessage(response.body, response.statusCode);
        _setReply(err);
        await _speak(err);
      }
    } catch (_) {
      const msg =
          'Unable to read that document. Please check that the server is reachable.';
      _setReply(msg);
      await _speak(msg);
    }
  }

  Future<void> _clearDocument() async {
    await HapticFeedback.mediumImpact();
    await _stopSpeaking();

    try {
      final response = await _runServerRequest(
        (Duration timeout) =>
            http.delete(Uri.parse('$_backendUrl/document')).timeout(timeout),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final reply = (data['reply'] ?? 'Active document cleared.').toString();
        if (!mounted) return;
        setState(() {
          _activeDocName = null;
          _latestReply = reply;
          _statusLabel = 'Ready';
        });
        await _speak(reply);
      }
    } catch (_) {
      const msg = 'Unable to clear the active document.';
      _setReply(msg);
      await _speak(msg);
    }
  }

  Future<void> _captureAndAnalyzeVision(String mode) async {
    await HapticFeedback.lightImpact();
    await _stopSpeaking();

    try {
      final XFile? image = await _imagePicker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
      );
      if (image == null) return;

      final Uint8List bytes = await image.readAsBytes();
      if (bytes.isEmpty) {
        const msg = 'The selected image was empty.';
        _setReply(msg);
        await _speak(msg);
        return;
      }

      var attemptedOfflineOcr = false;
      if (mode == 'ocr' && !kIsWeb) {
        attemptedOfflineOcr = true;
        if (!mounted) return;
        setState(() {
          _isLoading = true;
          _statusLabel = 'Reading text offline...';
        });

        try {
          final ocrResult = await recognizeTextOffline(image.path, bytes);
          if (ocrResult != null && ocrResult.text.isNotEmpty) {
            final hint = ocrResult.framingHint;
            final displayText =
                hint == null ? ocrResult.text : '$hint\n\n${ocrResult.text}';
            final spokenText =
                hint == null ? ocrResult.text : '$hint ${ocrResult.text}';
            _setReply(displayText);
            await _speak(spokenText);
            return;
          }
        } catch (_) {
          // Fall back to /vision if offline ML Kit fails unexpectedly.
        }
      }

      if (!mounted) return;
      setState(() {
        _isLoading = true;
        _statusLabel =
            mode == 'scene' ? 'Describing scene...' : 'Reading text...';
      });

      try {
        final response = await _runServerRequest((Duration timeout) async {
          final request = http.MultipartRequest(
            'POST',
            Uri.parse('$_backendUrl/vision'),
          );
          request.fields['mode'] = mode;
          request.files.add(
            http.MultipartFile.fromBytes(
              'file',
              bytes,
              filename: image.name.isEmpty ? 'capture.jpg' : image.name,
            ),
          );
          final streamed = await request.send().timeout(timeout);
          return http.Response.fromStream(streamed);
        });

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final reply = (data['reply'] ?? 'Done.').toString();
          if (!mounted) return;
          setState(() {
            _backendConnected = true;
            _latestReply = reply;
            _statusLabel = 'Ready';
            _isLoading = false;
          });
          await _speak(reply);
        } else {
          final err = _extractErrorMessage(response.body, response.statusCode);
          _setReply(err);
          await _speak(err);
        }
      } catch (_) {
        final msg = attemptedOfflineOcr
            ? 'No readable text was found offline, and the Glide server is unreachable.'
            : 'Unable to analyze that image. Please check that the server is reachable.';
        _setReply(msg);
        await _speak(msg);
      }
    } catch (_) {
      const msg = 'Unable to open image picker or read the selected image.';
      _setReply(msg);
      await _speak(msg);
    }
  }

  void _openServerSettingsDialog() {
    unawaited(HapticFeedback.lightImpact());
    unawaited(_stopSpeaking());

    final controller = TextEditingController(text: _backendUrl);
    unawaited(
      showDialog<void>(
        context: context,
        builder: (BuildContext dialogContext) {
          return AlertDialog(
            backgroundColor: _GlideColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: const BorderSide(color: _GlideColors.border),
            ),
            title: Semantics(
              header: true,
              child: const Text(
                'Backend Server URL',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: _GlideColors.textPrimary,
                ),
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text(
                  'Enter your local or Render HTTPS backend URL.',
                  style: TextStyle(
                    fontSize: 14,
                    color: _GlideColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                Semantics(
                  textField: true,
                  label: 'Backend server URL',
                  child: TextField(
                    controller: controller,
                    keyboardType: TextInputType.url,
                    style: const TextStyle(
                      fontSize: 15,
                      color: _GlideColors.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: 'https://your-service.onrender.com',
                      hintStyle: const TextStyle(
                        color: _GlideColors.textSecondary,
                      ),
                      filled: true,
                      fillColor: _GlideColors.bg,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: _GlideColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                          color: _GlideColors.accent,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            actions: <Widget>[
              Semantics(
                button: true,
                label: 'Reset server URL to default',
                child: TextButton(
                  onPressed: () {
                    controller.text = _resolveInitialBackendUrl();
                  },
                  child: const Text('Reset Default'),
                ),
              ),
              Semantics(
                button: true,
                label: 'Cancel server settings',
                child: TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
              ),
              Semantics(
                button: true,
                label: 'Save server URL',
                child: FilledButton(
                  onPressed: () {
                    final cleaned = controller.text
                        .trim()
                        .replaceAll(RegExp(r'/+$'), '');
                    final uri = Uri.tryParse(cleaned);
                    if (uri == null ||
                        !(uri.isScheme('http') || uri.isScheme('https')) ||
                        uri.host.isEmpty) {
                      unawaited(
                        _speak(
                          'Please enter a valid http or https server URL.',
                        ),
                      );
                      return;
                    }
                    setState(() {
                      _backendUrl = cleaned;
                      _serverWoken = false;
                      _backendConnected = false;
                    });
                    Navigator.of(dialogContext).pop();
                    unawaited(_speak('Server URL updated. Checking connection.'));
                    unawaited(_loadInitialState());
                  },
                  child: const Text('Save'),
                ),
              ),
            ],
          );
        },
      ).whenComplete(controller.dispose),
    );
  }

  void _openCodeHelpSheet() {
    unawaited(HapticFeedback.lightImpact());
    unawaited(_stopSpeaking());
    if (!mounted) return;

    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: _GlideColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (BuildContext sheetContext) {
          return _CodeHelpSheet(
            backendUrl: _backendUrl,
            activeDocName: _activeDocName,
            speech: _speech,
            runServerRequest: _runServerRequest,
            onEnsureSpeechInitialized: _ensureSpeechInitialized,
            onSpeak: _speak,
            onStopSpeaking: _stopSpeaking,
            extractErrorMessage: _extractErrorMessage,
          );
        },
      ),
    );
  }

  Future<void> _onTapToTalk() async {
    await HapticFeedback.heavyImpact();
    // Instant TTS barge-in whenever the user taps the talk button.
    await _stopSpeaking();

    if (_isLoading) {
      return;
    }

    if (_isListening) {
      await _speech.stop();
      final pending = _recognizedWords.trim();
      if (!mounted) return;
      setState(() {
        _isListening = false;
        _statusLabel = 'Ready';
      });
      if (pending.isNotEmpty && !_hasSubmittedUtterance) {
        _hasSubmittedUtterance = true;
        await _sendAssistQuery(pending);
      }
      return;
    }

    final available = await _ensureSpeechInitialized();
    if (!available) {
      const msg =
          'Microphone speech recognition is unavailable or permission was denied. You can type your request below.';
      _setReply(msg);
      await _speak(msg);
      return;
    }

    setState(() {
      _recognizedWords = '';
      _hasSubmittedUtterance = false;
      _isListening = true;
      _statusLabel = 'Listening...';
    });

    await _speech.listen(
      onResult: _handleSpeechResult,
      listenOptions: stt.SpeechListenOptions(
        listenMode: stt.ListenMode.dictation,
        partialResults: true,
        cancelOnError: true,
        listenFor: const Duration(seconds: 30),
        pauseFor: const Duration(seconds: 3),
      ),
    );
  }

  void _handleSpeechResult(SpeechRecognitionResult result) {
    if (!mounted) return;
    setState(() {
      _recognizedWords = result.recognizedWords;
    });

    if (result.finalResult &&
        !_hasSubmittedUtterance &&
        result.recognizedWords.trim().isNotEmpty) {
      _hasSubmittedUtterance = true;
      setState(() {
        _isListening = false;
      });
      unawaited(_speech.stop());
      unawaited(_sendAssistQuery(result.recognizedWords));
    }
  }

  void _handleSpeechStatus(String status) {
    if (!mounted) return;
    if ((status == stt.SpeechToText.doneStatus ||
            status == stt.SpeechToText.notListeningStatus) &&
        _isListening) {
      final pending = _recognizedWords.trim();
      setState(() {
        _isListening = false;
        _statusLabel = 'Ready';
      });
      if (pending.isNotEmpty && !_hasSubmittedUtterance) {
        _hasSubmittedUtterance = true;
        unawaited(_sendAssistQuery(pending));
      }
    }
  }

  Future<void> _submitTypedPrompt() async {
    final text = _textController.text.trim();
    if (text.isEmpty || _isLoading) return;
    await HapticFeedback.selectionClick();
    await _stopSpeaking();
    _textController.clear();
    await _sendAssistQuery(text);
  }

  @override
  Widget build(BuildContext context) {
    final isAudioActive = _isSpeaking || _isListening;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          unawaited(_handleUniversalStop());
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            centerTitle: false,
            titleSpacing: 20,
            title: Semantics(
              header: true,
              label: _backendConnected
                  ? 'Glide AI, backend connected'
                  : 'Glide AI, backend offline',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: _GlideColors.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.graphic_eq,
                      color: _GlideColors.accent,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'Glide AI',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(width: 10),
                  ExcludeSemantics(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: (_backendConnected
                                ? _GlideColors.success
                                : _GlideColors.warning)
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _backendConnected
                                  ? _GlideColors.success
                                  : _GlideColors.warning,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _backendConnected ? 'Online' : 'Offline',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _backendConnected
                                  ? _GlideColors.success
                                  : _GlideColors.warning,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              Semantics(
                button: true,
                label: 'Server settings',
                hint: 'Change backend server URL for local or Render hosting',
                child: IconButton(
                  onPressed: _openServerSettingsDialog,
                  tooltip: 'Server Settings',
                  icon: const Icon(
                    Icons.settings_outlined,
                    color: _GlideColors.textSecondary,
                    size: 21,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 14, top: 8, bottom: 8),
                child: Semantics(
                  button: true,
                  label: 'Stop Speaking',
                  hint: 'Stops Glide voice playback immediately, or press Escape',
                  child: FilledButton.icon(
                    onPressed: () {
                      unawaited(_handleUniversalStop());
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: isAudioActive
                          ? _GlideColors.danger
                          : _GlideColors.surfaceRaised,
                      foregroundColor: _GlideColors.textPrimary,
                      side: BorderSide(
                        color: isAudioActive
                            ? _GlideColors.danger
                            : _GlideColors.border,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    icon: const Icon(Icons.stop_rounded, size: 18),
                    label: const Text(
                      'Stop Speaking',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(1),
              child: Divider(
                height: 1,
                thickness: 1,
                color: _GlideColors.borderSubtle,
              ),
            ),
          ),
          body: SafeArea(
            child: Column(
              children: <Widget>[
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 640),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _buildReplyCard(),
                            if (_activeDocName != null) ...<Widget>[
                              const SizedBox(height: 12),
                              _buildActiveDocumentBanner(),
                            ],
                            const SizedBox(height: 16),
                            _buildActionButtonsGrid(),
                            if (_requiresConfirmation &&
                                _pendingDescription != null) ...<Widget>[
                              const SizedBox(height: 16),
                              _buildConfirmationBanner(),
                            ],
                            const SizedBox(height: 20),
                            _buildTaskHeader(),
                            const SizedBox(height: 8),
                            _buildTaskList(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _buildBottomDock(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReplyCard() {
    final borderColor = _isListening
        ? _GlideColors.warning
        : (_isSpeaking ? _GlideColors.accent : _GlideColors.border);
    final statusColor = _isListening
        ? _GlideColors.warning
        : (_isSpeaking ? _GlideColors.accent : _GlideColors.textSecondary);
    final statusText = _isSpeaking ? 'Speaking' : _statusLabel;

    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Glide latest spoken reply',
      value: '$_statusLabel. $_latestReply',
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: _GlideColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: borderColor,
            width: (_isListening || _isSpeaking) ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: statusColor,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  statusText,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
                if (_isLoading) ...<Widget>[
                  const SizedBox(width: 10),
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _GlideColors.accent,
                    ),
                  ),
                ],
                const Spacer(),
                if (kIsWeb)
                  const Text(
                    'Esc to stop',
                    style: TextStyle(
                      fontSize: 12,
                      color: _GlideColors.textSecondary,
                    ),
                  ),
              ],
            ),
            if (_isListening && _recognizedWords.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                '"$_recognizedWords"',
                style: const TextStyle(
                  fontSize: 15,
                  fontStyle: FontStyle.italic,
                  color: Color(0xFFFDE68A),
                ),
              ),
            ],
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: SingleChildScrollView(
                child: Text(
                  _latestReply,
                  style: const TextStyle(
                    fontSize: 18,
                    height: 1.5,
                    fontWeight: FontWeight.w400,
                    color: _GlideColors.textPrimary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveDocumentBanner() {
    final docName = _activeDocName ?? '';
    return Semantics(
      container: true,
      label: 'Active document: $docName',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: _GlideColors.surfaceRaised,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _GlideColors.accent.withValues(alpha: 0.4),
          ),
        ),
        child: Row(
          children: <Widget>[
            const Icon(
              Icons.description_outlined,
              color: _GlideColors.accent,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                docName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: _GlideColors.textPrimary,
                ),
              ),
            ),
            Semantics(
              button: true,
              label: 'Close active document $docName',
              hint: 'Clears the active document context',
              child: IconButton(
                onPressed: _isLoading ? null : _clearDocument,
                tooltip: 'Close document',
                icon: const Icon(
                  Icons.close,
                  size: 18,
                  color: _GlideColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButtonsGrid() {
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _ActionTileButton(
                label: 'Read Doc',
                subtitle: 'PDF & files',
                semanticHint:
                    'Pick a PDF, Word, or text document for Glide to summarize',
                icon: Icons.upload_file_outlined,
                accentColor: _GlideColors.accent,
                onPressed: _isLoading ? null : _pickAndUploadDocument,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _ActionTileButton(
                label: 'Scene',
                subtitle: 'Describe view',
                semanticHint:
                    'Capture or pick a photo for a blind-friendly scene description',
                icon: Icons.camera_alt_outlined,
                accentColor: _GlideColors.success,
                onPressed:
                    _isLoading ? null : () => _captureAndAnalyzeVision('scene'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: _ActionTileButton(
                label: 'Read Text',
                subtitle: kIsWeb ? 'Cloud OCR' : 'Offline OCR',
                semanticHint:
                    'Capture or pick a photo to read visible text aloud',
                icon: Icons.document_scanner_outlined,
                accentColor: _GlideColors.warning,
                onPressed:
                    _isLoading ? null : () => _captureAndAnalyzeVision('ocr'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _ActionTileButton(
                label: 'Code Help',
                subtitle: 'Debug copilot',
                semanticHint:
                    'Open Coding Copilot to debug pasted code or the loaded document',
                icon: Icons.code_rounded,
                accentColor: _GlideColors.violet,
                onPressed: _isLoading ? null : _openCodeHelpSheet,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildConfirmationBanner() {
    final description = _pendingDescription ?? 'Pending destructive action';
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Confirmation required: $description',
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF21180B),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _GlideColors.warning, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(
                  Icons.warning_amber_rounded,
                  color: _GlideColors.warning,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    description,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFFEF3C7),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: Semantics(
                    button: true,
                    label: 'Confirm action',
                    hint: 'Executes: $description',
                    child: SizedBox(
                      height: 46,
                      child: FilledButton(
                        onPressed: _isLoading
                            ? null
                            : () => _resolvePendingAction('confirm'),
                        style: FilledButton.styleFrom(
                          backgroundColor: _GlideColors.danger,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text(
                          'Confirm',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    button: true,
                    label: 'Cancel action',
                    hint: 'Cancels the pending deletion safely',
                    child: SizedBox(
                      height: 46,
                      child: OutlinedButton(
                        onPressed: _isLoading
                            ? null
                            : () => _resolvePendingAction('cancel'),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: _GlideColors.surface,
                          foregroundColor: _GlideColors.textPrimary,
                          side: const BorderSide(color: _GlideColors.border),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTaskHeader() {
    return Row(
      children: <Widget>[
        Semantics(
          header: true,
          child: Row(
            children: <Widget>[
              const Text(
                'Tasks',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: _GlideColors.textPrimary,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: _GlideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${_tasks.length}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _GlideColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const Spacer(),
        Semantics(
          button: true,
          label: 'Refresh tasks',
          child: IconButton(
            onPressed: _fetchTasks,
            tooltip: 'Refresh tasks',
            icon: const Icon(
              Icons.refresh_rounded,
              size: 20,
              color: _GlideColors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTaskList() {
    if (_tasks.isEmpty) {
      return Semantics(
        label: 'No tasks yet. Ask Glide to add a task.',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          decoration: BoxDecoration(
            color: _GlideColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _GlideColors.borderSubtle),
          ),
          child: const Text(
            'No tasks yet. Ask Glide to add a reminder or task.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: _GlideColors.textSecondary,
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: _GlideColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _GlideColors.border),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: _tasks.length,
        separatorBuilder: (_, _) => const Divider(
          height: 1,
          thickness: 1,
          color: _GlideColors.borderSubtle,
        ),
        itemBuilder: (BuildContext context, int index) {
          final task = _tasks[index];
          return Row(
            children: <Widget>[
              Expanded(
                child: Semantics(
                  button: true,
                  toggled: task.completed,
                  label:
                      'Task ${task.title}, ${task.completed ? "completed" : "pending"}',
                  hint: 'Tap to toggle completion status',
                  child: InkWell(
                    borderRadius: BorderRadius.horizontal(
                      left: Radius.circular(index == 0 ? 16 : 0),
                    ),
                    onTap: () => _toggleTask(task),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            task.completed
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            color: task.completed
                                ? _GlideColors.success
                                : _GlideColors.textSecondary,
                            size: 22,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              task.title,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: task.completed
                                    ? _GlideColors.textSecondary
                                    : _GlideColors.textPrimary,
                                decoration: task.completed
                                    ? TextDecoration.lineThrough
                                    : TextDecoration.none,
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
                  onPressed: _isLoading ? null : () => _requestDeleteTask(task),
                  tooltip: 'Delete task',
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    color: _GlideColors.textSecondary,
                    size: 20,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBottomDock() {
    final bgColor =
        _isListening ? _GlideColors.warning : _GlideColors.accent;
    final label = _isListening ? 'Listening... Tap to Send' : 'Tap to Talk';

    return Container(
      decoration: const BoxDecoration(
        color: _GlideColors.dockBg,
        border: Border(
          top: BorderSide(color: _GlideColors.borderSubtle),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Semantics(
                textField: true,
                label: 'Type a request for Glide',
                child: TextField(
                  controller: _textController,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _submitTypedPrompt(),
                  style: const TextStyle(
                    fontSize: 15,
                    color: _GlideColors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Ask or type a command...',
                    hintStyle: const TextStyle(
                      color: _GlideColors.textSecondary,
                    ),
                    filled: true,
                    fillColor: _GlideColors.surface,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: _GlideColors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(
                        color: _GlideColors.accent,
                        width: 1.5,
                      ),
                    ),
                    suffixIcon: Semantics(
                      button: true,
                      label: 'Send typed message',
                      child: IconButton(
                        onPressed: _isLoading ? null : _submitTypedPrompt,
                        tooltip: 'Send',
                        icon: const Icon(
                          Icons.arrow_upward_rounded,
                          color: _GlideColors.accent,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Semantics(
                button: true,
                label: label,
                hint: _isListening
                    ? 'Stops listening and sends your spoken request to Glide'
                    : 'Stops Glide speaking and starts voice input',
                child: SizedBox(
                  height: 62,
                  child: ElevatedButton.icon(
                    onPressed: _onTapToTalk,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: bgColor,
                      foregroundColor: _GlideColors.accentDarkText,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      elevation: 0,
                    ),
                    icon: Icon(
                      _isListening ? Icons.mic_rounded : Icons.mic_none_rounded,
                      size: 26,
                    ),
                    label: Text(
                      label,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionTileButton extends StatelessWidget {
  const _ActionTileButton({
    required this.label,
    required this.subtitle,
    required this.semanticHint,
    required this.icon,
    required this.accentColor,
    required this.onPressed,
  });

  final String label;
  final String subtitle;
  final String semanticHint;
  final IconData icon;
  final Color accentColor;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      hint: semanticHint,
      child: Material(
        color: _GlideColors.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _GlideColors.border),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: accentColor, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: _GlideColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: _GlideColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CodeHelpSheet extends StatefulWidget {
  const _CodeHelpSheet({
    required this.backendUrl,
    required this.activeDocName,
    required this.speech,
    required this.runServerRequest,
    required this.onEnsureSpeechInitialized,
    required this.onSpeak,
    required this.onStopSpeaking,
    required this.extractErrorMessage,
  });

  final String backendUrl;
  final String? activeDocName;
  final stt.SpeechToText speech;
  final Future<T> Function<T>(Future<T> Function(Duration timeout) action)
      runServerRequest;
  final Future<bool> Function() onEnsureSpeechInitialized;
  final Future<void> Function(String text) onSpeak;
  final Future<void> Function() onStopSpeaking;
  final String Function(String body, int statusCode) extractErrorMessage;

  @override
  State<_CodeHelpSheet> createState() => _CodeHelpSheetState();
}

class _CodeHelpSheetState extends State<_CodeHelpSheet> {
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _questionController = TextEditingController();

  bool _isAnalyzing = false;
  bool _isDictating = false;
  String _spokenSummary = '';
  String _codeFix = '';

  @override
  void dispose() {
    if (_isDictating) {
      unawaited(widget.speech.cancel());
    }
    _codeController.dispose();
    _questionController.dispose();
    super.dispose();
  }

  Future<void> _stopModalAudioAndMic() async {
    await widget.onStopSpeaking();
    if (_isDictating) {
      try {
        await widget.speech.cancel();
      } catch (_) {
        // Ignore if speech plugin is unavailable.
      }
      if (!mounted) return;
      setState(() {
        _isDictating = false;
      });
    }
  }

  Future<void> _toggleDictation() async {
    await HapticFeedback.mediumImpact();
    await widget.onStopSpeaking();

    if (_isDictating) {
      await widget.speech.stop();
      if (!mounted) return;
      setState(() {
        _isDictating = false;
      });
      return;
    }

    final available = await widget.onEnsureSpeechInitialized();
    if (!available) {
      const msg =
          'Microphone speech recognition is unavailable. Please type your debugging question.';
      if (!mounted) return;
      setState(() {
        _spokenSummary = msg;
      });
      await widget.onSpeak(msg);
      return;
    }

    setState(() {
      _isDictating = true;
    });

    await widget.speech.listen(
      onResult: (SpeechRecognitionResult result) {
        if (!mounted) return;
        setState(() {
          _questionController.text = result.recognizedWords;
          _questionController.selection = TextSelection.fromPosition(
            TextPosition(offset: _questionController.text.length),
          );
          if (result.finalResult) {
            _isDictating = false;
          }
        });
      },
      listenOptions: stt.SpeechListenOptions(
        listenMode: stt.ListenMode.dictation,
        partialResults: true,
        cancelOnError: true,
        listenFor: const Duration(seconds: 30),
        pauseFor: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _analyzeCode() async {
    await HapticFeedback.mediumImpact();
    await _stopModalAudioAndMic();

    final question = _questionController.text.trim();
    if (question.isEmpty) {
      const msg = 'Please enter or dictate a debugging question first.';
      setState(() {
        _spokenSummary = msg;
      });
      await widget.onSpeak(msg);
      return;
    }

    final code = _codeController.text.trim();
    setState(() {
      _isAnalyzing = true;
    });

    try {
      final response = await widget.runServerRequest(
        (Duration timeout) => http
            .post(
              Uri.parse('${widget.backendUrl}/code-help'),
              headers: <String, String>{'Content-Type': 'application/json'},
              body: jsonEncode(<String, dynamic>{
                'question': question,
                'code': code.isEmpty ? null : code,
              }),
            )
            .timeout(timeout),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final summary =
            (data['spoken_summary'] ?? data['reply'] ?? '').toString();
        final fix = (data['code_fix'] ?? '').toString();
        if (!mounted) return;
        setState(() {
          _spokenSummary = summary;
          _codeFix = fix;
          _isAnalyzing = false;
        });
        await widget.onSpeak(summary);
      } else {
        final err = widget.extractErrorMessage(
          response.body,
          response.statusCode,
        );
        if (!mounted) return;
        setState(() {
          _spokenSummary = err;
          _codeFix = '';
          _isAnalyzing = false;
        });
        await widget.onSpeak(err);
      }
    } catch (_) {
      const msg =
          'Could not reach Coding Copilot. Make sure the Glide backend is running.';
      if (!mounted) return;
      setState(() {
        _spokenSummary = msg;
        _isAnalyzing = false;
      });
      await widget.onSpeak(msg);
    }
  }

  Future<void> _copyFix() async {
    if (_codeFix.trim().isEmpty) return;
    await HapticFeedback.mediumImpact();
    await Clipboard.setData(ClipboardData(text: _codeFix));
    await widget.onSpeak('Code fix copied.');
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.9;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          unawaited(_stopModalAudioAndMic());
        },
      },
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottomInset),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 640),
            child: SingleChildScrollView(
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
                        color: _GlideColors.border,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Semantics(
                        header: true,
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: _GlideColors.violet
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.code_rounded,
                                color: _GlideColors.violet,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 10),
                            const Text(
                              'Coding Copilot',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                                color: _GlideColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: 'Close Coding Copilot',
                        child: IconButton(
                          onPressed: () {
                            unawaited(_stopModalAudioAndMic());
                            Navigator.of(context).pop();
                          },
                          tooltip: 'Close',
                          icon: const Icon(
                            Icons.close,
                            color: _GlideColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (widget.activeDocName != null) ...<Widget>[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: _GlideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _GlideColors.accent.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        'Active file loaded: ${widget.activeDocName} (used automatically if code box is blank)',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: _GlideColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Semantics(
                    textField: true,
                    label: 'Code snippet input',
                    child: TextField(
                      controller: _codeController,
                      minLines: 4,
                      maxLines: 7,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                        color: _GlideColors.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText:
                            'Paste code here, or leave blank to use active document...',
                        hintStyle: const TextStyle(
                          color: _GlideColors.textSecondary,
                        ),
                        filled: true,
                        fillColor: _GlideColors.bg,
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: _GlideColors.border,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: _GlideColors.violet,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Semantics(
                          textField: true,
                          label: 'Debugging question',
                          child: TextField(
                            controller: _questionController,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _analyzeCode(),
                            style: const TextStyle(
                              fontSize: 15,
                              color: _GlideColors.textPrimary,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Ask a debugging question...',
                              hintStyle: const TextStyle(
                                color: _GlideColors.textSecondary,
                              ),
                              filled: true,
                              fillColor: _GlideColors.bg,
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: _GlideColors.border,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: _GlideColors.accent,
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
                        label: _isDictating
                            ? 'Stop dictating question'
                            : 'Dictate debugging question',
                        child: SizedBox(
                          height: 48,
                          width: 48,
                          child: FilledButton(
                            onPressed: _isAnalyzing ? null : _toggleDictation,
                            style: FilledButton.styleFrom(
                              backgroundColor: _isDictating
                                  ? _GlideColors.warning
                                  : _GlideColors.surfaceRaised,
                              foregroundColor: _isDictating
                                  ? _GlideColors.accentDarkText
                                  : _GlideColors.violet,
                              side: BorderSide(
                                color: _isDictating
                                    ? _GlideColors.warning
                                    : _GlideColors.border,
                              ),
                              padding: EdgeInsets.zero,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Icon(
                              _isDictating
                                  ? Icons.mic_rounded
                                  : Icons.mic_none_rounded,
                              size: 22,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Semantics(
                    button: true,
                    label: 'Analyze Code',
                    hint: 'Sends your code and question to Glide Coding Copilot',
                    child: SizedBox(
                      height: 50,
                      child: ElevatedButton.icon(
                        onPressed: _isAnalyzing ? null : _analyzeCode,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _GlideColors.accent,
                          foregroundColor: _GlideColors.accentDarkText,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: _isAnalyzing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: _GlideColors.accentDarkText,
                                ),
                              )
                            : const Icon(Icons.auto_fix_high_rounded, size: 20),
                        label: Text(
                          _isAnalyzing ? 'Analyzing...' : 'Analyze Code',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_spokenSummary.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 14),
                    Semantics(
                      container: true,
                      liveRegion: true,
                      label: 'Coding Copilot spoken summary',
                      value: _spokenSummary,
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: _GlideColors.bg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _GlideColors.accent.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Text(
                          _spokenSummary,
                          style: const TextStyle(
                            fontSize: 15,
                            height: 1.5,
                            color: _GlideColors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (_codeFix.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        const Text(
                          'Suggested Code Fix',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: _GlideColors.textSecondary,
                          ),
                        ),
                        Semantics(
                          button: true,
                          label: 'Copy Fix',
                          hint: 'Copies the suggested code fix to clipboard',
                          child: FilledButton.icon(
                            onPressed: _copyFix,
                            style: FilledButton.styleFrom(
                              backgroundColor: _GlideColors.success,
                              foregroundColor: const Color(0xFF031A11),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            label: const Text(
                              'Copy Fix',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _GlideColors.bg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _GlideColors.border),
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SelectableText(
                          _codeFix,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13,
                            height: 1.45,
                            color: Color(0xFF86EFAC),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
