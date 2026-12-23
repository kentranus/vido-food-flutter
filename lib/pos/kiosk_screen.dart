import 'dart:async';
import 'package:flutter/material.dart';
import '../api.dart';
import '../menu.dart' hide CartLine;
import '../menu_sync.dart';
import '../pax.dart';
import '../screens/pin_lock.dart';
import '../ui/pos_theme.dart';
import '../ui/pos_widgets.dart';
import 'default_menu.dart';
import 'kiosk_item_sheet.dart';
import 'kiosk_setup.dart';
import 'order_models.dart';
import 'order_view.dart' show PromoCodeDialog, PromoResult;

/// Kiosk — customer self-order, large tiles, portrait + landscape layouts, tip +
/// PAX card payment, "Order received" screen. Hidden admin: tap top-left 5× →
/// Manager PIN → Kiosk Settings → Exit Kiosk Mode.
/// 2026-12: item sheet now follows the menu's modifier groups exactly like the
/// online order page (`KioskItemSheet`), + Dine in/To go, search, Popular,
/// idle reset, server-side cart check before charging. Paid kiosk orders post
/// to the cloud (source Kiosk) → POS board (auto-accepted + auto-printed).
class KioskScreen extends StatefulWidget {
  final VoidCallback onExit;
  /// Web preview / QA only: load this store's PUBLIC menu (no login) and skip
  /// card payment. Never set in the real app.
  final String? previewSlug;
  /// Tests / previews only: replaces the server quote call `(items, promoCode)`.
  final Future<Map<String, dynamic>> Function(List<Map<String, dynamic>> items, String promoCode)? quoteFn;
  const KioskScreen({super.key, required this.onExit, this.previewSlug, this.quoteFn});
  @override
  State<KioskScreen> createState() => _KioskScreenState();
}

class _KioskScreenState extends State<KioskScreen> {
  static const _idleAfter = Duration(seconds: 90);
  static const _doneAfter = Duration(seconds: 20);
  static const _stillThere = 20; // seconds the "Still there?" prompt waits

  final repo = MenuRepo();
  bool _loading = true;
  int _number = 0;
  final List<KioskLine> _lines = [];
  String _orderType = 'togo'; // 'dinein' | 'togo'
  String _activeCat = 'all';
  String _search = '';
  bool _done = false;
  int? _doneNumber;
  int _tapCount = 0;
  DateTime _tapAt = DateTime.fromMillisecondsSinceEpoch(0);
  late final MenuSyncListener _menuSync;
  Timer? _idle, _doneTimer;
  bool _asking = false;
  // Promo code (additive 2026-12) — validated by the server; the kiosk only
  // mirrors the rule locally so the cart updates instantly while items change.
  String _promoCode = '', _promoType = '';
  double _promoValue = 0, _promoMin = 0;
  Map<String, dynamic>? _serverQuote; // last server quote (used for the charge amount)
  bool get _hasPromo => _promoCode.isNotEmpty;

  bool get _preview => widget.previewSlug != null;

  @override
  void initState() {
    super.initState();
    _load();
    _menuSync = MenuSyncListener(_reloadMenu)..start();
  }

  @override
  void dispose() {
    _menuSync.stop();
    _idle?.cancel(); _doneTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadRepo() async {
    if (_preview) { await repo.loadPublic(widget.previewSlug!); } else { await repo.load(); }
    if (repo.items.isEmpty) { repo.categories = List.of(kDefaultCategories); repo.items = List.of(kDefaultMenu); }
    if (repo.taxRate > 0) ShopConfig.tax = repo.taxRate;
  }

  Future<void> _load() async {
    await OrderCounter.init();
    await _loadRepo();
    if (!mounted) return;
    setState(() { _number = OrderCounter.next(); _loading = false; });
    _touch();
  }

  // Live menu reload (keeps offline-default fallback) — repaints in place.
  Future<void> _reloadMenu() async {
    await _loadRepo();
    if (mounted) setState(() {});
  }

  // ---- idle handling (kiosk left mid-order) ----
  void _touch() {
    _idle?.cancel();
    _idle = Timer(_idleAfter, _onIdle);
  }

  Future<void> _onIdle() async {
    if (!mounted || _asking) return;
    if (_done) { _reset(); return; }
    if (_lines.isEmpty) { setState(() { _activeCat = 'all'; _search = ''; }); _touch(); return; }
    _asking = true;
    final keep = await showDialog<bool>(context: context, barrierDismissible: false, barrierColor: PT.c.overlay,
        builder: (_) => _StillThere(seconds: _stillThere));
    _asking = false;
    if (!mounted) return;
    if (keep == true) { _touch(); } else { _reset(); }
  }

  void _secretTap() {
    final now = DateTime.now();
    if (now.difference(_tapAt).inSeconds > 3) _tapCount = 0;
    _tapCount++; _tapAt = now;
    if (_tapCount >= 5) { _tapCount = 0; _adminPin(); }
  }

  Future<void> _adminPin() async {
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(fullscreenDialog: true,
      builder: (_) => PinLockScreen(title: 'Manager access', subtitle: 'Enter Manager PIN to open kiosk settings',
        managerOnly: true, onUnlock: (_) => Navigator.of(context).pop(true), onCancel: () => Navigator.of(context).pop(false))));
    if (ok == true && mounted) {
      // PIN opens the full Kiosk Settings; it pops `true` on Exit Kiosk Mode.
      final exit = await Navigator.of(context).push<bool>(MaterialPageRoute(
          fullscreenDialog: true, builder: (_) => const KioskSettingsScreen()));
      if (exit == true) widget.onExit();
    }
  }

