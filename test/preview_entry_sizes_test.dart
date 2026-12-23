// Renders the screens that come BEFORE PosShell (cloud login, PIN lock, license lock, kiosk settings)
// at phone + tablet sizes and fails on any layout overflow. PNGs → /tmp/vido_kiosk_sizes/entry_*.png
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vido_food_app/pos/kiosk_setup.dart';
import 'package:vido_food_app/screens/cloud_login.dart';
import 'package:vido_food_app/screens/license_lock.dart';
import 'package:vido_food_app/screens/pin_lock.dart';

const _sizes = <String, Size>{
  'android_phone_portrait': Size(360, 780),
  'iphone_se_portrait': Size(375, 667),
  'iphone_15_landscape': Size(852, 393),
  'android_tablet_portrait': Size(800, 1280),
  'android_tablet_landscape': Size(1280, 800),
  'ipad_landscape': Size(1180, 820),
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

Future<List<String>> _overflows(Future<void> Function() body) async {
  final errs = <String>[];
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    final m = d.exceptionAsString();
    if (m.contains('overflowed')) {
      final where = RegExp(r'(lib/[\w/]+\.dart:\d+)').firstMatch(d.toString())?.group(1) ?? '?';
      errs.add('$m @ $where');
    } else { old?.call(d); }
  };
  try { await body(); } finally { FlutterError.onError = old; }
  return errs;
}

void _size(WidgetTester t, Size s) {
  t.view.physicalSize = s; t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize); addTearDown(t.view.resetDevicePixelRatio);
}

void _report(String where, List<String> errs) {
  // ignore: avoid_print
  print(errs.isEmpty ? 'FIT  $where' : 'OVERFLOW $where\n  ${errs.toSet().join('\n  ')}');
  expect(errs, isEmpty, reason: 'layout overflow at $where');
}

Future<void> _check(WidgetTester t, String name, Size s, Widget home) async {
  _size(t, s);
  final errs = await _overflows(() async {
    await t.pumpWidget(RepaintBoundary(child: MaterialApp(home: home)));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 600));
    await _snap(t, 'entry_$name');
  });
  _report(name, errs);
  await t.pumpWidget(const SizedBox());
  await t.pump();
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final msg = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    for (final ch in ['net.nfet.printing', 'dexterous.com/flutter/local_notifications', 'vido/pax', 'vido/cashdrawer', 'vido/customerdisplay']) {
      msg.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
    await _loadRealFont();
  });

  for (final e in _sizes.entries) {
    final tag = '${e.key} ${e.value.width.toInt()}x${e.value.height.toInt()}';
    testWidgets('CloudLogin fits $tag', (t) async => _check(t, 'login_${e.key}', e.value, CloudLoginScreen(onDone: () {})));
    testWidgets('PinLock fits $tag', (t) async => _check(t, 'pin_${e.key}', e.value,
        PinLockScreen(title: 'Saigon Noodle Kitchen', subtitle: 'Enter PIN to sign in', onUnlock: (_) {})));
    testWidgets('LicenseLock fits $tag', (t) async => _check(t, 'license_${e.key}', e.value,
        LicenseLockScreen(reason: 'expired', onRecheck: () async {}, onSwitch: () {})));
    testWidgets('KioskSettings fits $tag', (t) async => _check(t, 'kiosksettings_${e.key}', e.value, const KioskSettingsScreen()));
  }
}
