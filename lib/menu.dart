import 'api.dart';

/// Default item image (VIDO placeholder) shown anywhere an item has no photo —
/// online, POS, Kiosk. Single hosted WebP so it stays in sync everywhere.
const String kDefaultItemImage = 'https://order.vidofood.com/brand/item-default.webp';

class MenuCategory {
  final String id;
  final String name;
  final String icon;
  const MenuCategory(this.id, this.name, [this.icon = '🍽️']);
}

class ModOption {
  final String id, name;
  final double priceDelta;
  final bool available, is86d; // additive: option-level sold out (online page parity)
  ModOption(this.id, this.name, this.priceDelta, {this.available = true, this.is86d = false});
  bool get sellable => available && !is86d;
}

class ModGroup {
  final String id, name;
  final List<ModOption> options;
  final int minSelect, maxSelect; // additive: Required (min>=1) / single (max==1) / multi
  ModGroup(this.id, this.name, this.options, {this.minSelect = 0, this.maxSelect = 1});
  bool get required => minSelect >= 1;
  bool get single => maxSelect == 1;
}

class MenuItem {
  final String id, name, icon, category;
  final double price;
  final bool available, is86d, popular;
  final List<String> modifierGroupIds;
  final String imageUrl;     // ảnh thật (hiện trên kiosk + online)
  final String description;  // mô tả (hiện trên kiosk + online)
  MenuItem({
    required this.id,
    required this.name,
    required this.icon,
    required this.category,
    required this.price,
    required this.available,
    required this.is86d,
    required this.popular,
    required this.modifierGroupIds,
    this.imageUrl = '',
    this.description = '',
  });
  bool get sellable => available && !is86d;
}

/// Loads the live menu + tax rate from the shared backend.
class MenuRepo {
  List<MenuCategory> categories = [];
  List<MenuItem> items = [];
  Map<String, ModGroup> groups = {};
  Map<String, dynamic> raw = {}; // full menu JSON, for lossless round-trip (86 toggle)
  double taxRate = 0;
  bool loaded = false;