  // ---- menu ----
  bool get _hasPopular => repo.items.any((m) => m.popular && m.sellable);

  List<MenuItem> get _visible {
    final q = _search.trim().toLowerCase();
    return repo.items.where((m) {
      if (m.category == 'topping') return false;
      if (q.isNotEmpty) return m.name.toLowerCase().contains(q) || m.description.toLowerCase().contains(q);
      if (_activeCat == 'popular') return m.popular;
      return _activeCat == 'all' || m.category == _activeCat;
    }).toList();
  }

  /// Latest menu state of a cart line (item or any chosen option may have been 86'd since).
  bool _sellable(KioskLine l) {
    final it = repo.items.where((m) => m.id == l.item.id).firstOrNull;
    if (it == null || !it.sellable) return false;
    for (final c in l.choices) {
      final o = repo.groups[c.groupId]?.options.where((x) => x.id == c.optionId).firstOrNull;
      if (o != null && !o.sellable) return false;
    }
    return true;
  }

  Future<void> _select(MenuItem p) async {
    final groups = repo.groupsFor(p);
    if (groups.isEmpty) {
      // No options → straight into the cart (merge with an identical line).
      final line = KioskLine(id: 'K${DateTime.now().microsecondsSinceEpoch}', item: p);
      final same = _lines.where((l) => l.sameAs(line)).firstOrNull;
      setState(() { if (same != null) { same.qty++; } else { _lines.add(line); } });
      return;
    }
    final line = await showDialog<KioskLine>(context: context, barrierColor: PT.c.overlay,
        builder: (_) => KioskItemSheet(item: p, groups: groups));
    if (line == null || !mounted) return;
    final same = _lines.where((l) => l.sameAs(line)).firstOrNull;
    setState(() { if (same != null) { same.qty += line.qty; } else { _lines.add(line); } });
    _touch();
  }

  Future<void> _edit(KioskLine l) async {
    final groups = repo.groupsFor(l.item);
    if (groups.isEmpty) return;
    final updated = await showDialog<KioskLine>(context: context, barrierColor: PT.c.overlay,
        builder: (_) => KioskItemSheet(item: l.item, groups: groups, initial: l));
    if (updated == null || !mounted) return;
    setState(() { final i = _lines.indexWhere((x) => x.id == l.id); if (i >= 0) _lines[i] = updated; });
    _touch();
  }

  void _qty(KioskLine l, int q) => setState(() { if (q <= 0) { _lines.removeWhere((x) => x.id == l.id); } else { l.qty = q; } });

  double _r2(double v) => double.parse(v.toStringAsFixed(2));

  ({double sub, double discount, double tax, double total}) get _totals {
    final sub = _lines.fold(0.0, (s, l) => s + l.lineTotal);
    var disc = 0.0;
    if (_hasPromo && sub >= _promoMin) disc = _promoType == 'fixed' ? _promoValue : sub * _promoValue / 100;
    disc = _r2(disc.clamp(0, sub).toDouble());
    final tax = _r2((sub - disc) * ShopConfig.tax);
    return (sub: sub, discount: disc, tax: tax, total: _r2(sub - disc + tax));
  }

  List<Map<String, dynamic>> get _apiLines => _lines.map((l) => l.toApi()).toList();

  /// Server quote for the current cart (+ promo). Logged-in kiosk → store from
  /// session; web preview → public store endpoint; tests → injected fn.
  Future<Map<String, dynamic>> _quote(String promoCode) {
    if (widget.quoteFn != null) return widget.quoteFn!(_apiLines, promoCode);
    if (_preview) return Api.instance.quotePublicCart(widget.previewSlug!, _apiLines, promoCode: promoCode);
    return Api.instance.quoteKioskCart(_apiLines, promoCode: promoCode);
  }

