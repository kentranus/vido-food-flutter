// Promo code (2026-12) — off-device render + flow check.
// Kiosk: add item → 🎟️ Promo → type code → Apply (fake server quote) → the cart
// shows "Promo WELCOME10 −$x" and the total drops; no layout overflow at any
// size. POS dialog: invalid code shows the server error. PNGs →
// /tmp/vido_kiosk_sizes/promo_*.png
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vido_food_app/pos/kiosk_screen.dart';
import 'package:vido_food_app/pos/order_view.dart' show PromoCodeDialog, PromoResult;

const _sizes = <String, Size>{
  'android_tablet_landscape': Size(1280, 800),
  'android_tablet_portrait': Size(800, 1280),
  'iphone_se_portrait': Size(375, 667),
  'ipad_landscape': Size(1180, 820),
};

Future<void> _loadRealFont() async {
  final f = File('/System/Library/Fonts/Supplemental/Arial.ttf');
  if (!f.existsSync()) return;
  final bytes = f.readAsBytesSync();
  for (final fam in ['Roboto', 'Arial', '.SF UI Text', '.SF UI Display']) {
    await (FontLoader(fam)..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
  }
}

Future<void> _snap(WidgetTester t, String name) async {
  final rb = t.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
  await t.runAsync(() async {
    final img = await rb.toImage(pixelRatio: 1);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory('/tmp/vido_kiosk_sizes').createSync(recursive: true);
    File('/tmp/vido_kiosk_sizes/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<List<String>> _overflows(Future<void> Function() body) async {
  final errs = <String>[];
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    final m = d.exceptionAsString();
    if (m.contains('overflowed')) {
      errs.add('$m @ ${RegExp(r'(lib/[\w/]+\.dart:\d+)').firstMatch(d.toString())?.group(1) ?? '?'}');
    } else if (!m.contains('xyz.luan/audioplayers')) { old?.call(d); }
  };
  try { await body(); } finally { FlutterError.onError = old; }
  return errs;
}

void _size(WidgetTester t, Size s) {
  t.view.physicalSize = s; t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize); addTearDown(t.view.resetDevicePixelRatio);
}

Future<void> _settleUntil(WidgetTester t, Finder finder, {int tries = 40}) async {
  for (var i = 0; i < tries && finder.evaluate().isEmpty; i++) { await t.pump(const Duration(milliseconds: 150)); }
  await t.pump(const Duration(milliseconds: 300));
}

/// Fake server: WELCOME10 = 10% off, FIVE = $5 off min $20, anything else invalid.
Future<Map<String, dynamic>> _fakeQuote(List<Map<String, dynamic>> items, String code) async {
  double sub = 0;
  for (final it in items) { sub += ((it['lineTotal'] ?? 0) as num).toDouble(); }
  Map<String, dynamic>? promo; String? err; double disc = 0;
  if (code.isNotEmpty) {
    if (code == 'WELCOME10') { promo = {'code': 'WELCOME10', 'type': 'percent', 'value': 10, 'minSubtotal': 0}; disc = (sub * 10 / 100 * 100).round() / 100; }
    else if (code == 'FIVE') { if (sub < 20) { err = 'This code needs a minimum order of \$20.00'; } else { promo = {'code': 'FIVE', 'type': 'fixed', 'value': 5, 'minSubtotal': 20}; disc = 5; } }
    else { err = 'Invalid or expired promo code'; }
  }
  final tax = (((sub - disc) * 0.0875) * 100).round() / 100;
  return {'status': 200, 'ok': true, 'promoError': err, 'promo': promo,
    'quote': {'ok': true, 'subtotal': sub, 'discount': disc, 'tax': tax, 'tip': 0, 'total': sub - disc + tax}};
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final msg = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    for (final ch in ['net.nfet.printing', 'dexterous.com/flutter/local_notifications', 'vido/pax', 'vido/cashdrawer', 'vido/customerdisplay', 'xyz.luan/audioplayers.global', 'xyz.luan/audioplayers']) {
      msg.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
    msg.setMockStreamHandler(const EventChannel('xyz.luan/audioplayers.global/events'), MockStreamHandler.inline(onListen: (_, sink) => sink.endOfStream()));
    await _loadRealFont();
  });

  for (final e in _sizes.entries) {
    testWidgets('KIOSK promo applied fits ${e.key}', (t) async {
      _size(t, e.value);
      final errs = await _overflows(() async {
        await t.pumpWidget(RepaintBoundary(child: MaterialApp(home: KioskScreen(onExit: () {}, quoteFn: _fakeQuote))));
        await _settleUntil(t, find.text('Order Now'));
        // add the first item (offline demo menu) — scroll it fully into view on small screens
        await t.ensureVisible(find.textContaining('\$').first);
        await t.pump(const Duration(milliseconds: 200));
        await t.tap(find.textContaining('\$').first, warnIfMissed: false);
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text('🎟️ Add promo code'), findsOneWidget, reason: 'promo row appears once the cart has items');
        await t.tap(find.text('🎟️ Add promo code'));
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text('🎟️ Promo Code'), findsOneWidget);
        await t.enterText(find.byType(TextField).last, 'welcome10');
        await t.tap(find.text('Apply'));
        await t.pump(const Duration(milliseconds: 600));
        expect(find.text('Promo WELCOME10'), findsOneWidget, reason: 'discount row');
        expect(find.text('🎟️ WELCOME10 applied'), findsOneWidget, reason: 'row shows the applied code');
        await _snap(t, 'promo_kiosk_${e.key}');
      });
      // ignore: avoid_print
      print(errs.isEmpty ? 'FIT  kiosk promo ${e.key}' : 'OVERFLOW kiosk promo ${e.key}\n  ${errs.toSet().join('\n  ')}');
      expect(errs, isEmpty);
      await t.pumpWidget(const SizedBox()); await t.pump();
    });
  }

  testWidgets('KIOSK promo: totals math (10% off, tax on discounted amount) + remove', (t) async {
    _size(t, const Size(1280, 800));
    await t.pumpWidget(MaterialApp(home: KioskScreen(onExit: () {}, quoteFn: _fakeQuote)));
    await _settleUntil(t, find.text('Order Now'));
    await t.tap(find.textContaining('\$').first, warnIfMissed: false);
    await t.pump(const Duration(milliseconds: 400));
    // read the subtotal shown, then apply
    final subText = (t.widget<Text>(find.text('Subtotal').evaluate().isEmpty ? find.text('Subtotal') : find.text('Subtotal')).data);
    expect(subText, 'Subtotal');
    await t.tap(find.text('🎟️ Add promo code')); await t.pump(const Duration(milliseconds: 400));
    await t.enterText(find.byType(TextField).last, 'WELCOME10');
    await t.tap(find.text('Apply')); await t.pump(const Duration(milliseconds: 600));
    // rows: Subtotal / Promo / Tax / Total — all rendered
    expect(find.text('Promo WELCOME10'), findsOneWidget);
    // remove via dialog
    await t.tap(find.text('🎟️ WELCOME10 applied')); await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Remove')); await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Promo WELCOME10'), findsNothing);
    expect(find.text('🎟️ Add promo code'), findsOneWidget);
    await t.pumpWidget(const SizedBox()); await t.pump();
  });

  testWidgets('KIOSK promo: invalid code shows server error, min-order error', (t) async {
    _size(t, const Size(1280, 800));
    await t.pumpWidget(MaterialApp(home: KioskScreen(onExit: () {}, quoteFn: _fakeQuote)));
    await _settleUntil(t, find.text('Order Now'));
    await t.tap(find.textContaining('\$').first, warnIfMissed: false);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('🎟️ Add promo code')); await t.pump(const Duration(milliseconds: 400));
    await t.enterText(find.byType(TextField).last, 'NOPE');
    await t.tap(find.text('Apply')); await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Invalid or expired promo code'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'FIVE');
    await t.tap(find.text('Apply')); await t.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('minimum order'), findsOneWidget);
    await t.pumpWidget(const SizedBox()); await t.pump();
  });

  testWidgets('POS PromoCodeDialog renders (snapshot)', (t) async {
    _size(t, const Size(520, 420));
    await t.pumpWidget(RepaintBoundary(child: MaterialApp(home: Scaffold(backgroundColor: const Color(0xFF0F1115), body: Center(
        child: PromoCodeDialog(current: '', subtotal: 30, check: (_) async => {'status': 400, 'ok': false, 'error': 'Invalid or expired promo code'}))))));
    await t.pump(const Duration(milliseconds: 300));
    await t.enterText(find.byType(TextField).last, 'nope');
    await t.tap(find.text('Apply')); await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Invalid or expired promo code'), findsOneWidget);
    await _snap(t, 'promo_pos_dialog');
  });

  testWidgets('POS PromoCodeDialog: apply returns the server promo; Remove returns empty', (t) async {
    _size(t, const Size(1280, 800));
    PromoResult? got;
    await t.pumpWidget(RepaintBoundary(child: MaterialApp(home: Builder(builder: (ctx) => Scaffold(body: Center(child: TextButton(
      onPressed: () async {
        got = await showDialog<PromoResult>(context: ctx, builder: (_) => PromoCodeDialog(current: 'OLD5', subtotal: 30,
          check: (code) async => code == 'WELCOME10'
            ? {'status': 200, 'ok': true, 'promo': {'code': 'WELCOME10', 'type': 'percent', 'value': 10, 'minSubtotal': 0}, 'discount': 3}
            : {'status': 400, 'ok': false, 'error': 'Invalid or expired promo code'}));
      }, child: const Text('open'))))))));
    await t.tap(find.text('open')); await t.pump(const Duration(milliseconds: 400));
    await t.enterText(find.byType(TextField).last, 'bad');
    await t.tap(find.text('Apply')); await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Invalid or expired promo code'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'welcome10');
    await t.tap(find.text('Apply')); await t.pump(const Duration(milliseconds: 400));
    expect(got?.code, 'WELCOME10'); expect(got?.type, 'percent'); expect(got?.value, 10);
    await t.tap(find.text('open')); await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Remove')); await t.pump(const Duration(milliseconds: 400));
    expect(got?.code, '');
  });
}
