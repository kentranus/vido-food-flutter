import 'package:flutter/material.dart';
import '../menu.dart';
import '../ui/pos_theme.dart';
import '../ui/pos_widgets.dart';
import 'order_models.dart' show money, gradientFor;

/// Kiosk item sheet — ADDITIVE. Mirrors the online order page item modal:
/// real photo + description, modifier groups from the menu (Required/Optional,
/// choose-1 / up-to-N, option priceDelta, sold-out options disabled), quantity
/// and a note. POS keeps its own `CustomizeSheet` untouched.

class KioskChoice {
  final String groupId, groupName, optionId, optionName;
  final double priceDelta;
  const KioskChoice({required this.groupId, required this.groupName, required this.optionId, required this.optionName, required this.priceDelta});
  Map<String, dynamic> toJson() => {
        'groupId': groupId, 'groupName': groupName, 'optionId': optionId,
        'optionName': optionName, 'name': optionName, 'priceDelta': priceDelta,
      };
}

class KioskLine {
  final String id;
  final MenuItem item;
  int qty;
  List<KioskChoice> choices;
  String notes;
  KioskLine({required this.id, required this.item, this.qty = 1, List<KioskChoice>? choices, this.notes = ''})
      : choices = choices ?? [];
  double get unit => item.price + choices.fold(0.0, (s, c) => s + c.priceDelta);
  double get lineTotal => unit * qty;
  String get summary => choices.map((c) => c.optionName).join(', ');
  /// Same item + same options + same note → merge quantities instead of a new row.
  bool sameAs(KioskLine o) =>
      item.id == o.item.id && notes == o.notes &&
      choices.map((c) => c.optionId).join('|') == o.choices.map((c) => c.optionId).join('|');
  /// Server line (online-order contract): itemId + quantity + modifiers[{optionId..}] + notes,
  /// plus display snapshots so older servers / boards still show names + totals.
  Map<String, dynamic> toApi() => {
        'itemId': item.id, 'quantity': qty, 'qty': qty, 'notes': notes,
        'nameSnapshot': item.name, 'name': item.name, 'category': item.category,
        'priceSnapshot': item.price, 'lineTotal': lineTotal,
        'modifiers': choices.map((c) => c.toJson()).toList(),
      };
}

/// Returns the groups that still need a choice (Required but nothing picked).
List<ModGroup> missingRequired(List<ModGroup> groups, List<KioskChoice> picked) =>
    [for (final g in groups) if (g.required && !picked.any((c) => c.groupId == g.id)) g];

class KioskItemSheet extends StatefulWidget {
  final MenuItem item;
  final List<ModGroup> groups;
  final KioskLine? initial; // editing an existing cart line
  const KioskItemSheet({super.key, required this.item, required this.groups, this.initial});
  @override
  State<KioskItemSheet> createState() => _KioskItemSheetState();
}

class _KioskItemSheetState extends State<KioskItemSheet> {
  late final List<KioskChoice> _picked = List.of(widget.initial?.choices ?? const []);
  late int _qty = widget.initial?.qty ?? 1;
  late final _note = TextEditingController(text: widget.initial?.notes ?? '');

  double get _unit => widget.item.price + _picked.fold(0.0, (s, c) => s + c.priceDelta);
  List<ModGroup> get _missing => missingRequired(widget.groups, _picked);

  void _toggle(ModGroup g, ModOption o) {
    setState(() {
      final on = _picked.any((c) => c.optionId == o.id);
      if (g.single) {
        _picked.removeWhere((c) => c.groupId == g.id);
        if (!on || g.required) _picked.add(_choice(g, o));
        return;
      }
      if (on) { _picked.removeWhere((c) => c.optionId == o.id); return; }
      final count = _picked.where((c) => c.groupId == g.id).length;
      if (g.maxSelect > 0 && count >= g.maxSelect) return; // cap reached
      _picked.add(_choice(g, o));
    });
  }

  KioskChoice _choice(ModGroup g, ModOption o) =>
      KioskChoice(groupId: g.id, groupName: g.name, optionId: o.id, optionName: o.name, priceDelta: o.priceDelta);