  void _clearPromo() { _promoCode = ''; _promoType = ''; _promoValue = 0; _promoMin = 0; _serverQuote = null; }

  Future<void> _promoDialog() async {
    _touch();
    final res = await showDialog<PromoResult>(context: context, barrierColor: PT.c.overlay,
      builder: (_) => PromoCodeDialog(current: _promoCode, subtotal: _totals.sub, check: (code) async {
        final r = await _quote(code);
        if (r['ok'] == true && r['promoError'] == null && r['promo'] is Map) {
          return {'ok': true, 'promo': r['promo'], 'discount': (r['quote']?['discount'] ?? 0)};
        }
        return {'ok': false, 'status': r['status'], 'error': r['promoError'] ?? r['error']};
      }));
    if (res == null || !mounted) return;
    setState(() {
      if (res.code.isEmpty) { _clearPromo(); return; }
      _promoCode = res.code; _promoType = res.type; _promoValue = res.value; _promoMin = res.minSubtotal;
    });
    _touch();
  }

  /// Server-side cart check (same quote the online page uses) BEFORE the card
  /// is charged: catches items/options 86'd seconds ago on another device and
  /// a promo that expired / no longer meets its minimum. Keeps the server's
  /// numbers so the card is charged EXACTLY what the order will store.
  /// Falls back to the local check when the store has no public endpoint.
  Future<String?> _serverCheck() async {
    await _reloadMenu();
    _serverQuote = null;
    final stale = _lines.where((l) => !_sellable(l)).toList();
    if (stale.isNotEmpty) return '${stale.map((l) => '"${l.item.name}"').join(', ')} is sold out — please remove it.';
    final slug = _preview ? widget.previewSlug! : Api.instance.storeSlug;
    if (slug.isEmpty && widget.quoteFn == null) return null;
    final r = await _quote(_promoCode);
    if (r['ok'] == true) {
      if (_hasPromo && r['promoError'] != null) { final e = r['promoError'].toString(); _clearPromo(); return 'Promo code removed: $e'; }
      if (r['quote'] is Map) _serverQuote = Map<String, dynamic>.from(r['quote']);
      return null;
    }
    if (r['status'] == 0 && _hasPromo) return 'No connection — the promo code could not be verified. Please try again or remove it.';
    if (r['status'] == 404 || r['status'] == 0) return null;
    return (r['error'] ?? 'Could not verify your order').toString();
  }

  Future<void> _pay() async {
    _touch();
    final problem = await _serverCheck();
    if (!mounted) return;
    if (problem != null) {
      await showDialog(context: context, builder: (dctx) => AlertDialog(
          backgroundColor: PT.c.panel,
          title: Text('Please check your order', style: TextStyle(color: PT.c.text)),
          content: Text(problem, style: TextStyle(color: PT.c.textMute)),
          actions: [TextButton(onPressed: () => Navigator.pop(dctx), child: const Text('OK'))]));
      if (mounted) setState(() {});
      return;
    }
    double tip = 0;
    Map<String, dynamic> pay = {'method': 'card'};
    // Server numbers win when we have them (promo/tax rounding identical to the stored order).
    final q = _serverQuote;
    double d(String k, double fallback) => q != null && q[k] is num ? (q[k] as num).toDouble() : fallback;
    final lt = _totals;
    final t = (sub: d('subtotal', lt.sub), discount: d('discount', lt.discount), tax: d('tax', lt.tax), total: d('total', lt.total));
    if (_preview) {
      tip = 0;
    } else {
      final res = await showDialog<Map<String, dynamic>>(context: context, barrierColor: PT.c.overlay,
          builder: (_) => _KioskPayment(number: _number, total: t.total));
      if (res == null || !mounted) return;
      tip = (res['tip'] ?? 0.0) as double;
      pay = res;
    }
    final body = <String, dynamic>{
      'number': _number, 'type': _orderType, 'orderType': _orderType == 'dinein' ? 'DINE_IN' : 'TAKEOUT',
      'customer': 'Walk-in', 'customerName': 'Walk-in', 'note': '',
      'subtotal': t.sub, 'tax': t.tax, 'tip': tip, 'total': t.total + tip,
      if (_hasPromo && t.discount > 0) ...{'promoCode': _promoCode, 'discount': t.discount},
      'paymentMethod': 'card', 'cardLast4': pay['cardLast4'] ?? '', 'cardType': pay['cardType'] ?? '', 'authCode': pay['authCode'] ?? '',
      'items': _apiLines,
    };
    if (!_preview) {
      // Card is already charged: post, retry once, never lose the ticket silently.
      var r = await Api.instance.createKioskOrder(body);
      if (r['ok'] != true) r = await Api.instance.createKioskOrder(body);
      if (r['ok'] != true) debugPrint('kiosk order post failed: ${r['error']}');
    }
    if (!mounted) return;
    setState(() { _done = true; _doneNumber = _number; });
    _doneTimer?.cancel();
    _doneTimer = Timer(_doneAfter, () { if (mounted && _done) _reset(); });
  }

