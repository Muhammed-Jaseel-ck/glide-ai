import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:mobile/main.dart';
import 'package:mobile/models/glide_models.dart';
import 'package:mobile/services/glide_api_client.dart';

http.Client _buildMockClient({
  List<Map<String, dynamic>>? initialTasks,
}) {
  final tasks = List<Map<String, dynamic>>.from(initialTasks ?? <Map<String, dynamic>>[]);
  var nextId = tasks.length + 1;
  String? pendingDesc;
  List<int> pendingIds = <int>[];

  return MockClient((http.Request request) async {
    final path = request.url.path;

    if (request.method == 'GET' && path == '/health') {
      return http.Response(
        jsonEncode(<String, dynamic>{
          'status': 'ok',
          'app_name': 'Glide AI',
          'active_document': null,
          'pending_confirmation': pendingDesc != null,
          'pending_description': pendingDesc,
          'ai_configured': <String, bool>{'groq': true, 'gemini': true},
        }),
        200,
        headers: const <String, String>{'content-type': 'application/json'},
      );
    }

    if (request.method == 'GET' && path == '/tasks') {
      return http.Response(
        jsonEncode(<String, dynamic>{'tasks': tasks}),
        200,
        headers: const <String, String>{'content-type': 'application/json'},
      );
    }

    if (request.method == 'POST' && path == '/tasks') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final created = <String, dynamic>{
        'id': nextId++,
        'title': body['title'].toString(),
        'completed': false,
      };
      tasks.insert(0, created);
      return http.Response(
        jsonEncode(<String, dynamic>{
          'task': created,
          'reply': 'Added task ${created['title']}.',
        }),
        201,
        headers: const <String, String>{'content-type': 'application/json'},
      );
    }

    final toggleMatch = RegExp(r'^/tasks/(\d+)/toggle$').firstMatch(path);
    if (request.method == 'POST' && toggleMatch != null) {
      final id = int.parse(toggleMatch.group(1)!);
      final idx = tasks.indexWhere((Map<String, dynamic> t) => t['id'] == id);
      if (idx == -1) return http.Response('{"detail":"Not found"}', 404);
      final updated = Map<String, dynamic>.from(tasks[idx]);
      updated['completed'] = !(updated['completed'] == true);
      tasks[idx] = updated;
      return http.Response(
        jsonEncode(<String, dynamic>{
          'task': updated,
          'reply':
              'Marked ${updated['title']} as ${updated['completed'] == true ? "completed" : "active"}.',
        }),
        200,
        headers: const <String, String>{'content-type': 'application/json'},
      );
    }

    final deleteReqMatch =
        RegExp(r'^/tasks/(\d+)/request-delete$').firstMatch(path);
    if (request.method == 'POST' && deleteReqMatch != null) {
      final id = int.parse(deleteReqMatch.group(1)!);
      final task = tasks.firstWhere((Map<String, dynamic> t) => t['id'] == id);
      pendingIds = <int>[id];
      pendingDesc = 'Delete task: ${task['title']}';
      return http.Response(
        jsonEncode(<String, dynamic>{
          'reply': 'Are you sure you want to delete ${task['title']}?',
          'requires_confirmation': true,
          'pending_description': pendingDesc,
        }),
        200,
        headers: const <String, String>{'content-type': 'application/json'},
      );
    }

    if (request.method == 'POST' && path == '/confirm') {
      tasks.removeWhere((Map<String, dynamic> t) => pendingIds.contains(t['id']));
      pendingIds = <int>[];
      pendingDesc = null;
      return http.Response(
        jsonEncode(<String, dynamic>{
          'reply': 'Deleted task.',
          'requires_confirmation': false,
          'action_executed': true,
          'tasks_changed': true,
        }),
        200,
        headers: const <String, String>{'content-type': 'application/json'},
      );
    }

    if (request.method == 'POST' && path == '/cancel') {
      pendingIds = <int>[];
      pendingDesc = null;
      return http.Response(
        jsonEncode(<String, dynamic>{
          'reply': 'Action cancelled.',
          'requires_confirmation': false,
          'action_executed': false,
          'tasks_changed': false,
        }),
        200,
        headers: const <String, String>{'content-type': 'application/json'},
      );
    }

    if (request.method == 'POST' && path == '/code-help') {
      return http.Response(
        jsonEncode(<String, dynamic>{
          'spoken_summary':
              'Scope or File: main.dart. Function: build. Issue: Missing null check on user. Fix: Guard with a null check before accessing name.',
          'code_fix': 'if (user != null) { print(user.name); }',
          'provider': 'groq:openai/gpt-oss-20b',
        }),
        200,
        headers: const <String, String>{'content-type': 'application/json'},
      );
    }

    return http.Response('{"detail":"Not found"}', 404);
  });
}

