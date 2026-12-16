import 'package:hiddify/features/proxy/model/proxy_entity.dart';
import 'package:hiddify/hiddifycore/generated/v2/hcore/hcore.pb.dart';

enum ServerMode {
  manual('Вручную', 'Панель не меняет сервер. Выберите его в списке серверов.'),
  fallback('При сбое', 'При ошибке выбранного сервера панель переключит группу на автовыбор.'),
  automatic(
    'Автовыбор',
    'При запуске ядро предпочитает меньшую задержку. Запрошенный интервал проверок — 60 с. Панель не отменяет ручной выбор.',
  );

  const ServerMode(this.title, this.description);
  final String title;
  final String description;

  static ServerMode fromFlags(bool automatic, bool backup) => automatic
      ? ServerMode.automatic
      : backup
      ? ServerMode.fallback
      : ServerMode.manual;
}

// Decorated chain labels are for display only. Commands always use the exact core group tag.
enum RouteKind { unknown, blocked, direct, vpn, other }

RouteKind routeKindForChain(Object? chain) {
  if (chain is! List || chain.isEmpty) return RouteKind.unknown;
  final tags = chain
      .whereType<String>()
      .map((v) => v.trim().toLowerCase().replaceFirst(RegExp(r'\s*§(?:hide§|\s*\d+)$'), '').trim())
      .where((v) => v.isNotEmpty)
      .toSet();
  if (tags.isEmpty) return RouteKind.unknown;
  if (tags.contains('block') || tags.contains('reject')) return RouteKind.blocked;
  if (tags.contains('direct')) return RouteKind.direct;
  if (tags.any(const {'select', 'proxy', lowestGroupTag, balanceGroupTag}.contains)) return RouteKind.vpn;
  return RouteKind.other;
}

String routeLabelForChain(Object? chain) => switch (routeKindForChain(chain)) {
  RouteKind.unknown => 'Не определён',
  RouteKind.blocked => 'Блокировка',
  RouteKind.direct => 'Напрямую',
  RouteKind.vpn => 'VPN',
  RouteKind.other => 'Другой маршрут',
};

bool automaticSelected(OutboundGroup group) => group.selected == lowestGroupTag;
bool supportsAutomatic(OutboundGroup? group) =>
    group != null && group.selectable && group.items.any((item) => item.isGroup && item.tag == lowestGroupTag);

bool shouldFailOver(ServerMode mode, OutboundGroup group) {
  if (mode != ServerMode.fallback || !supportsAutomatic(group) || automaticSelected(group)) return false;
  final selected = group.items.where((item) => item.tag == group.selected).firstOrNull;
  return selected != null &&
      !selected.isGroup &&
      (selected.error.isNotEmpty || selected.urlTestDelay < 0 || selected.urlTestDelay >= 65000);
}