  void _reset() {
    _doneTimer?.cancel();
    setState(() { _lines.clear(); _clearPromo(); _orderType = 'togo'; _activeCat = 'all'; _search = ''; _done = false; _number = OrderCounter.next(); });
    _touch();
  }

  @override
  Widget build(BuildContext context) {
    final c = PT.c;
    if (_loading) return Scaffold(backgroundColor: c.bg, body: Center(child: CircularProgressIndicator(color: c.primary)));
    if (_done) return _doneScreen(c);
    final portrait = MediaQuery.of(context).size.height >= MediaQuery.of(context).size.width;
    // Category bar is a HORIZONTAL top bar in BOTH orientations (like the online
    // order page). Cart stays at the bottom (portrait) or right (landscape).
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _touch(),
      child: Scaffold(backgroundColor: c.bg, body: SafeArea(child: Stack(children: [
        Column(children: [
          _catBar(c),
          Expanded(child: portrait
              ? Column(children: [Expanded(child: _menuArea(c)), _cart(c, portrait)])
              : Row(children: [Expanded(child: _menuArea(c)), _cart(c, portrait)])),
        ]),
        // hidden admin hotspot (top-left)
        Positioned(top: 0, left: 0, child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _secretTap,
            child: const SizedBox(width: 64, height: 64))),
      ]))),
    );
  }

  Widget _catBar(PosColors c) {
    final cats = [
      const MenuCategory('all', 'All', '🍱'),
      if (_hasPopular) const MenuCategory('popular', 'Popular', '⭐'),
      ...repo.categories.where((x) => x.id != 'topping'),
    ];
    return Container(
      width: double.infinity, // full-bleed on wide screens (chips never define the bar width)
      decoration: BoxDecoration(color: c.panel, border: Border(bottom: BorderSide(color: c.border))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [for (final cat in cats) _catBtn(c, cat)]),
      ),
    );
  }

  Widget _catBtn(PosColors c, MenuCategory cat) {
    final active = _search.isEmpty && _activeCat == cat.id;
    return GestureDetector(
      onTap: () => setState(() { _activeCat = cat.id; _search = ''; }),
      child: Container(
        margin: const EdgeInsets.only(right: 10),
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 18),
        decoration: BoxDecoration(color: active ? c.primary : c.card, borderRadius: BorderRadius.circular(999),
            border: Border.all(color: active ? c.primary : c.border),
            boxShadow: active ? [BoxShadow(color: c.primaryD, offset: const Offset(0, 3))] : null),
        child: Text(cat.name, // text only — no emoji icon
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: active ? c.bg : c.text)),
      ),
    );
  }

  Widget _typeSeg(PosColors c) {
    Widget b(String id, String label, IconData icon) {
      final on = _orderType == id;
      return GestureDetector(
        onTap: () => setState(() => _orderType = id),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(color: on ? c.primary : Colors.transparent, borderRadius: BorderRadius.circular(999)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 16, color: on ? c.bg : c.textMute), const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: on ? c.bg : c.textMute)),
          ]),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(999), border: Border.all(color: c.border)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [b('dinein', 'Dine in', Icons.restaurant), b('togo', 'To go', Icons.shopping_bag_outlined)]),
    );
  }

  Widget _menuArea(PosColors c) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 8), child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, runSpacing: 10, spacing: 12,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            const BrandMark(size: 44, radius: 12), const SizedBox(width: 12),
            Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('Order Now', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: c.text)),
              Text('Tap an item to customize, then pay at the kiosk.', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: c.textMute, fontWeight: FontWeight.w600)),
            ])),
          ]),
          Row(mainAxisSize: MainAxisSize.min, children: [
            _typeSeg(c), const SizedBox(width: 12),
            // 220 wide, but gives way on narrow screens (phones) instead of overflowing
            Flexible(child: SizedBox(width: 220, child: PInput(hintText: '🔍  Search menu', onChanged: (v) => setState(() => _search = v)))),
          ]),
        ],
      )),
      Expanded(child: LayoutBuilder(builder: (context, box) {
        final cols = box.maxWidth >= 1400 ? 3 : box.maxWidth >= 900 ? 2 : 1; // card NGANG giống online
        final items = _visible;
        if (items.isEmpty) {
          return Center(child: Text(_search.isNotEmpty ? 'No items match "$_search"' : 'No items in this category',
              style: TextStyle(color: c.textDim, fontWeight: FontWeight.w700)));
        }
        return GridView.builder(
          padding: const EdgeInsets.all(16),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols, crossAxisSpacing: 14, mainAxisSpacing: 14, mainAxisExtent: 132),
          itemCount: items.length,
          itemBuilder: (_, i) => _tile(c, items[i]),
        );
      })),
    ]);
  }

  // Card NGANG giống trang order online: info trái, ẢNH VUÔNG phải chạm 3 cạnh,
  // bấm card → mở item sheet (món không có option → vào giỏ ngay).
  Widget _tile(PosColors c, MenuItem p) {
    final inCart = _lines.any((l) => l.item.id == p.id);
    final sold = !p.sellable;
    Widget photo() {
      final fallback = Container(
          decoration: BoxDecoration(gradient: gradientFor(p.name)),
          alignment: Alignment.center, child: Text(p.icon, style: const TextStyle(fontSize: 42)));
      final url = p.imageUrl.isNotEmpty ? p.imageUrl : kDefaultItemImage;
      return AspectRatio(aspectRatio: 1,
          child: Image.network(url, fit: BoxFit.cover, errorBuilder: (ctx, e, st) => fallback));
    }
    return GestureDetector(
      onTap: sold ? null : () => _select(p),
      child: Opacity(opacity: sold ? .5 : 1, child: Container(
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE5E7EB)),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .05), blurRadius: 10, offset: const Offset(0, 3))]),
        clipBehavior: Clip.antiAlias,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: Color(0xFF14181F)))),
                if (p.popular) Padding(padding: const EdgeInsets.only(left: 6), child: _badge('HOT', const Color(0xFFFB7185), Colors.white)),
                if (inCart) Padding(padding: const EdgeInsets.only(left: 6), child: _badge('Added', const Color(0xFF16A34A), Colors.white)),
              ]),
              if (p.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 5),
                  child: Text(p.description, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF6B7280), height: 1.45))),
              const Spacer(),
              Text(sold ? 'Sold out' : money(p.price),
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: sold ? const Color(0xFFDC2626) : const Color(0xFF14181F))),
            ]))),
          photo(),
        ]),
      )),
    );
  }

  Widget _badge(String t, Color bg, Color fg) => Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(t, style: TextStyle(color: fg, fontSize: 10, fontWeight: FontWeight.w900)));

  Widget _cart(PosColors c, bool portrait) {
    final t = _totals;
    final count = _lines.fold(0, (s, l) => s + l.qty);
    final stale = _lines.any((l) => !_sellable(l));
    return Container(
      width: portrait ? null : 360,
      height: portrait ? 340 : null, // +40 (2026-12) for the promo row; cart list keeps room for ~2 lines
      decoration: BoxDecoration(color: c.panel, border: Border(
          left: portrait ? BorderSide.none : BorderSide(color: c.border),
          top: portrait ? BorderSide(color: c.border) : BorderSide.none)),
      child: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 8), child: Row(children: [
          Expanded(child: Text('Your Order #$_number', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: c.text))),
          Text(_orderType == 'dinein' ? 'Dine in' : 'To go', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: c.textMute)),
          if (count > 0) Padding(padding: const EdgeInsets.only(left: 8), child: _badge('$count', c.primary, c.bg)),
        ])),
        Expanded(child: _lines.isEmpty
            ? Center(child: Text('Tap a menu item to start.', style: TextStyle(color: c.textDim, fontWeight: FontWeight.w700)))
            : ListView(padding: const EdgeInsets.symmetric(horizontal: 12), children: [for (final l in _lines) _cartItem(c, l)])),
        Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))), child: Column(children: [
          // Promo code row — same codes as the online order page (Store Dashboard › Promotions).
          if (_lines.isNotEmpty) GestureDetector(onTap: _promoDialog, behavior: HitTestBehavior.opaque, child: Container(
            height: 32, margin: const EdgeInsets.only(bottom: 6), padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: _hasPromo ? c.green : c.border)),
            child: Row(children: [
              Expanded(child: Text(_hasPromo ? '🎟️ $_promoCode applied' : '🎟️ Add promo code', overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _hasPromo ? c.green : c.text))),
              Text(_hasPromo ? 'Change' : 'Add', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: c.primary)),
            ]))),
          _subRow(c, 'Subtotal', money(t.sub), false),
          if (t.discount > 0) _subRow(c, 'Promo $_promoCode', '−${money(t.discount)}', false, color: c.green),
          _subRow(c, 'Tax', money(t.tax), false),
          _subRow(c, 'Total', money(t.total), true),
          if (stale) Padding(padding: const EdgeInsets.only(top: 6),
              child: Text('An item in your order is sold out — please remove it.', style: TextStyle(color: c.red, fontSize: 12, fontWeight: FontWeight.w700))),
          const SizedBox(height: 12),
          Row(children: [
            if (_lines.isNotEmpty) ...[
              PButton(const Text('Clear'), variant: PBtnVariant.ghost, size: PBtnSize.lg, onPressed: () => setState(() { _lines.clear(); _clearPromo(); })),
              const SizedBox(width: 10),
            ],
            Expanded(child: PButton(const Text('Pay Now'), size: PBtnSize.lg, expand: true, onPressed: (_lines.isEmpty || stale) ? null : _pay)),
          ]),
        ])),
      ]),
    );
  }

  Widget _cartItem(PosColors c, KioskLine l) {
    final sold = !_sellable(l);
    final editable = repo.groupsFor(l.item).isNotEmpty;
    return GestureDetector(
      onTap: editable && !sold ? () => _edit(l) : null,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(12),
            border: sold ? Border.all(color: c.red) : null),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(l.item.name, style: TextStyle(fontWeight: FontWeight.w900, color: c.text,
                  decoration: sold ? TextDecoration.lineThrough : null))),
              if (sold) Padding(padding: const EdgeInsets.only(left: 6), child: _badge('SOLD OUT', c.redA, c.red)),
            ]),
            if (l.summary.isNotEmpty) Text(l.summary, style: TextStyle(fontSize: 11, color: c.textMute, fontWeight: FontWeight.w700)),
            if (l.notes.isNotEmpty) Text('"${l.notes}"', style: TextStyle(fontSize: 11, color: c.primary, fontWeight: FontWeight.w700)),
            if (editable && !sold) Text('Tap to edit', style: TextStyle(fontSize: 10, color: c.textDim, fontWeight: FontWeight.w700)),
          ])),
          if (sold)
            TextButton(onPressed: () => _qty(l, 0), child: Text('Remove', style: TextStyle(color: c.red, fontWeight: FontWeight.w800)))
          else Row(children: [
            _qbtn(c, '−', () => _qty(l, l.qty - 1)),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text('${l.qty}', style: TextStyle(fontWeight: FontWeight.w900, color: c.text))),
            _qbtn(c, '+', () => _qty(l, l.qty + 1)),
          ]),
          const SizedBox(width: 8),
          Text(money(l.lineTotal), style: TextStyle(fontWeight: FontWeight.w900, color: c.text)),
        ]),
      ),
    );
  }

  Widget _qbtn(PosColors c, String s, VoidCallback onTap) => GestureDetector(onTap: onTap,
      child: Container(width: 28, height: 28, alignment: Alignment.center,
          decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle),
          child: Text(s, style: TextStyle(color: c.bg, fontWeight: FontWeight.w900, fontSize: 16))));

  Widget _subRow(PosColors c, String k, String v, bool big, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(k, style: TextStyle(fontWeight: big ? FontWeight.w900 : FontWeight.w700, fontSize: big ? 18 : 14, color: color ?? (big ? c.text : c.textMute))),
          Text(v, style: TextStyle(fontWeight: big ? FontWeight.w900 : FontWeight.w700, fontSize: big ? 18 : 14, color: color ?? (big ? c.primary : c.textMute))),
        ]),
      );

  Widget _doneScreen(PosColors c) {
    return Scaffold(backgroundColor: c.bg, body: Center(child: Container(
      width: 420, padding: const EdgeInsets.all(40),
      decoration: BoxDecoration(color: c.panel, borderRadius: BorderRadius.circular(24), border: Border.all(color: c.border)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 80, height: 80, alignment: Alignment.center,
            decoration: BoxDecoration(color: c.cyan, shape: BoxShape.circle, boxShadow: [BoxShadow(color: c.cyanD, offset: const Offset(0, 5))]),
            child: const Text('✓', style: TextStyle(fontSize: 44, color: Colors.white, fontWeight: FontWeight.w900))),
        const SizedBox(height: 18),
        Text('Order received', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: c.text)),
        Text('#$_doneNumber', style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900, color: c.primary)),
        const SizedBox(height: 8),
        Text(_orderType == 'dinein' ? 'We\'ll bring it to you — please take a seat.' : 'Your ticket was sent to the counter.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: c.textMute, fontWeight: FontWeight.w700)),
        const SizedBox(height: 24),
        PButton(const Text('New Order'), size: PBtnSize.lg, onPressed: _reset),
        const SizedBox(height: 10),
        Text('Returns to the menu automatically', style: TextStyle(fontSize: 11, color: c.textDim, fontWeight: FontWeight.w600)),
      ]),
    )));
  }
}

