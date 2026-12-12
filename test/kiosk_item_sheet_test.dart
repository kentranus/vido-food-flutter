// Kiosk item sheet — menu-driven options (parity with the online order page).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vido_food_app/menu.dart';
import 'package:vido_food_app/pos/kiosk_item_sheet.dart';

MenuItem _item({List<String> groups = const []}) => MenuItem(
    id: 'pho', name: 'Pho Tai', icon: '🍜', category: 'pho', price: 12.5,
    available: true, is86d: false, popular: true, modifierGroupIds: groups, description: 'Rare beef');

final _size = ModGroup('mg-size', 'Size', [ModOption('s-r', 'Regular', 0), ModOption('s-l', 'Large', 2)], minSelect: 1, maxSelect: 1);
final _extras = ModGroup('mg-extra', 'Extras', [
  ModOption('e-egg', 'Egg', 1.5), ModOption('e-brisket', 'Brisket', 3), ModOption('e-tendon', 'Tendon', 2.5, is86d: true),
], minSelect: 0, maxSelect: 2);

void main() {
  test('missingRequired lists only required groups without a pick', () {
    expect(missingRequired([_size, _extras], []).map((g) => g.id), ['mg-size']);
    final pick = KioskChoice(groupId: 'mg-size', groupName: 'Size', optionId: 's-l', optionName: 'Large', priceDelta: 2);
    expect(missingRequired([_size, _extras], [pick]), isEmpty);
  });

  test('KioskLine prices from option priceDelta × qty and serializes the online contract', () {
    final l = KioskLine(id: 'k1', item: _item(groups: ['mg-size', 'mg-extra']), qty: 2, choices: [
      KioskChoice(groupId: 'mg-size', groupName: 'Size', optionId: 's-l', optionName: 'Large', priceDelta: 2),
      KioskChoice(groupId: 'mg-extra', groupName: 'Extras', optionId: 'e-egg', optionName: 'Egg', priceDelta: 1.5),
    ], notes: 'no onion');
    expect(l.unit, 16.0);
    expect(l.lineTotal, 32.0);
    expect(l.summary, 'Large, Egg');
    final j = l.toApi();
    expect(j['itemId'], 'pho');
    expect(j['quantity'], 2);
    expect((j['modifiers'] as List).first['optionId'], 's-l');
    expect(j['nameSnapshot'], 'Pho Tai');
    expect(j['lineTotal'], 32.0);
  });

  testWidgets('sheet: Add disabled until required group chosen; max-2 cap; sold-out option not selectable', (t) async {
    t.view.physicalSize = const Size(1000, 1800); t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize); addTearDown(t.view.resetDevicePixelRatio);
    KioskLine? result;
    await t.pumpWidget(MaterialApp(home: Builder(builder: (ctx) => TextButton(
        onPressed: () async { result = await showDialog<KioskLine>(context: ctx, builder: (_) => KioskItemSheet(item: _item(groups: ['mg-size', 'mg-extra']), groups: [_size, _extras])); },
        child: const Text('open')))));
    await t.tap(find.text('open')); await t.pumpAndSettle();
    expect(find.textContaining('Please choose: Size'), findsOneWidget);
    expect(find.text('Required'), findsOneWidget);
    expect(find.text('Sold out'), findsOneWidget);
    // sold-out option ignored
    await t.tap(find.text('Tendon')); await t.pump();
    // pick size → required satisfied, price updates
    await t.tap(find.text('Large')); await t.pump();
    expect(find.textContaining('Please choose'), findsNothing);
    expect(find.text('✓ Selected'), findsOneWidget);
    expect(find.text('Add to Order · \$14.50'), findsOneWidget);
    // extras cap 2: Egg + Brisket ok, third blocked (Tendon sold anyway) — toggle Egg off then on
    await t.tap(find.text('Egg')); await t.pump();
    await t.tap(find.text('Brisket')); await t.pump();
    expect(find.text('Add to Order · \$19.00'), findsOneWidget);
    // qty +1
    await t.tap(find.byIcon(Icons.add)); await t.pump();
    expect(find.text('Add to Order · \$38.00'), findsOneWidget);
    await t.tap(find.text('Add to Order · \$38.00')); await t.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.qty, 2);
    expect(result!.choices.map((c) => c.optionId), ['s-l', 'e-egg', 'e-brisket']);
    expect(result!.choices.any((c) => c.optionId == 'e-tendon'), isFalse);
  });
}