void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('accessible_flutter_tts'),
      (MethodCall call) async {
        if (call.method == 'speak') {
          throw PlatformException(code: 'TEST_SILENT', message: 'Muted in test');
        }
        return 1;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('accessible_flutter_tts'),
      null,
    );
  });

  testWidgets(
      'Glide AI controls, Server Settings dialog, and Code Help modal render cleanly',
      (WidgetTester tester) async {
    await tester.pumpWidget(GlideApp(httpClient: _buildMockClient()));
    await tester.pumpAndSettle();

    expect(find.text('Glide AI'), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    expect(find.text('Stop Speaking'), findsOneWidget);
    expect(find.text('Read Doc'), findsOneWidget);
    expect(find.text('Scene'), findsOneWidget);
    expect(find.text('Read Text'), findsOneWidget);
    expect(find.text('Code Help'), findsOneWidget);
    expect(find.text('Tap to Talk'), findsOneWidget);
    expect(find.byIcon(Icons.mic_none_rounded), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    // Open Server Settings dialog
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Backend Server URL'), findsOneWidget);
    expect(find.text('Test Connection'), findsOneWidget);
    expect(find.text('Groq Ready'), findsOneWidget);
    expect(find.text('Gemini Ready'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Open Code Help sheet and analyze code
    await tester.tap(find.text('Code Help'));
    await tester.pumpAndSettle();
    expect(find.text('Coding Copilot'), findsOneWidget);
    expect(find.text('Analyze Code'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Ask what is wrong or how to fix it…'),
      'Why does this throw null error?',
    );
    await tester.tap(find.text('Analyze Code'));
    await tester.pumpAndSettle();
    expect(find.text('SCOPE'), findsOneWidget);
    expect(find.text('ISSUE'), findsOneWidget);
    expect(find.text('Copy Fix'), findsOneWidget);
  });

  testWidgets('Tasks quick add, filter, toggle, and guarded delete work end to end',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(GlideApp(httpClient: _buildMockClient()));
    await tester.pumpAndSettle();

    // Desktop 2-column layout shows Recent Activity card inline
    expect(find.text('Recent Activity'), findsOneWidget);

    // Quick add task directly
    await tester.enterText(
      find.widgetWithText(TextField, 'Add a task directly…'),
      'Ship polished UI',
    );
    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Ship polished UI'), findsOneWidget);

    // Toggle task completed
    await tester.tap(find.text('Ship polished UI'));
    await tester.pumpAndSettle();
    expect(find.text('Done (1)'), findsOneWidget);
    expect(find.text('Clear done'), findsOneWidget);

    // Filter Active -> empty state
    await tester.tap(find.text('Active (0)'));
    await tester.pumpAndSettle();
    expect(
      find.text('All caught up! No active tasks remaining.'),
      findsOneWidget,
    );

    // Filter Done -> task visible -> request delete -> confirm
    await tester.tap(find.text('Done (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await tester.pumpAndSettle();
    expect(find.text('CONFIRMATION REQUIRED'), findsOneWidget);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(find.text('Ship polished UI'), findsNothing);
  });

  test('StructuredCodeSummary parses 4-part diagnosis cleanly', () {
    final parsed = StructuredCodeSummary.tryParse(
      'Scope or File: app.py. Function: main. Issue: KeyError on missing id. Fix: Use dict.get with a default.',
    );
    expect(parsed, isNotNull);
    expect(parsed!.scope, 'app.py.');
    expect(parsed.functionName, 'main.');
    expect(parsed.issue, 'KeyError on missing id.');
    expect(parsed.fix, 'Use dict.get with a default.');
  });

  test('GlideApiClient createTask and analyzeCode parse mock responses', () async {
    final api = GlideApiClient(
      baseUrl: 'http://127.0.0.1:8000',
      httpClient: _buildMockClient(),
    );
    final created = await api.createTask('Test direct');
    expect(created.task.title, 'Test direct');
    final toggled = await api.toggleTask(created.task.id);
    expect(toggled.task.completed, isTrue);
    final codeRes = await api.analyzeCode(question: 'Why null?');
    expect(codeRes.codeFix, contains('user != null'));
  });
}