/// "Still there?" prompt — pops `true` (keep) on tap, `false` when the countdown ends.
class _StillThere extends StatefulWidget {
  final int seconds;
  const _StillThere({required this.seconds});
  @override
  State<_StillThere> createState() => _StillThereState();
}

class _StillThereState extends State<_StillThere> {
  late int _left = widget.seconds;
  Timer? _t;
  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _left--);
      if (_left <= 0) { _t?.cancel(); Navigator.of(context).pop(false); }
    });
  }
  @override
  void dispose() { _t?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final c = PT.c;
    return Dialog(backgroundColor: Colors.transparent, child: Container(
      width: 420, padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: c.panel, borderRadius: BorderRadius.circular(18)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Still there?', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: c.text)),
        const SizedBox(height: 8),
        Text('Your order will be cleared in $_left s.', style: TextStyle(fontSize: 14, color: c.textMute, fontWeight: FontWeight.w700)),
        const SizedBox(height: 20),
        PButton(const Text("I'm still here"), size: PBtnSize.lg, expand: true, onPressed: () => Navigator.of(context).pop(true)),
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text('Start over', style: TextStyle(color: c.textMute, fontWeight: FontWeight.w700))),
      ]),
    ));
  }
}

// === Kiosk payment (tip + PAX) ===
class _KioskPayment extends StatefulWidget {
  final int number;
  final double total;
  const _KioskPayment({required this.number, required this.total});
  @override
  State<_KioskPayment> createState() => _KioskPaymentState();
}