  @override
  Widget build(BuildContext context) {
    final c = PT.c;
    final p = widget.item;
    final missing = _missing;
    final size = MediaQuery.of(context).size;
    return Dialog(
      backgroundColor: Colors.transparent, insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: size.height * .92),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: c.panel, borderRadius: BorderRadius.circular(18)),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _photo(p),
            Flexible(child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Text(p.name, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: c.text))),
                  const SizedBox(width: 12),
                  Text(money(p.price), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text)),
                ]),
                if (p.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6),
                    child: Text(p.description, style: TextStyle(fontSize: 14, color: c.textMute, height: 1.4))),
                for (final g in widget.groups) _group(c, g),
                _label(c, 'SPECIAL INSTRUCTIONS'),
                PInput(controller: _note, hintText: 'e.g. no onions, extra sauce', capitalization: TextCapitalization.sentences),
                const SizedBox(height: 8),
              ]),
            )),
            Container(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                if (missing.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10),
                    child: Text('Please choose: ${missing.map((g) => g.name).join(', ')}',
                        style: TextStyle(color: c.red, fontWeight: FontWeight.w700, fontSize: 13))),
                Row(children: [
                  _qtyStepper(c),
                  const SizedBox(width: 14),
                  Expanded(child: PButton(
                    Text(widget.initial == null ? 'Add to Order · ${money(_unit * _qty)}' : 'Update · ${money(_unit * _qty)}'),
                    size: PBtnSize.lg, expand: true,
                    onPressed: missing.isNotEmpty ? null : () => Navigator.of(context).pop(KioskLine(
                      id: widget.initial?.id ?? 'K${DateTime.now().microsecondsSinceEpoch}',
                      item: p, qty: _qty, choices: List.of(_picked), notes: _note.text.trim())),
                  )),
                ]),
                TextButton(onPressed: () => Navigator.of(context).pop(), child: Text('Cancel', style: TextStyle(color: c.textMute, fontWeight: FontWeight.w700))),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _photo(MenuItem p) {
    final fallback = Container(height: 170, decoration: BoxDecoration(gradient: gradientFor(p.name)),
        alignment: Alignment.center, child: Text(p.icon, style: const TextStyle(fontSize: 72)));
    final url = p.imageUrl.isNotEmpty ? p.imageUrl : kDefaultItemImage;
    return SizedBox(height: 170, child: Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback));
  }

  Widget _group(PosColors c, ModGroup g) {
    final count = _picked.where((x) => x.groupId == g.id).length;
    final done = count >= (g.required ? 1 : 0) && count > 0;
    final hint = g.single ? 'Choose 1' : (g.maxSelect > 0 ? 'Up to ${g.maxSelect}' : 'Choose any');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(top: 18, bottom: 8), child: Row(children: [
        Text(g.name.toUpperCase(), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: c.textMute, letterSpacing: 1)),
        const SizedBox(width: 8),
        Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(999),
                color: g.required ? (done ? const Color(0x2622C55E) : const Color(0x26EF4444)) : c.card),
            child: Text(g.required ? (done ? '✓ Selected' : 'Required') : 'Optional',
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800,
                    color: g.required ? (done ? c.green : c.red) : c.textMute))),
        const SizedBox(width: 8),
        Text(hint, style: TextStyle(fontSize: 11.5, color: c.textDim, fontWeight: FontWeight.w600)),
      ])),
      for (final o in g.options) _option(c, g, o),
    ]);
  }

  Widget _option(PosColors c, ModGroup g, ModOption o) {
    final on = _picked.any((x) => x.optionId == o.id);
    final sold = !o.sellable;
    return GestureDetector(
      onTap: sold ? null : () => _toggle(g, o),
      behavior: HitTestBehavior.opaque,
      child: Opacity(opacity: sold ? .45 : 1, child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: on ? c.primaryA : c.card, borderRadius: BorderRadius.circular(12),
            border: Border.all(color: on ? c.primary : c.border, width: on ? 1.5 : 1)),
        child: Row(children: [
          Container(width: 22, height: 22, alignment: Alignment.center,
              decoration: BoxDecoration(shape: g.single ? BoxShape.circle : BoxShape.rectangle,
                  borderRadius: g.single ? null : BorderRadius.circular(6),
                  color: on ? c.primary : Colors.transparent, border: Border.all(color: on ? c.primary : c.textDim, width: 2)),
              child: on ? Icon(Icons.check, size: 15, color: c.bg) : null),
          const SizedBox(width: 12),
          Expanded(child: Text(o.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.text))),
          if (sold) Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(color: const Color(0x26EF4444), borderRadius: BorderRadius.circular(6)),
              child: Text('Sold out', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: c.red))),
          if (o.priceDelta != 0) Text('${o.priceDelta > 0 ? '+' : '−'}${money(o.priceDelta.abs())}',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.textMute)),
        ]),
      )),
    );
  }

  Widget _qtyStepper(PosColors c) => Container(
        decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(999), border: Border.all(color: c.border)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(onPressed: _qty > 1 ? () => setState(() => _qty--) : null, icon: Icon(Icons.remove, color: c.text)),
          Text('$_qty', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: c.text)),
          IconButton(onPressed: _qty < 20 ? () => setState(() => _qty++) : null, icon: Icon(Icons.add, color: c.text)),
        ]),
      );

  Widget _label(PosColors c, String t) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(t, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: c.textMute, letterSpacing: 1)),
      );
}
