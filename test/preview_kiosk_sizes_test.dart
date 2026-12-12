// Off-device RESPONSIVE check: Kiosk screen, POS shell and the kiosk item sheet
// rendered at many device sizes. Any layout overflow fails the test; PNGs are
// saved to /tmp/vido_kiosk_sizes/ for visual review. Also exercises the
// POS ⇄ Kiosk mode switch (dispose/rebuild both ways) with no errors.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vido_food_app/menu.dart';
import 'package:vido_food_app/pos/kiosk_item_sheet.dart';
import 'package:vido_food_app/pos/kiosk_screen.dart';
import 'package:vido_food_app/screens/pos_shell.dart';
import 'package:vido_food_app/services/staff_store.dart';

const _sizes = <String, Size>{
  'iphone_se_portrait': Size(375, 667),
  'iphone_15_portrait': Size(393, 852),
  'iphone_15_landscape': Size(852, 393),
  'ipad_mini_portrait': Size(744, 1133),
  'ipad_portrait': Size(820, 1180),
  'ipad_97_landscape': Size(1024, 768),
  'ipad_102_landscape': Size(1080, 810),
  'ipad_landscape': Size(1180, 820),
  'ipad_pro_13_landscape': Size(1376, 1032),
  'desktop_1440': Size(1440, 900),
  'desktop_2000': Size(2000, 1100),
};

Future<void> _loadRealFont() async {
  final f = File('/System/Library/Fonts/Supplemental/Arial.ttf');
  if (!f.existsSync()) return;
  final bytes = f.readAsBytesSync();
  for (final fam in ['Roboto', 'Arial', '.SF UI Text', '.SF UI Display']) {
    await (FontLoader(fam)..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
  }
  final icons = File('/Users/kennytran/development/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final ib = icons.readAsBytesSync();
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(ib.buffer)))).load();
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

/// Collects every layout overflow thrown while [body] runs (restores onError before any expect).
Future<List<String>> _overflows(Future<void> Function() body) async {
  final errs = <String>[];
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    final m = d.exceptionAsString();
    if (m.contains('overflowed')) {
      final where = RegExp(r'(lib/[\w/]+\.dart:\d+)').firstMatch(d.toString())?.group(1) ?? '?';
      errs.add('$m @ $where');
    } else if (m.contains('xyz.luan/audioplayers')) {
      // per-player EventChannels (random ids) have no native side in tests — not a layout problem
    } else { old?.call(d); }
  };
  try { await body(); } finally { FlutterError.onError = old; }
  return errs;
}

void _size(WidgetTester t, Size s) {
  t.view.physicalSize = s; t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize); addTearDown(t.view.resetDevicePixelRatio);
}

/// Pump until [finder] appears (network calls fail fast in tests → offline menu).
Future<void> _settleUntil(WidgetTester t, Finder finder, {int tries = 40}) async {
  for (var i = 0; i < tries && finder.evaluate().isEmpty; i++) { await t.pump(const Duration(milliseconds: 150)); }
  await t.pump(const Duration(milliseconds: 300));
}

void _report(String where, List<String> errs) {
  // ignore: avoid_print
  print(errs.isEmpty ? 'FIT  $where' : 'OVERFLOW $where\n  ${errs.toSet().join('\n  ')}');
  expect(errs, isEmpty, reason: 'layout overflow at $where');
}

MenuItem _tea() => MenuItem(id: 'tea', name: 'Saigon Bubble Tea', icon: '🧋', category: 'drink', price: 5.99,
    available: true, is86d: false, popular: true, modifierGroupIds: ['mg-size', 'mg-sugar', 'mg-top'],
    description: 'Original milk tea with bubbles');
final _groups = [
  ModGroup('mg-size', 'Size', [ModOption('r', 'Regular', 0), ModOption('l', 'Large', .75)], minSelect: 1, maxSelect: 1),
  ModGroup('mg-sugar', 'Sugar', [for (final v in [0, 25, 50, 75, 100]) ModOption('s$v', '$v%', 0)], minSelect: 1, maxSelect: 1),
  ModGroup('mg-top', 'Toppings', [ModOption('t1', 'Tapioca Pearls', .75), ModOption('t2', 'Cheese Foam', 1.25), ModOption('t3', 'Lychee Jelly', .75, is86d: true)], minSelect: 0, maxSelect: 5),
];
Staff _mgr() => Staff(id: 's1', name: 'Manager', role: 'manager', pin: '1234');

