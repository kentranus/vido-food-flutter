// Off-device PREVIEW renderer for the Forgot-password flow + Account tab.
// Renders real widgets to PNG (tablet landscape) so the UI can be reviewed
// without a device: flutter test test/preview_account_test.dart
// Output: $VIDO_PREVIEW_OUT or /tmp/vido_pos_preview/*.png  (no network calls)
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vido_food_app/pos/account_tab.dart';
import 'package:vido_food_app/pos/settings_screen.dart';
import 'package:vido_food_app/screens/cloud_login.dart';
import 'package:vido_food_app/screens/forgot_password.dart';

final _outDir = Platform.environment['VIDO_PREVIEW_OUT'] ?? '/tmp/vido_pos_preview';

Future<void> _loadFont(List<String> candidates, List<String> families) async {
  for (final p in candidates) {
    final f = File(p);
    if (!f.existsSync()) continue;
    final bytes = f.readAsBytesSync();
    for (final fam in families) {
      final loader = FontLoader(fam)..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
    }
    return;
  }
}

Future<void> _loadRealFont() async {
  await _loadFont([
    '/System/Library/Fonts/Supplemental/Arial.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/freefont/FreeSans.ttf',
  ], ['Roboto', 'Arial', '.SF UI Text', '.SF UI Display']);
  final sdk = Platform.environment['FLUTTER_ROOT'] ?? '';
  await _loadFont([
    '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    '/Users/kennytran/development/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  ], ['MaterialIcons']);
}

Future<void> _shoot(WidgetTester tester, Widget home, String name, {Size? size}) async {
  if (size != null) { tester.view.physicalSize = size; }
  await tester.pumpWidget(RepaintBoundary(child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Arial', brightness: Brightness.dark),
      home: Material(color: Colors.transparent, child: home))));
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
  final boundary = tester.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final img = await boundary.toImage(pixelRatio: 1);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    final out = File('$_outDir/$name.png')..createSync(recursive: true);
    out.writeAsBytesSync(data!.buffer.asUint8List());
  });
}

const _demoAccount = {'id': 'acc_1', 'name': 'Kenny Tran', 'email': 'owner@saigonnoodle.com', 'role': 'STORE_OWNER'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadRealFont);

  testWidgets('render forgot-password + account previews', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(_loadRealFont);

    final prevOnError = FlutterError.onError;
    FlutterError.onError = (d) {
      if ('${d.exception}'.contains('RenderFlex overflowed')) return;
      prevOnError?.call(d);
    };
    addTearDown(() => FlutterError.onError = prevOnError);

    // 1) Sign-in (unchanged, for context — "Forgot password?" link)
    await _shoot(tester, CloudLoginScreen(onDone: () {}), '01_login');
    // 2) Forgot password — step 1 (email)
    await _shoot(tester, const ForgotPasswordScreen(key: ValueKey('s1'), initialEmail: 'owner@saigonnoodle.com'), '02_forgot_step1_email');
    // 3) Forgot password — step 2 (code + new password)
    await _shoot(tester, const ForgotPasswordScreen(key: ValueKey('s2'), initialEmail: 'owner@saigonnoodle.com', startAtCode: true),
        '03_forgot_step2_code');
    // 4) Settings → Account tab (new rail item + profile + change password)
    await _shoot(tester, Scaffold(body: Row(children: [
      Expanded(child: SettingsScreen(initialTab: 'about', onEnterKiosk: () {})),
    ])), '04_settings_about_with_account_tab');
    await _shoot(tester, Scaffold(backgroundColor: const Color(0xFF0F1419),
        body: Row(children: [
          Container(width: 230, color: const Color(0xFF151B23)),
          const Expanded(child: AccountTab(previewAccount: _demoAccount)),
        ])), '05_settings_account_tab');

    // Phone portrait check for the 2 auth screens
    tester.view.physicalSize = const Size(390, 844);
    await _shoot(tester, const ForgotPasswordScreen(key: ValueKey('s3'), initialEmail: 'owner@saigonnoodle.com', startAtCode: true),
        '06_forgot_step2_phone');
  });
}
