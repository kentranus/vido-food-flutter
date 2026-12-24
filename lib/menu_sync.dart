import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'api.dart';

/// Live menu sync. Holds an SSE connection to /api/events and fires
/// [onMenuChanged] whenever the store's menu changes ANYWHERE — an edit,
/// an 86-toggle, or a photo getting approved (server broadcasts `menu.updated`
/// / `menu.item.86`). This keeps POS + Kiosk in step with the online order
/// page and the Manager app: change it in one place, every screen updates.
/// Auto-reconnects with a 10s backoff (same pattern as online_orders.dart).
class MenuSyncListener {
  final void Function() onMenuChanged;
  MenuSyncListener(this.onMenuChanged);

  http.Client? _client;
  StreamSubscription<String>? _sub;
  bool _stopped = false;
  // Watchdog: server pings every 25s; silence for 60s = dead socket → reconnect.
  DateTime _lastAt = DateTime.now();
  Timer? _watch;

  void start() {
    _stopped = false;
    _connect();
  }

  void stop() {
    _stopped = true;
    _watch?.cancel();
    _watch = null;
    _sub?.cancel();
    _client?.close();
    _client = null;
  }

  Future<void> _connect() async {
    if (_stopped || !Api.instance.isLoggedIn) return;
    try {
      final uri = Uri.parse('${Api.instance.baseUrl}/api/events?token=${Uri.encodeComponent(Api.instance.token)}');
      _client = http.Client();
      final req = http.Request('GET', uri)..headers['accept'] = 'text/event-stream';
      final resp = await _client!.send(req);
      _lastAt = DateTime.now();
      _watch?.cancel();
      _watch = Timer.periodic(const Duration(seconds: 15), (_) {
        if (DateTime.now().difference(_lastAt) > const Duration(seconds: 60)) _reconnect(immediate: true);
      });
      _sub = resp.stream.transform(utf8.decoder).transform(const LineSplitter()).listen(
        (line) {
          _lastAt = DateTime.now(); // any line (incl. ": ping") = alive
          // Only react to menu events (event: menu.updated / menu.item.86),
          // never to order events — avoids needless menu reloads.
          if (line.startsWith('event:') && line.contains('menu')) onMenuChanged();
        },
        onDone: _reconnect, onError: (_) => _reconnect(), cancelOnError: true,
      );
    } catch (_) {
      _reconnect();
    }
  }

  void _reconnect({bool immediate = false}) {
    _watch?.cancel();
    _watch = null;
    _sub?.cancel();
    _client?.close();
    _client = null;
    if (_stopped) return;
    Future.delayed(Duration(seconds: immediate ? 0 : 10), () { if (!_stopped && _client == null) _connect(); });
  }
}
