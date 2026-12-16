import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/windows_tools/windows_wifi.dart';

void main() {
  WifiReading networks(List<String> values) => WifiReading.fromAdapters(values.map(utf8.encode));
  testWidgets('I02 timed out result cannot become a fresh Wi-Fi event', (tester) async {
    var calls = 0;
    final lateResponse = Completer<WifiReading>();
    final probe = WifiProbe(() async {
      calls++;
      if (calls == 1) return lateResponse.future;
      return networks([]);
    });
    final expired = probe.read();
    await tester.pump(const Duration(seconds: 9));
    expect((await expired).status, WifiStatus.unavailable);
    expect((await probe.read()).status, WifiStatus.unavailable);
    expect(calls, 1);
    lateResponse.complete(networks(['secret']));
    await tester.pump();
    expect((await probe.read()).status, WifiStatus.offline);
    expect(calls, 2);
  });
  test('I02 native SSID bytes preserve Cyrillic and significant whitespace across locales', () {
    final list = trustedNetworks(' Дом \r\nСеть\n Дом \n\n東京');
    expect(list, [' Дом ', 'Сеть', '東京']);
    final events = WifiEvents();
    for (final name in list) {
      final value = networks([name, name]);
      expect(value.status, WifiStatus.connected);
      expect(events.update(value, list), isFalse);
      expect(value.toString(), isNot(contains(name)));
      expect(value.status.message, isNot(contains(name)));
    }
    expect(events.update(networks(['дом']), list), isTrue);
  });
  test('H08 distinct adapters are ambiguous, never picked by enumeration order', () {
    final events = WifiEvents();
    for (final names in [
      ['office', 'cafe'],
      ['cafe', 'office'],
    ]) {
      final value = networks(names);
      expect(value.status, WifiStatus.ambiguous);
      expect(events.update(value, ['office']), isFalse);
    }
    expect(events.update(networks(['cafe', 'cafe']), []), isTrue);
    expect(events.update(networks(['cafe']), []), isFalse);
  });
  test('I02 no adapter differs from denied, malformed, missing or hidden SSID', () {
    expect(networks([]).status, WifiStatus.offline);
    expect(WifiReading.failure(5).status, WifiStatus.denied);
    expect(WifiReading.failure(1062).status, WifiStatus.unavailable);
    for (final raw in <List<int>>[
      [],
      [0],
      [255, 254],
      List.filled(33, 65),
      [10, 12],
      [32],
    ]) {
      final invalid = WifiReading.fromAdapters([utf8.encode('other'), raw]);
      expect(invalid.status, WifiStatus.unavailable);
      expect(WifiEvents().update(invalid, []), isFalse);
    }
  });
  test('H08 transient errors after sleep do not retrigger, confirmed reconnect does', () {
    final events = WifiEvents();
    final network = networks(['public']);
    expect(events.update(network, []), isTrue);
    for (final state in [
      WifiReading.failure(5),
      WifiReading.unavailable,
      networks(['a', 'b']),
    ]) {
      expect(events.update(state, []), isFalse);
      expect(events.update(network, []), isFalse);
    }
    expect(events.update(networks([]), []), isFalse);
    expect(events.update(network, []), isTrue);
    expect(events.update(network, []), isFalse);
  });
}
