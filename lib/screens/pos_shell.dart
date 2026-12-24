import 'package:flutter/material.dart';
import '../api.dart';
import '../services/staff_store.dart';
import '../pos/order_view.dart';
import '../pos/online_orders.dart';
import '../pos/order_models.dart' show money;
import '../pos/settings_screen.dart';
import '../pos/reports_screen.dart';
import '../pos/history_screen.dart';
import '../pos/operations_screen.dart';
import '../ui/pos_theme.dart';
import '../ui/pos_widgets.dart';

/// App Shell — faithful port of React App.jsx TopBar + content router.
/// Top bar: brand · "Menu" dropdown (16 items, 2-col grid) · Payment pill ·
/// theme toggle · user menu (Sign out / Unlink). Content switches by `view`.
/// (Content screens are rebuilt one-by-one in later steps; unbuilt views show
/// a dark placeholder so the shell chrome can be reviewed on its own.)
class PosShell extends StatefulWidget {
  final Staff staff;
  final VoidCallback onLogout;
  final VoidCallback onUnlink;
  final VoidCallback onEnterKiosk;
  final String? previewSlug; // web preview only — see OrderView.previewSlug
  /// App-level online-orders controller (lives in RootGate so the chime and
  /// incoming-order alerts also work on the PIN lock screen). When null the
  /// shell creates and owns its own — previews/tests keep working unchanged.
  final OnlineOrdersController? ctrl;
  const PosShell({super.key, required this.staff, required this.onLogout, required this.onUnlink, required this.onEnterKiosk, this.previewSlug, this.ctrl});
  @override
  State<PosShell> createState() => _PosShellState();
}

class _NavItem {
  final String id, label, desc, view;
  final String? tab;
  final IconData icon;
  const _NavItem(this.id, this.label, this.desc, this.icon, this.view, [this.tab]);
}

const List<_NavItem> _navItems = [
  _NavItem('sell', 'Sell / Order Entry', 'Create tickets and take payment', Icons.shopping_cart, 'sell'),
  _NavItem('board', 'Online Orders', 'Incoming web & kiosk orders board', Icons.assignment, 'board'),
  _NavItem('kiosk', 'Kiosk Mode', 'Customer self-order screen', Icons.desktop_windows, 'kiosk'),
  _NavItem('operations', 'Operations', 'Queue, closeout, refunds, devices', Icons.insights, 'operations'),
  _NavItem('orders', 'Order History', 'Look up completed receipts', Icons.receipt_long, 'orders'),
  _NavItem('reports', 'Reports', 'Sales, tender mix, staff totals', Icons.bar_chart, 'reports'),
  _NavItem('menu', 'Menu Items', 'Items, categories, pricing', Icons.restaurant, 'settings', 'menu'),
  _NavItem('staff', 'Staff & PINs', 'Cashier and manager access', Icons.people, 'settings', 'staff'),
  _NavItem('pax', 'Payment Settings', 'Card payment connection', Icons.credit_card, 'settings', 'pax'),
  _NavItem('hardware', 'Cash Drawer', 'Drawer/printer hardware setup', Icons.point_of_sale, 'settings', 'hardware'),
  _NavItem('display', 'Customer Display', 'Owner/customer screen setup', Icons.tv, 'settings', 'display'),
  _NavItem('hub', 'Kiosk / Online Orders', 'Connect kiosks and website orders to POS', Icons.wifi, 'settings', 'hub'),
  _NavItem('device', 'Device Mode', 'Run this tablet as POS or Kiosk', Icons.devices, 'settings', 'device'),
  _NavItem('shop', 'Shop Info', 'Receipt header, tax, branch info', Icons.store, 'settings', 'shop'),
  _NavItem('settings', 'System Settings', 'Version and diagnostics', Icons.settings, 'settings', 'about'),
  _NavItem('support', 'Daily Ops', 'Use reports and order history for closeout', Icons.support_agent, 'reports'),
];

const Map<String, String> _viewLabels = {
  'sell': 'Sell', 'board': 'Online', 'kiosk': 'Kiosk', 'operations': 'Ops',
  'orders': 'Orders', 'reports': 'Reports', 'settings': 'Settings',
};

