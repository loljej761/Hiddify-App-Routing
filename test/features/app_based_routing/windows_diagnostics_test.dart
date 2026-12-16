import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/windows_tools/echo_report.dart';
import 'package:hiddify/features/windows_tools/health.dart';
import 'package:hiddify/features/windows_tools/ports.dart';
import 'package:hiddify/features/windows_tools/traffic_table.dart';

void main() {
  test('I07 only explicit postconditions confirm changes', () {
    expect(guardOutcome(0, install: true), GuardResult.unconfirmed);
    expect(guardOutcome(10, install: true), GuardResult.added);
    expect(guardOutcome(10, install: false), GuardResult.unconfirmed);
    expect(guardOutcome(11, install: false), GuardResult.removed);
    expect(guardOutcome(4, install: false), GuardResult.missing);
    final command = guardCommand(null);
    expect(command, contains(guardName));
    expect(command, contains('Remove-NetFirewallRule -PolicyStore PersistentStore -Name \$name'));
    expect(command, contains('if(\$after.Count -ne 0){exit 2}'));
    expect(guardCommand(r'C:\Program Files\Demo.exe'), isNot(contains('Demo.exe')));
  });
  testWidgets('I07 confirmation names one persistent rule and retains scope after failure', (tester) async {
    await tester.binding.setSurfaceSize(const Size(340, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: FirewallControls(
              apply: (file) async {
                expect(file, isNull);
                calls++;
                return GuardResult.unconfirmed;
              },
            ),
          ),
        ),
      ),
    );
    for (final action in ['Отмена', 'Снять']) {
      await tester.tap(find.text('Снять правило App Guard'));
      await tester.pumpAndSettle();
      expect(find.textContaining(guardName), findsOneWidget);
      expect(calls, 0);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(calls, 1);
    expect(find.textContaining('дочерние процессы'), findsOneWidget);
    expect(find.textContaining('не подтверждено'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('G08 ordinary check skips third party site and counts failed probes', () async {
    int calls = 0;
    int? failed;
    final report = await networkChecks(
      running: true,
      site: null,
      dns: (_) async => true,
      api: () async => false,
      https: (_) async {
        calls++;
        return true;
      },
      onFailures: (n) => failed = n,
    );
    expect(report.length, 3);
    expect(calls, 0);
    expect(failed, 1);
  });
  test('I01 partial loss is distinct from missing route, access denied and silence', () {
    EchoReport read(List<int> codes) => EchoReport.decode(
      EchoTarget.cloudflare,
      jsonEncode([
        for (final code in codes) {'code': code, 'ms': 12},
      ]),
    );
    final partial = read([0, 11010, 0, 11010, 0, 0]);
    expect(partial.loss, 33);
    expect(partial.summary, contains('Системный маршрут · 1.1.1.1'));
    expect(read([5]).state, EchoState.denied);
    expect(read([11002]).state, EchoState.noRoute);
    expect(read([11003]).state, EchoState.unreachable);
    expect(read([11004]).state, EchoState.failed);
    final silent = read(List.filled(6, 11010));
    expect(silent.state, EchoState.silent);
    expect(silent.loss, isNull);
    expect(() => read([0]), throwsFormatException);
  });
  test('I01 Windows loopback measures structured replies without external hosts', () async {
    final result = await measureEcho(EchoTarget.loopback);
    expect(result.state, EchoState.ok);
    expect(result.times.length, 6);
    expect(result.loss, 0);
  }, skip: !Platform.isWindows);
  testWidgets('G09 single snapshot sums routes and filters without refetch at narrow width', (tester) async {
    var calls = 0;
    Map row(String route, int bytes) => {
      'metadata': {'processPath': r'C:\Apps\Game.exe'},
      'chains': [route],
      'upload': 1,
      'download': bytes,
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: SingleChildScrollView(
              child: TrafficTable(
                port: 1,
                reader: (port) async {
                  calls++;
                  if (calls == 2) throw const FormatException();
                  return [row('direct', 9), row('proxy', 19), row('proxy', 29)];
                },
              ),
            ),
          ),
        ),
      ),
    );
    final refresh = find.text('Обновить снимок');
    expect(calls, 0);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.textContaining('Соединений 3 · 60 Б'), findsOneWidget);
    expect(find.text('Game.exe'), findsNWidgets(2));
    await tester.enterText(find.byType(TextField), 'vpn');
    await tester.pumpAndSettle();
    expect(find.textContaining('Соединений 2 · 50 Б'), findsOneWidget);
    expect(find.text('Напрямую'), findsNothing);
    expect(calls, 1);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.text('Game.exe'), findsNothing);
    expect(find.textContaining('не ответил'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