class _KioskPaymentState extends State<_KioskPayment> {
  final List<int> _tips = const [15, 18, 20, 25];
  double _tip = 0;
  final _custom = TextEditingController();
  bool _started = false, _busy = false;
  PaxResult? _result;
  String _termMode = 'tcp', _termIp = '', _termSerial = '';
  int _termPort = 10009, _termTimeout = 60000;

  @override
  void initState() {
    super.initState();
    Api.instance.getSettings().then((s) {
      final settings = Map<String, dynamic>.from(s['settings'] ?? {});
      final pay = Map<String, dynamic>.from(settings['payment'] ?? {});
      // Kiosk Setup can point Pay Now at its OWN PAX terminal; when disabled the
      // kiosk keeps using the POS Payment Settings terminal (previous behavior).
      final kioskPax = Map<String, dynamic>.from(Map<String, dynamic>.from(settings['kiosk'] ?? {})['kioskPax'] ?? {});
      final src = kioskPax['enabled'] == true ? kioskPax : pay;
      if (mounted) {
        setState(() {
          _termMode = (src['connectionMode'] ?? 'tcp').toString();
          _termIp = (src['ip'] ?? '').toString();
          _termPort = int.tryParse('${src['port'] ?? 10009}') ?? 10009;
          _termSerial = (src['terminalSerial'] ?? '').toString();
          _termTimeout = int.tryParse('${src['timeoutMs'] ?? 60000}') ?? 60000;
        });
      }
    });
  }