class _PosShellState extends State<PosShell> {
  String _view = 'sell';
  String _settingsTab = 'pax';
  bool _menuOpen = false;
  bool _userMenuOpen = false;
  bool _panelOpen = false;
  late final OnlineOrdersController ctrl = widget.ctrl ?? OnlineOrdersController();
  bool get _ownsCtrl => widget.ctrl == null;

  @override
  void initState() {
    super.initState();
    if (_ownsCtrl) {
      ctrl.start();
    } else {
      OnlineOrdersController.active = ctrl;
    }
  }

  @override
  void dispose() {
    if (_ownsCtrl) ctrl.dispose();
    super.dispose();
  }

  void _openView(String view, [String? tab]) {
    setState(() { _view = view; if (tab != null) _settingsTab = tab; _menuOpen = false; });
  }

  @override
  Widget build(BuildContext context) {
    // Whole subtree rebuilds when the theme is toggled.
    return ValueListenableBuilder<bool>(
      valueListenable: PT.isDark,
      builder: (context, _, _) {
        final c = PT.c;
        return Scaffold(
          backgroundColor: c.bg,
          body: Stack(children: [
            Column(children: [
              _topBar(c),
              Expanded(child: _content(c)),
            ]),
            // click-outside overlay for open dropdowns / panel
            if (_menuOpen || _userMenuOpen || _panelOpen)
              Positioned.fill(child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => setState(() { _menuOpen = false; _userMenuOpen = false; _panelOpen = false; }),
              )),
            // slide-in "Incoming orders" panel (hybrid — handle online/kiosk fast)
            _incomingPanel(c),
            if (_menuOpen) _mainMenu(c),
            if (_userMenuOpen) _userMenu(c),
            // Full-screen takeover for the front NEW online order (any view).
            AnimatedBuilder(animation: ctrl, builder: (context, _) {
              final o = ctrl.queue.isNotEmpty ? ctrl.queue.first : null;
              if (o == null) return const SizedBox.shrink();
              return Positioned.fill(child: NewOrderTakeover(key: ValueKey(o.id), ctrl: ctrl, order: o));
            }),
          ]),
        );
      },
    );
  }

  // ----------------------------------------------------------------- top bar
  Widget _topBar(PosColors c) {
    return LayoutBuilder(builder: (context, box) {
      // phones / narrow windows: icon-only pills, store name truncates — same
      // controls, nothing overflows.
      final narrow = box.maxWidth < 700;
      return Container(
      padding: EdgeInsets.symmetric(horizontal: narrow ? 12 : 20, vertical: 12),
      decoration: BoxDecoration(color: c.panel, border: Border(bottom: BorderSide(color: c.border))),
      child: Row(children: [
        // brand
        const BrandMark(size: 46, radius: 12),
        const SizedBox(width: 12),
        Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(Api.instance.storeName.isEmpty ? 'Vido Food' : Api.instance.storeName, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: c.text)),
          Text('', style: TextStyle(fontSize: 11, color: c.textMute, fontWeight: FontWeight.w700)),
        ])),
        if (!narrow) const Spacer() else const SizedBox(width: 8),
        // Menu button (brand gradient)
        GestureDetector(
          onTap: () => setState(() { _menuOpen = !_menuOpen; _userMenuOpen = false; }),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              gradient: c.primaryG, borderRadius: BorderRadius.circular(12),
              boxShadow: [BoxShadow(color: const Color(0xFFFF9500).withValues(alpha: 0.45), blurRadius: 16, offset: const Offset(0, 4))],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.menu, size: 18, color: c.bg),
              if (!narrow) ...[
                const SizedBox(width: 8),
                Text('Menu', style: TextStyle(color: c.bg, fontWeight: FontWeight.w900, fontSize: 14)),
              ],
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
                child: Text(_viewLabels[_view] ?? 'POS', style: TextStyle(color: c.bg, fontSize: 11, fontWeight: FontWeight.w800)),
              ),
            ]),
          ),
        ),
        if (!narrow) const Spacer() else const SizedBox(width: 8),
        // payment pill (terminal status — wired with the PAX screen later)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: c.redA, borderRadius: BorderRadius.circular(999)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.wifi_off, size: 12, color: c.red),
            if (!narrow) ...[
              const SizedBox(width: 5),
              Text('Payment Offline', style: TextStyle(color: c.red, fontWeight: FontWeight.w800, fontSize: 12)),
            ],
          ]),
        ),
        const SizedBox(width: 8),
        // incoming-orders bell + pending badge → slide-in panel (hybrid)
        AnimatedBuilder(animation: ctrl, builder: (context, _) {
          final pending = ctrl.orders.length;
          final newCount = ctrl.queue.length;
          return GestureDetector(
            onTap: () => setState(() { _panelOpen = !_panelOpen; _menuOpen = false; _userMenuOpen = false; }),
            child: Stack(clipBehavior: Clip.none, children: [
              Container(width: 36, height: 36, alignment: Alignment.center,
                  decoration: BoxDecoration(color: c.card, shape: BoxShape.circle),
                  child: Icon(Icons.notifications, size: 18, color: pending > 0 ? c.primary : c.textMute)),
              if (pending > 0) Positioned(top: -4, right: -4, child: Container(
                constraints: const BoxConstraints(minWidth: 18), height: 18, alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(color: newCount > 0 ? const Color(0xFFFF6A00) : c.green, shape: BoxShape.rectangle, borderRadius: BorderRadius.circular(999)),
                child: Text('$pending', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w900)),
              )),
            ]),
          );
        }),
        const SizedBox(width: 8),
        // theme toggle
        _circleBtn(c, PT.isDark.value ? Icons.dark_mode : Icons.light_mode, () => PT.toggle()),
        const SizedBox(width: 8),
        // user button
        GestureDetector(
          onTap: () => setState(() { _userMenuOpen = !_userMenuOpen; _menuOpen = false; }),
          child: Container(
            padding: const EdgeInsets.fromLTRB(5, 5, 12, 5),
            decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(999), border: Border.all(color: c.border)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              _avatar(c, widget.staff, 30),
              if (!narrow) ...[
                const SizedBox(width: 9),
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(widget.staff.name, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: c.text)),
                  Text(widget.staff.role, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800,
                      color: widget.staff.isManager ? c.primary : c.textMute)),
                ]),
              ],
            ]),
          ),
        ),
      ]),
    );
    });
  }

  Widget _circleBtn(PosColors c, IconData icon, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(width: 32, height: 32, alignment: Alignment.center,
            decoration: BoxDecoration(color: c.card, shape: BoxShape.circle),
            child: Icon(icon, size: 16, color: c.text)),
      );

  Widget _avatar(PosColors c, Staff s, double size) {
    final initials = s.name.trim().split(RegExp(r'\s+')).map((w) => w.isNotEmpty ? w[0] : '').take(2).join().toUpperCase();
    return Container(
      width: size, height: size, alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: s.isManager ? c.primaryG : null,
        color: s.isManager ? null : c.blue,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Text(initials.isEmpty ? '?' : initials,
          style: TextStyle(color: s.isManager ? c.bg : Colors.white, fontWeight: FontWeight.w900, fontSize: size * 0.4)),
    );
  }

  // ----------------------------------------------------------------- dropdowns
  Widget _mainMenu(PosColors c) {
    return Positioned(
      top: 70, left: 0, right: 0,
      child: Center(
        child: Container(
          width: 620, constraints: const BoxConstraints(maxWidth: double.infinity),
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: c.panel, border: Border.all(color: c.border), borderRadius: BorderRadius.circular(14),
            boxShadow: [BoxShadow(color: c.shadow, blurRadius: 50, offset: const Offset(0, 18))],
          ),
          child: GridView.count(
            crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 4.3,
            children: [for (final it in _navItems) _menuItem(c, it)],
          ),
        ),
      ),
    );
  }

  Widget _menuItem(PosColors c, _NavItem it) {
    final active = _view == it.view && (it.tab == null || it.tab == 'pax');
    return GestureDetector(
      onTap: () => _openView(it.view, it.tab),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: active ? c.primaryA : c.card,
          border: Border.all(color: active ? c.primary : c.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(children: [
          Container(width: 34, height: 34, alignment: Alignment.center,
              decoration: BoxDecoration(color: c.panel, borderRadius: BorderRadius.circular(8)),
              child: Icon(it.icon, size: 18, color: c.primary)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(it.label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: c.text)),
            const SizedBox(height: 2),
            Text(it.desc, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.textMute, height: 1.25)),
          ])),
        ]),
      ),
    );
  }

  Widget _userMenu(PosColors c) {
    final s = widget.staff;
    return Positioned(
      top: 64, right: 20,
      child: Container(
        width: 220,
        decoration: BoxDecoration(
          color: c.panel, border: Border.all(color: c.border), borderRadius: BorderRadius.circular(12),
          boxShadow: [BoxShadow(color: c.shadow, blurRadius: 30, offset: const Offset(0, 10))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.all(14), color: c.card,
            child: Row(children: [
              _avatar(c, s, 48),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(s.name, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: c.text)),
                Text(s.role, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
                    color: s.isManager ? c.primary : c.textMute)),
                const SizedBox(height: 4),
                Text('Flutter build', style: TextStyle(fontSize: 10, color: c.textDim, fontWeight: FontWeight.w700)),
              ])),
            ]),
          ),
          if (Api.instance.storeName.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
              child: Row(children: [
                Icon(Icons.store, size: 12, color: c.textMute), const SizedBox(width: 6),
                Expanded(child: Text(Api.instance.storeName, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: c.textMute))),
              ]),
            ),
          _userMenuItem(c, Icons.logout, 'Sign out', () { setState(() => _userMenuOpen = false); widget.onLogout(); }),
          Divider(height: 1, color: c.border),
          _userMenuItem(c, Icons.wifi_off, 'Unlink device', () async {
            setState(() => _userMenuOpen = false);
            final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
              backgroundColor: c.panel,
              title: Text('Unlink device?', style: TextStyle(color: c.text)),
              content: Text('Unlink this device from the restaurant? You will need to sign in again.', style: TextStyle(color: c.textMute)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancel', style: TextStyle(color: c.textMute))),
                TextButton(onPressed: () => Navigator.pop(context, true), child: Text('Unlink', style: TextStyle(color: c.red, fontWeight: FontWeight.w900))),
              ],
            ));
            if (ok == true) widget.onUnlink();
          }, color: c.red),
        ]),
      ),
    );
  }

  Widget _userMenuItem(PosColors c, IconData icon, String label, VoidCallback onTap, {Color? color}) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(children: [
            Icon(icon, size: 14, color: color ?? c.text), const SizedBox(width: 8),
            Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color ?? c.text)),
          ]),
        ),
      );

  // ------------------------------------------------ incoming orders panel (5b)
  Widget _incomingPanel(PosColors c) {
    const w = 360.0;
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 220), curve: Curves.easeOut,
      top: 0, bottom: 0, right: _panelOpen ? 0 : -w, width: w,
      child: Material(
        color: c.panel, elevation: 16,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 14),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Incoming orders', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: c.text)),
                Text('Online & kiosk · handle without leaving Sell', style: TextStyle(fontSize: 11, color: c.textMute, fontWeight: FontWeight.w600)),
              ])),
              GestureDetector(onTap: () => setState(() => _panelOpen = false),
                  child: Icon(Icons.close, size: 20, color: c.textMute)),
            ]),
          ),
          Expanded(child: AnimatedBuilder(animation: ctrl, builder: (context, _) {
            final list = ctrl.orders;
            if (list.isEmpty) {
              return Center(child: Padding(padding: const EdgeInsets.all(24),
                  child: Text('No incoming orders.\nOnline & kiosk orders appear here.', textAlign: TextAlign.center,
                      style: TextStyle(color: c.textDim, fontWeight: FontWeight.w700))));
            }
            return ListView(padding: const EdgeInsets.all(12), children: [for (final o in list) _panelCard(c, o)]);
          })),
          Padding(padding: const EdgeInsets.all(12), child: PButton(const Text('Open full board'), variant: PBtnVariant.ghost, expand: true,
              onPressed: () => setState(() { _panelOpen = false; _view = 'board'; }))),
        ]),
      ),
    );
  }

  Widget _panelCard(PosColors c, OnlineOrder o) {
    final col = columnOf(o.status, o.source) ?? 'new';
    final sm = sourceMeta(o.source);
    return Container(
      margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(color: sm.color, borderRadius: BorderRadius.circular(6)),
              child: Text(sm.label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 10))),
          const SizedBox(width: 8),
          Text('#${o.number ?? o.id}', style: TextStyle(fontWeight: FontWeight.w900, color: c.text)),
          const Spacer(),
          Text(money(o.total), style: TextStyle(fontWeight: FontWeight.w900, color: c.text)),
        ]),
        const SizedBox(height: 6),
        Text(o.items.map((i) => '${i.quantity}× ${i.name}').join(', '), maxLines: 2, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textMute)),
        const SizedBox(height: 10),
        if (col == 'new') Row(children: [
          Expanded(child: _pBtn(c, 'Reject', c.red, c.redA, () => ctrl.reject(o, 'Too busy'))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: _pBtn(c, 'Accept (15m)', c.bg, c.green, () => ctrl.accept(o, 15), filled: true)),
        ])
        else if (col == 'preparing') _pBtn(c, 'Mark ready', c.bg, c.primary, () => ctrl.markReady(o), filled: true)
        else _pBtn(c, 'Complete', c.bg, c.green, () => ctrl.complete(o), filled: true),
      ]),
    );
  }

  // Menu › Kiosk Mode: same switch as Settings › Device Mode (confirm → onEnterKiosk).
  Widget _kioskModeView(PosColors c) {
    return Center(child: Container(
      width: 460, padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(color: c.panel, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.border)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Icon(Icons.desktop_windows, size: 44, color: c.primary),
        const SizedBox(height: 12),
        Text('Kiosk Mode', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: c.text)),
        const SizedBox(height: 8),
        Text('Turn this tablet into a customer self-order kiosk. Customers pick items, pay on the card terminal, and the ticket goes straight to the counter.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 13, height: 1.5, fontWeight: FontWeight.w600, color: c.textMute)),
        const SizedBox(height: 18),
        PButton(const Text('Switch to Kiosk mode'), expand: true, size: PBtnSize.lg, onPressed: () async {
          final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
            backgroundColor: c.panel,
            content: Text('Switch to Kiosk mode? Customers will self-order.', style: TextStyle(color: c.text)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Cancel', style: TextStyle(color: c.textMute))),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Switch', style: TextStyle(color: c.primary, fontWeight: FontWeight.w900))),
            ],
          ));
          if (ok == true) widget.onEnterKiosk();
        }),
        const SizedBox(height: 12),
        Text('To return to POS: tap the top-left corner of the kiosk menu 5 times within 3 seconds, then enter a manager PIN.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12, height: 1.5, fontWeight: FontWeight.w600, color: c.textDim)),
      ]),
    ));
  }

  Widget _pBtn(PosColors c, String label, Color fg, Color bg, VoidCallback onTap, {bool filled = false}) => GestureDetector(
        onTap: onTap,
        child: Container(padding: const EdgeInsets.symmetric(vertical: 10), alignment: Alignment.center,
            decoration: BoxDecoration(color: filled ? bg : bg, borderRadius: BorderRadius.circular(10),
                border: filled ? null : Border.all(color: fg)),
            child: Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w900, fontSize: 13))),
      );

  // ----------------------------------------------------------------- content
  Widget _content(PosColors c) {
    // Faithfully-rebuilt views render for real; the rest show a placeholder.
    if (_view == 'sell') return OrderView(staff: widget.staff, previewSlug: widget.previewSlug);
    if (_view == 'board') return OrdersBoard(ctrl: ctrl);
    if (_view == 'reports') return const ReportsScreen();
    if (_view == 'orders') return const HistoryScreen();
    if (_view == 'operations') return const OperationsScreen();
    if (_view == 'settings') {
      return SettingsScreen(key: ValueKey(_settingsTab), initialTab: _settingsTab, onEnterKiosk: widget.onEnterKiosk);
    }
    if (_view == 'kiosk') return _kioskModeView(c); // was a placeholder — now the real switch
    // Each remaining view is rebuilt in a later step. Until then, a dark
    // placeholder keeps the shell consistent and shows what's coming.
    final label = {
      'sell': 'Sell / Order Entry', 'board': 'Online Orders', 'kiosk': 'Kiosk Mode',
      'operations': 'Operations', 'orders': 'Order History', 'reports': 'Reports',
      'settings': 'Settings · $_settingsTab',
    }[_view] ?? _view;
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.build_circle_outlined, size: 48, color: c.textDim),
        const SizedBox(height: 12),
        Text(label, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: c.text)),
        const SizedBox(height: 6),
        Text('Đang dựng lại màn này theo bản React ở bước kế tiếp.',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.textMute)),
      ]),
    );
  }
}
