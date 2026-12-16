import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/connection/model/connection_status.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

typedef RouteMap = Map<String, dynamic>;

final routeApplication = StateNotifierProvider<RouteApplication, RouteReceipt>((ref) => RouteApplication());

bool deferRouteChange(RouteMap? active, RouteMap desired) =>
    active == null || WindowsAppRouting.routeChanged(active, desired);

class RouteReceipt {
  const RouteReceipt({this.confirmed, this.pending = false, this.failed = false});
  final RouteMap? confirmed;
  final bool pending;
  final bool failed;

  bool matches(RouteMap desired) => !pending && !failed && !deferRouteChange(confirmed, desired);
  String describe(ConnectionStatus? status, RouteMap desired) {
    if (pending || status is Connecting || status is HotReloading) return 'Применяется…';
    if (failed || status == null || status is Disconnected && status.connectionFailure != null) {
      return 'Сохранено. Hiddify не подтвердил применение. Проверьте подключение.';
    }
    if (!status.isRunning) return 'Сохранено до подключения';
    if (deferRouteChange(confirmed, desired)) {
      return confirmed == null
          ? 'Сохранено. Требуется переподключение для проверки правил.'
          : 'Сохранено. Действуют предыдущие правила. Требуется переподключение.';
    }
    return 'Правила действуют';
  }
}

class RouteApplication extends StateNotifier<RouteReceipt> {
  RouteApplication() : super(const RouteReceipt());
  int generation = 0;
  int begin() {
    state = RouteReceipt(confirmed: state.confirmed, pending: true);
    return ++generation;
  }

  void finish(int token, RouteMap? accepted) {
    if (!mounted || token != generation) return;
    state = RouteReceipt(confirmed: accepted, failed: accepted == null);
  }
}