  double get _tipAmount => _custom.text.isNotEmpty ? (double.tryParse(_custom.text) ?? 0) : _tip;

  Future<void> _send() async {
    setState(() { _started = true; _busy = true; _result = null; });
    try {
      final r = await Pax.sale(amount: widget.total + _tipAmount, connectionMode: _termMode,
          host: _termIp.isEmpty ? null : _termIp, port: _termPort, timeout: _termTimeout,
          terminalSerial: _termSerial, refNum: 'K${widget.number}');
      if (!mounted) return;
      setState(() { _busy = false; _result = r; });
    } catch (_) { if (mounted) setState(() { _busy = false; _result = PaxResult(approved: false, message: 'Terminal error'); }); }
  }

  @override
  Widget build(BuildContext context) {
    final c = PT.c;
    final t = (total: widget.total);
    // Simulated (no terminal configured) must not count as a real paid sale.
    final simulated = _result?.simulated == true;
    final approved = _result?.approved == true && !simulated;
    return Dialog(backgroundColor: Colors.transparent, insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560),
        child: Container(padding: const EdgeInsets.all(26),
          decoration: BoxDecoration(color: c.panel, borderRadius: BorderRadius.circular(18)),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Pay Now', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: c.text)),
            Text('Order #${widget.number}', style: TextStyle(fontSize: 13, color: c.textMute, fontWeight: FontWeight.w800)),
            Container(margin: const EdgeInsets.symmetric(vertical: 14), padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(12)),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Text('Order total', style: TextStyle(fontWeight: FontWeight.w800, color: c.text)),
                  Text(money(t.total), style: TextStyle(fontSize: 30, color: c.primary, fontWeight: FontWeight.w900)),
                ])),
            if (!_started) ...[
              Text('ADD TIP', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: c.textMute, letterSpacing: 1)),
              const SizedBox(height: 8),
              Row(children: [for (final p in _tips) ...[Expanded(child: GestureDetector(
                onTap: () => setState(() { _custom.clear(); _tip = (t.total * p / 100); }),
                child: Container(margin: const EdgeInsets.only(right: 8), padding: const EdgeInsets.symmetric(vertical: 14), alignment: Alignment.center,
                    decoration: BoxDecoration(color: (_custom.text.isEmpty && _tip == (t.total * p / 100)) ? c.primary : c.card, borderRadius: BorderRadius.circular(12)),
                    child: Column(children: [Text('$p%', style: TextStyle(fontWeight: FontWeight.w900, color: (_custom.text.isEmpty && _tip == (t.total * p / 100)) ? c.bg : c.text)),
                      Text(money(t.total * p / 100), style: TextStyle(fontSize: 11, color: (_custom.text.isEmpty && _tip == (t.total * p / 100)) ? c.bg : c.textMute))])),
              ))]]),
              const SizedBox(height: 10),
              PField(label: 'Custom tip amount', child: PInput(controller: _custom, hintText: '0.00', keyboardType: TextInputType.number, onChanged: (_) => setState(() => _tip = 0))),
              Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10)),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Text('Total with tip', style: TextStyle(fontWeight: FontWeight.w800, color: c.text)),
                    Text(money(t.total + _tipAmount), style: TextStyle(fontWeight: FontWeight.w900, color: c.text)),
                  ])),
              const SizedBox(height: 12),
              PButton(const Text('Pay Now'), size: PBtnSize.lg, expand: true, onPressed: _send),
            ],
            if (_started && !approved) ...[
              if (_busy) Container(margin: const EdgeInsets.only(top: 8), padding: const EdgeInsets.all(24), alignment: Alignment.center,
                  decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(14)),
                  child: Column(children: [
                    Container(width: 64, height: 64, alignment: Alignment.center, decoration: BoxDecoration(color: c.yellow, shape: BoxShape.circle), child: const Text('💳', style: TextStyle(fontSize: 28))),
                    const SizedBox(height: 12),
                    Text('Waiting for card', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: c.text)),
                    Text('Insert, tap, or swipe', style: TextStyle(fontSize: 12, color: c.textMute, fontWeight: FontWeight.w700)),
                  ])),
              if (!_busy && _result != null) ...[
                Container(margin: const EdgeInsets.only(top: 12), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: c.redA, borderRadius: BorderRadius.circular(12)),
                    child: Text(simulated
                        ? 'Card terminal not set up on this device — cannot charge cards. Set it up in Settings.'
                        : 'Declined: ${_result!.message}', style: TextStyle(color: c.red, fontWeight: FontWeight.w800))),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: PButton(const Text('Back'), variant: PBtnVariant.ghost, expand: true, onPressed: () => setState(() { _started = false; _result = null; }))),
                  if (!simulated) const SizedBox(width: 10),
                  if (!simulated) Expanded(child: PButton(const Text('Try Again'), expand: true, onPressed: _send)),
                ]),
              ],
            ],
            if (approved) ...[
              Container(margin: const EdgeInsets.only(top: 8), padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: const Color(0x1F4ADE80), borderRadius: BorderRadius.circular(12)),
                  child: Row(children: [
                    Text('✓', style: TextStyle(fontSize: 30, color: c.green, fontWeight: FontWeight.w900)),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Payment approved', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: c.text)),
                      Text('${_result!.cardType} ••${_result!.cardLast4} · ${money(t.total + _tipAmount)}', style: TextStyle(fontSize: 12, color: c.textMute, fontWeight: FontWeight.w800)),
                    ])),
                  ])),
              const SizedBox(height: 12),
              PButton(const Text('Show Order Number'), expand: true, onPressed: () => Navigator.of(context).pop({'method': 'card', 'tip': _tipAmount,
                'cardLast4': _result!.cardLast4, 'cardType': _result!.cardType, 'authCode': _result!.authCode})),
            ],
          ]),
        ),
      ),
    );
  }
}
