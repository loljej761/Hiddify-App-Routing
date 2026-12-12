import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/hiddifycore/generated/v2/config/route_rule.pb.dart';

void main() {
  test('batch pinning accepts executable names and changes no routing rules', () {
    const config = WindowsAppRouting(mode: WindowsAppRoutingMode.selected, selected: ['One.exe']);
    final added = config.addFavorites([
      'Мой браузер.EXE',
      'мой браузер.exe',
      r'C:\private\app.exe',
      '../test.exe',
      'invalid*.exe',
      'a.exe.bat',
      '.exe',
      'Other.exe',
      'bad\nname.exe',
    ]);
    expect(added.pinned, ['Мой браузер.EXE', 'Other.exe']);
    expect(added.favorites(['other.EXE', 'one.EXE']), ['Мой браузер.EXE', 'Other.exe', 'One.exe']);
    expect(added.selected, config.selected);
    expect(added.effectiveRules([]).first.processNames, ['One.exe']);
  });

  test('named sets decode independently, dropping duplicates and unusable entries', () {
    final sets = WindowsAppRouting.decodeSets('''
      {" Work ":["editor.exe","EDITOR.exe",false,"bad.txt"],"work":["other.exe"],
       "Empty":[],"Broken":null,"Игра":["game.exe","chat.exe"]}
    ''');
    expect(sets, {
      'Work': ['editor.exe'],
      'Игра': ['game.exe', 'chat.exe'],
    });
    const config = WindowsAppRouting(pinned: ['Music.exe']);
    final next = config.useApps(sets['Игра']!);
    expect(next.selected, ['game.exe', 'chat.exe']);
    expect(next.pinned, ['Music.exe', 'game.exe', 'chat.exe']);
    expect(next.needsSelection, isFalse);
    expect(() => config.useApps(['bad.cmd']), throwsArgumentError);
  });

  test('standard mode restores the original rules and empty selective mode requires a choice', () {
    final usual = [Rule(enabled: true, name: 'custom')];
    final empty = WindowsAppRouting.decode('{"mode":"selected","pinned":["App.exe"]}');
    expect(empty.needsSelection, isTrue);
    final regular = empty.withMode(WindowsAppRoutingMode.standard);
    expect(regular.needsSelection, isFalse);
    expect(regular.effectiveRules(usual), same(usual));
    expect(regular.isPinned('APP.EXE'), isTrue);
    final chosen = regular.useApps(['app.exe', 'Chat.exe']);
    final before = RouteRule(rules: chosen.effectiveRules(usual)).toProto3Json()! as Map<String, dynamic>;
    final after = RouteRule(rules: regular.effectiveRules(usual)).toProto3Json()! as Map<String, dynamic>;
    expect(WindowsAppRouting.routeChanged(before, after), isTrue);
    expect(WindowsAppRouting.routeChanged(after, before), isTrue);
  });

  test('selected mode puts named apps ahead of direct DNS, TCP and UDP', () {
    final usual = [
      Rule(name: 'local', enabled: true, outbound: Outbound.direct, domains: ['example.com'], listOrder: 8),
      Rule(name: 'blocked', enabled: true, outbound: Outbound.block, domains: ['blocked.example'], listOrder: 9),
    ];
    const routing = WindowsAppRouting(mode: WindowsAppRoutingMode.selected, selected: ['Discord.exe']);

    final rules = routing.effectiveRules(usual);
    expect(rules.map((rule) => rule.listOrder), [0, 1, 2, 3, 4]);
    expect(rules.map((rule) => rule.outbound), [
      Outbound.block,
      Outbound.proxy,
      Outbound.direct,
      Outbound.direct,
      Outbound.direct,
    ]);
    expect(rules[1].processNames, ['Discord.exe']);
    expect(rules[2].domainRegexes, ['.']);
    expect(rules[3].network, Network.tcp);
    expect(rules[4].network, Network.udp);
    expect(usual[1].listOrder, 9);
  });

  test('empty selection stays direct and old global mode restores only saved apps', () {
    const selected = WindowsAppRouting(mode: WindowsAppRoutingMode.selected);
    expect(selected.effectiveRules([]).every((rule) => rule.outbound == Outbound.direct), isTrue);
    final config = selected.select('Discord.exe', true).pin('discord.exe');
    final all = WindowsAppRouting.decode('{"mode":"all","selected":["Discord.exe"],"pinned":["discord.exe"]}');
    expect(all.mode, WindowsAppRoutingMode.selected);
    expect(all.effectiveRules([]).first.processNames, config.selected);
    expect(all.isPinned('DISCORD.EXE'), isTrue);
    expect(all.select('discord.exe', false).selected, isEmpty);
  });
  test('adding and removing apps changes the live route but pinning does not', () {
    Map<String, dynamic> rules(WindowsAppRouting config) =>
        RouteRule(rules: config.effectiveRules([])).toProto3Json()! as Map<String, dynamic>;

    const initial = WindowsAppRouting(mode: WindowsAppRoutingMode.selected, selected: ['Discord.exe']);
    final both = initial.select('browser.exe', true);
    final browser = both.select('Discord.exe', false);
    expect(WindowsAppRouting.routeChanged(rules(initial), rules(both)), isTrue);
    expect(WindowsAppRouting.routeChanged(rules(both), rules(browser)), isTrue);
    expect(WindowsAppRouting.routeChanged(rules(browser), rules(browser.useApps(['Browser.exe']))), isTrue);
    expect(WindowsAppRouting.routeChanged(rules(browser), rules(browser.pin('browser.exe'))), isFalse);
  });
}
