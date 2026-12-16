// The native close button must first dismiss the innermost editor.
class EditorClose {
  static final _handlers = <Future<void> Function()>[];
  static void register(Future<void> Function() handler) => _handlers.add(handler);
  static void unregister(Future<void> Function() handler) => _handlers.remove(handler);
  static Future<bool> intercept() async {
    if (_handlers.isEmpty) return false;
    await _handlers.last();
    return true;
  }
}
