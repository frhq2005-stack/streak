import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streak/features/focus/pages/focus_gate_page.dart';
import 'package:streak/features/focus/services/focus_gate.dart';

import 'support/app_harness.dart';

const _channel = MethodChannel('streak/focus_gate');

Map<String, Object?> _status({
  bool usage = true,
  bool overlay = true,
  bool running = false,
  bool hasPin = false,
}) => {
  'supported': true,
  'usageAccess': usage,
  'overlay': overlay,
  'running': running,
  'blocked': 1,
  'allowed': 0,
  'distractions': 2,
  'habitName': 'Workout',
  'endAt': 0,
  'hasPin': hasPin,
};

void main() {
  useEmptyStore();

  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'status' => _status(),
            'installedApps' => [
              {'package': 'com.example.one', 'label': 'One'},
              {'package': 'com.example.two', 'label': 'Two'},
            ],
            'blocked' || 'allowed' => <String>[],
            _ => true,
          };
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test('the channel wrapper parses status and passes arguments', () async {
    final status = await FocusGate.status();
    await FocusGate.setBlocked(['com.example.one']);
    await FocusGate.start(
      habitName: 'Workout',
      blocked: ['com.example.one'],
      allowed: ['com.example.two'],
      endAt: DateTime.fromMillisecondsSinceEpoch(123456),
    );

    expect(status.supported, isTrue);
    expect(status.ready, isTrue);
    expect(status.distractions, 2);
    expect(calls[1].arguments, {
      'packages': ['com.example.one'],
    });
    final start = calls[2].arguments as Map;
    expect(start['habitName'], 'Workout');
    expect(start['endAt'], 123456);
    expect(start['blocked'], ['com.example.one']);
  });

  testWidgets('the page shows permissions and the app picker', (tester) async {
    await pumpScreen(tester, const FocusGatePage());

    expect(find.text('Focus gate'), findsOneWidget);
    expect(find.text('Usage access'), findsOneWidget);
    expect(find.text('Display over apps'), findsOneWidget);
    expect(find.text('Start blocking'), findsOneWidget);

    await tester.tap(find.text('Apps'));
    await tester.pumpAndSettle();

    expect(find.text('One'), findsOneWidget);
    expect(find.text('Two'), findsOneWidget);
    expect(find.text('com.example.one'), findsOneWidget);
  });
}
