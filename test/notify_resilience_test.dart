// Incoming-order alert resilience (no network, no speaker):
//  • a fetch error (WiFi blip) keeps the last good list, queue and chime;
//  • LockedOrdersBanner shows/hides with the pending queue (PIN lock screen).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vido_food_app/api.dart';
import 'package:vido_food_app/pos/online_orders.dart';

OnlineOrder ord(String id, {String status = 'pending_accept', String source = 'Online'}) => OnlineOrder.fromJson({
      'id': id, 'number': id.toUpperCase(), 'status': status, 'source': source, 'orderType': 'PICKUP',
      'customer': 'Jenny', 'customerPhone': '', 'items': [], 'subtotal': 9, 'tax': .79, 'tip': 0, 'total': 9.79,
      'paymentStatus': 'authorized', 'createdAt': DateTime.now().toIso8601String(),
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Silence the audioplayers platform channels (no plugin in `flutter test`):
  // method channels answer null; per-player event channels end at once.
  setUpAll(() {
    final msg = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    msg.setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers.global'), (_) async => null);
    msg.setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers'), (call) async {
      final id = (call.arguments is Map) ? (call.arguments as Map)['playerId'] : null;
      if (call.method == 'create' && id != null) {
        msg.setMockStreamHandler(EventChannel('xyz.luan/audioplayers/events/$id'),
            MockStreamHandler.inline(onListen: (_, sink) => sink.endOfStream()));
      }
      return null;
    });
    msg.setMockStreamHandler(const EventChannel('xyz.luan/audioplayers.global/events'),
        MockStreamHandler.inline(onListen: (_, sink) => sink.endOfStream()));
  });

  test('offline blip keeps orders, queue and chime (no silent order)', () async {
    List<OnlineOrder>? data = <OnlineOrder>[];
    final ctrl = OnlineOrdersController(fetch: () async => data);
    await ctrl.refresh(); // first load: nothing to alert
    expect(ctrl.queue, isEmpty);
    expect(ctrl.chiming, isFalse);

    data = [ord('n1')];
    await ctrl.refresh(); // NEW online order → queue + chime
    expect(ctrl.queue.length, 1);
    expect(ctrl.orders.length, 1);
    expect(ctrl.chiming, isTrue);
    expect(ctrl.online, isTrue);

    data = null; // network error
    await ctrl.refresh();
    expect(ctrl.orders.length, 1, reason: 'board must not blank on a blip');
    expect(ctrl.queue.length, 1, reason: 'takeover must stay');
    expect(ctrl.chiming, isTrue, reason: 'chime must keep ringing');
    expect(ctrl.online, isFalse);

    data = [ord('n1')]; // back
    await ctrl.refresh();
    expect(ctrl.online, isTrue);
    expect(ctrl.queue.length, 1);
    expect(ctrl.chiming, isTrue);

    data = <OnlineOrder>[]; // accepted elsewhere → queue empty → chime stops
    await ctrl.refresh();
    expect(ctrl.queue, isEmpty);
    expect(ctrl.chiming, isFalse);
    ctrl.dispose();
  });

  test('kiosk order never enters the accept queue (light ting path only)', () async {
    List<OnlineOrder>? data = <OnlineOrder>[];
    final ctrl = OnlineOrdersController(fetch: () async => data);
    await ctrl.refresh();
    data = [ord('k1', status: 'new', source: 'Kiosk-t1')];
    await ctrl.refresh();
    expect(ctrl.queue, isEmpty);
    expect(ctrl.chiming, isFalse);
    expect(ctrl.orders.length, 1);
    ctrl.dispose();
  });

  testWidgets('LockedOrdersBanner follows the pending queue', (tester) async {
    List<OnlineOrder>? data = <OnlineOrder>[];
    final ctrl = OnlineOrdersController(fetch: () async => data);
    await ctrl.refresh();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Stack(children: [
      const SizedBox.expand(), LockedOrdersBanner(ctrl: ctrl),
    ]))));
    expect(find.textContaining('waiting'), findsNothing);

    data = [ord('n1')];
    await ctrl.refresh();
    await tester.pump();
    expect(find.text('1 new online order waiting — sign in to accept'), findsOneWidget);
    expect(find.text('Mute'), findsOneWidget);

    data = [ord('n1'), ord('n2')];
    await ctrl.refresh();
    await tester.pump();
    expect(find.text('2 new online orders waiting — sign in to accept'), findsOneWidget);

    await tester.tap(find.text('Mute'));
    await tester.pump();
    expect(ctrl.chiming, isFalse);

    data = <OnlineOrder>[];
    await ctrl.refresh();
    await tester.pump();
    expect(find.textContaining('waiting'), findsNothing);
    ctrl.dispose();
  });
}