/// Mirrors main.dart: kiosk ↔ POS decided by a mode flag; callbacks flip it.
class _ModeHost extends StatefulWidget {
  const _ModeHost();
  @override
  State<_ModeHost> createState() => _ModeHostState();
}
class _ModeHostState extends State<_ModeHost> {
  bool kiosk = false;
  @override
  Widget build(BuildContext context) => kiosk
      ? KioskScreen(onExit: () => setState(() => kiosk = false))
      : PosShell(staff: _mgr(), onLogout: () {}, onUnlink: () {}, onEnterKiosk: () => setState(() => kiosk = true));
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    // Native plugins (printer / notifications) have no implementation in tests — answer null.
    final msg = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    for (final ch in ['net.nfet.printing', 'dexterous.com/flutter/local_notifications', 'vido/pax', 'vido/cashdrawer', 'vido/customerdisplay', 'xyz.luan/audioplayers.global', 'xyz.luan/audioplayers']) {
      msg.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
    // audioplayers opens an EventChannel on init — give it an empty stream.
    msg.setMockStreamHandler(const EventChannel('xyz.luan/audioplayers.global/events'), MockStreamHandler.inline(onListen: (_, sink) => sink.endOfStream()));
    await _loadRealFont();
  });

  for (final e in _sizes.entries) {
    testWidgets('KIOSK fits ${e.key} ${e.value.width.toInt()}x${e.value.height.toInt()}', (t) async {
      _size(t, e.value);
      final errs = await _overflows(() async {
        await t.pumpWidget(RepaintBoundary(child: MaterialApp(home: KioskScreen(onExit: () {}))));
        await _settleUntil(t, find.text('Order Now'));
        expect(find.text('Order Now'), findsOneWidget);
        // tap the first menu card → a cart row renders (offline demo menu)
        final card = find.textContaining('\$').first;
        if (card.evaluate().isNotEmpty) { await t.tap(card, warnIfMissed: false); await t.pump(const Duration(milliseconds: 400)); }
        await _snap(t, 'kiosk_${e.key}');
      });
      _report('kiosk ${e.key}', errs);
      await t.pumpWidget(const SizedBox()); // dispose (cancels idle timer + SSE)
      await t.pump();
    });

    testWidgets('POS fits ${e.key}', (t) async {
      _size(t, e.value);
      final errs = await _overflows(() async {
        await t.pumpWidget(RepaintBoundary(child: MaterialApp(home: PosShell(staff: _mgr(), onLogout: () {}, onUnlink: () {}, onEnterKiosk: () {}))));
        await t.pump(const Duration(milliseconds: 500));
        await t.pump(const Duration(seconds: 1));
        await _snap(t, 'pos_${e.key}');
      });
      _report('pos ${e.key}', errs);
      await t.pumpWidget(const SizedBox());
      await t.pump();
    });

    testWidgets('item sheet fits ${e.key}', (t) async {
      _size(t, e.value);
      final errs = await _overflows(() async {
        await t.pumpWidget(RepaintBoundary(child: MaterialApp(home: Builder(builder: (ctx) => Scaffold(body: Center(child: TextButton(
            onPressed: () => showDialog(context: ctx, builder: (_) => KioskItemSheet(item: _tea(), groups: _groups)),
            child: const Text('open'))))))));
        await t.tap(find.text('open'));
        await t.pump(const Duration(milliseconds: 400));
        await t.ensureVisible(find.text('Large'));
        await t.tap(find.text('Large'), warnIfMissed: false); await t.pump();
        expect(find.text('Saigon Bubble Tea'), findsOneWidget);
        await _snap(t, 'sheet_${e.key}');
      });
      _report('sheet ${e.key}', errs);
      await t.pumpWidget(const SizedBox());
      await t.pump();
    });
  }

  testWidgets('POS → Kiosk → POS → Kiosk switch renders cleanly (ipad landscape)', (t) async {
    _size(t, const Size(1180, 820));
    final errs = await _overflows(() async {
      await t.pumpWidget(const RepaintBoundary(child: MaterialApp(home: _ModeHost())));
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(PosShell), findsOneWidget);
      for (var round = 0; round < 2; round++) {
        t.widget<PosShell>(find.byType(PosShell)).onEnterKiosk();
        await _settleUntil(t, find.text('Order Now'));
        expect(find.byType(KioskScreen), findsOneWidget, reason: 'round $round → kiosk');
        t.widget<KioskScreen>(find.byType(KioskScreen)).onExit();
        await t.pump(const Duration(seconds: 1));
        expect(find.byType(PosShell), findsOneWidget, reason: 'round $round → pos');
      }
    });
    _report('mode switch', errs);
    await t.pumpWidget(const SizedBox());
    await t.pump();
  });
}