  static double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0);

  Future<void> load() async {
    final m = await Api.instance.getMenu();
    if (m['ok'] == true && m['menu'] != null) {
      _parse(Map<String, dynamic>.from(m['menu']));
    }
    final s = await Api.instance.getSettings();
    if (s['ok'] == true) {
      taxRate = _d(Map<String, dynamic>.from(s['settings'] ?? {})['shop']?['taxRate']);
    }
    loaded = true;
  }

  /// Additive (web preview / QA): load a store's PUBLIC menu by slug — same
  /// payload the online order page uses (no auth). `categoryId`/`basePrice`
  /// are mapped onto the POS field names so every screen renders unchanged.
  Future<void> loadPublic(String slug) async {
    final m = await Api.instance.getPublicMenu(slug);
    if (m['ok'] == true && m['menu'] != null) {
      final menu = Map<String, dynamic>.from(m['menu']);
      menu['items'] = ((menu['items'] ?? []) as List).map((e) {
        final i = Map<String, dynamic>.from(e);
        return {...i, 'category': i['category'] ?? i['categoryId'], 'price': i['price'] ?? i['basePrice']};
      }).toList();
      _parse(menu);
      taxRate = _d(m['taxRate']);
    }
    loaded = true;
  }

  void _parse(Map<String, dynamic> menu) {
    {
      raw = menu;
      categories = ((menu['categories'] ?? []) as List)
          .map((c) => MenuCategory((c['id'] ?? '').toString(), (c['name'] ?? '').toString(), (c['icon'] ?? '🍽️').toString()))
          .toList();
      items = ((menu['items'] ?? []) as List).map((e) {
        final i = Map<String, dynamic>.from(e);
        return MenuItem(
          id: (i['id'] ?? '').toString(),
          name: (i['name'] ?? '').toString(),
          icon: (i['icon'] ?? '🍵').toString(),
          category: (i['category'] ?? '').toString(),
          price: _d(i['price']),
          available: i['available'] != false,
          is86d: i['is86d'] == true,
          popular: i['popular'] == true,
          modifierGroupIds: ((i['modifierGroupIds'] ?? []) as List).map((x) => x.toString()).toList(),
          imageUrl: (i['imageUrl'] ?? '').toString(),
          description: (i['description'] ?? '').toString(),
        );
      }).toList();
      groups = {
        for (final g in ((menu['modifierGroups'] ?? []) as List).map((e) => Map<String, dynamic>.from(e)))
          (g['id'] ?? '').toString(): ModGroup(
            (g['id'] ?? '').toString(),
            (g['name'] ?? '').toString(),
            ((g['options'] ?? []) as List)
                .map((o) => ModOption((o['id'] ?? '').toString(), (o['name'] ?? '').toString(), _d(o['priceDelta']),
                    available: o['available'] != false, is86d: o['is86d'] == true))
                .toList(),
            minSelect: int.tryParse('${g['minSelect'] ?? 0}') ?? 0,
            maxSelect: int.tryParse('${g['maxSelect'] ?? 1}') ?? 1,
          ),
      };
    }
  }

  /// Modifier groups attached to an item, in the item's own order (missing ids skipped).
  List<ModGroup> groupsFor(MenuItem item) =>
      [for (final id in item.modifierGroupIds) if (groups[id] != null) groups[id]!];

  List<Map<String, dynamic>> get rawItems => List<Map<String, dynamic>>.from(((raw['items'] ?? []) as List).map((e) => Map<String, dynamic>.from(e)));

  /// Persist the full menu (lossless) after caller edits raw['items'], then reload models.
  Future<bool> _saveAndReload() async {
    final r = await Api.instance.saveMenu({
      'categories': raw['categories'] ?? [],
      'items': raw['items'] ?? [],
      'modifierGroups': raw['modifierGroups'] ?? [],
    });
    if (r['ok'] == true) await load();
    return r['ok'] == true;
  }

  Future<bool> upsertItem(Map<String, dynamic> item) async {
    final list = (raw['items'] ?? (raw['items'] = [])) as List;
    final id = (item['id'] ?? '').toString();
    final idx = list.indexWhere((e) => (e['id'] ?? '').toString() == id);
    if (idx >= 0) {
      list[idx] = {...Map<String, dynamic>.from(list[idx]), ...item};
    } else {
      list.add({'icon': '🍵', 'available': true, 'is86d': false, 'modifierGroupIds': ['mg-size', 'mg-sugar', 'mg-ice', 'mg-toppings'], ...item});
    }
    return _saveAndReload();
  }

  List<Map<String, dynamic>> get rawCategories =>
      List<Map<String, dynamic>>.from(((raw['categories'] ?? []) as List).map((e) => Map<String, dynamic>.from(e)));

  /// Replace categories (add/rename/delete/reorder) and persist losslessly.
  Future<bool> saveCategories(List<Map<String, dynamic>> cats) async {
    raw['categories'] = cats;
    return _saveAndReload();
  }

  Future<bool> deleteItem(String id) async {
    final list = (raw['items'] ?? []) as List;
    list.removeWhere((e) => (e['id'] ?? '').toString() == id);
    return _saveAndReload();
  }

  /// Toggle "86 / sold out" for an item and persist the full menu (lossless).
  Future<bool> set86(String itemId, bool is86d) async {
    final rawItems = (raw['items'] ?? []) as List;
    for (final it in rawItems) {
      if ((it['id'] ?? '').toString() == itemId) it['is86d'] = is86d;
    }
    final idx = items.indexWhere((i) => i.id == itemId);
    if (idx >= 0) {
      final old = items[idx];
      items[idx] = MenuItem(id: old.id, name: old.name, icon: old.icon, category: old.category,
          price: old.price, available: old.available, is86d: is86d, popular: old.popular, modifierGroupIds: old.modifierGroupIds);
    }
    final r = await Api.instance.saveMenu({
      'categories': raw['categories'] ?? [],
      'items': rawItems,
      'modifierGroups': raw['modifierGroups'] ?? [],
    });
    return r['ok'] == true;
  }
}

/// One line in the counter cart.
class CartLine {
  final MenuItem item;
  int qty;
  final List<ModOption> mods; // chosen options across groups
  String note;
  CartLine(this.item, {this.qty = 1, List<ModOption>? mods, this.note = ''}) : mods = mods ?? [];
  double get unit => item.price + mods.fold(0.0, (s, m) => s + m.priceDelta);
  double get lineTotal => unit * qty;
  String get modText => mods.map((m) => m.name).join(', ');
}
