import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/windows_tools/route_backup.dart';

void main() {
  String legacy(Map<String, Object> data) => jsonEncode({'date': '2026-12-15T10:00:00Z', 'values': data});
  test('K07 K09 separate backup slots and exclude private data', () {
    expect({legacySlot, manualSlot, upgradeSlot}, hasLength(3));
    final data = <String, Object>{
      'windows-auto-site-scan': true,
      'windows-release-check': true,
      'windows-shortcuts': 'KM',
      'windows-known-wifi': 'secret',
      'pair.key': 'secret',
      'profile': 'secret',
    };
    final text = RouteBackup.capture((key) => data[key]);
    expect(text, isNot(contains('secret')));
    final copy = RouteBackup.parse(text);
    expect(copy.values['windows-auto-site-scan'], true);
    expect(copy.values['windows-shortcuts'], 'KM');
  });
  test('K08 validate entire backup before modifying any preference', () {
    for (final entry in <String, Object>{
      'windows-app-routing': '{"schema":8,"mode":"standard"}',
      'windows-route-presets': '{"Работа":"invalid"}',
      'windows-shortcuts': 'PP',
      'windows-accent': -2,
      'windows-podkop': 'true',
      'windows-app-routing-sets': '{"Demo":["image.png"]}',
      'profile': 'secret',
    }.entries) {
      expect(() => RouteBackup.parse(legacy({'windows-game': true, entry.key: entry.value})), throwsFormatException);
    }
  });
  test('K08 recover even if the failed write mutated the preference cache', () async {
    final initial = <String, Object>{
      'windows-shortcuts': 'QP',
      'windows-trackers': false,
      'windows-app-routing': '{"mode":"standard"}',
    };
    final copy = RouteBackup.parse(
      legacy({
        'windows-shortcuts': 'AB',
        'windows-accent': 2,
        'windows-trackers': true,
        'windows-app-routing': '{"mode":"sites","targets":["demo.org"]}',
      }),
    );
    for (int fail = 1; fail <= 4; fail++) {
      final data = Map.of(initial);
      int count = 0;
      await expectLater(
        copy.apply((key) => data[key], (k, v) async {
          if (v == null) {
            data.remove(k);
          } else {
            data[k] = v;
          }
          return ++count != fail;
        }),
        throwsA(isA<RestoreFailure>().having((e) => e.rolledBack, 'rolled back', true)),
      );
      expect(data, initial);
    }
  });
  test('K09 legacy missing keys survive and background checks require consent', () async {
    final data = <String, Object>{'windows-auto-site-scan': true};
    final copy = RouteBackup.parse(legacy({'windows-shortcuts': 'AB', 'windows-release-check': true}));
    Future<bool> write(String key, Object? value) async {
      data[key] = value!;
      return true;
    }

    await copy.apply((k) => data[k], write);
    expect(data, {'windows-auto-site-scan': true, 'windows-shortcuts': 'AB'});
    await copy.apply((k) => data[k], write, allowNetwork: true);
    expect(data['windows-release-check'], true);
  });
}
