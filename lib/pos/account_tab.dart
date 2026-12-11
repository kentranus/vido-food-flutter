import 'package:flutter/material.dart';
import '../api.dart';
import '../ui/pos_theme.dart';
import '../ui/pos_widgets.dart';

/// Settings → Account: the signed-in owner/staff profile (name, email) and
/// change-password, backed by `/api/me/profile` and `/api/me/password`.
/// Pure addition — nothing else in Settings changes.
class AccountTab extends StatefulWidget {
  /// QA/preview: skip the network refresh and show the given account.
  final Map<String, dynamic>? previewAccount;
  const AccountTab({super.key, this.previewAccount});
  @override
  State<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends State<AccountTab> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _cur = TextEditingController();
  final _pw1 = TextEditingController();
  final _pw2 = TextEditingController();
  bool _savingProfile = false;
  bool _savingPw = false;
  String _profileMsg = '';
  bool _profileOk = true;
  String _pwMsg = '';
  bool _pwOk = true;

  @override
  void initState() {
    super.initState();
    _fill(widget.previewAccount ?? Api.instance.account);
    if (widget.previewAccount == null) _refresh();
  }

  @override
  void dispose() {
    _name.dispose(); _email.dispose(); _cur.dispose(); _pw1.dispose(); _pw2.dispose();
    super.dispose();
  }

  void _fill(Map<String, dynamic>? a) {
    _name.text = (a?['name'] ?? '').toString();
    _email.text = (a?['email'] ?? '').toString();
  }

  Future<void> _refresh() async {
    final j = await Api.instance.fetchMe();
    if (!mounted || j['ok'] != true) return;
    setState(() => _fill(Api.instance.account));
  }

  Future<void> _saveProfile() async {
    final name = _name.text.trim();
    final email = _email.text.trim();
    if (name.isEmpty) { setState(() { _profileOk = false; _profileMsg = 'Name cannot be empty.'; }); return; }
    if (!email.contains('@')) { setState(() { _profileOk = false; _profileMsg = 'Enter a valid email.'; }); return; }
    setState(() { _savingProfile = true; _profileMsg = ''; });
    final r = await Api.instance.updateProfile(name: name, email: email);
    if (!mounted) return;
    setState(() {
      _savingProfile = false;
      _profileOk = r['ok'] == true;
      _profileMsg = _profileOk
          ? 'Profile saved. Use the new email next time you sign in.'
          : (r['offline'] == true ? 'No internet connection.' : (r['error'] ?? 'Could not save profile').toString());
    });
  }

  Future<void> _changePassword() async {
    if (_cur.text.isEmpty) { setState(() { _pwOk = false; _pwMsg = 'Enter your current password.'; }); return; }
    if (_pw1.text.length < 6) { setState(() { _pwOk = false; _pwMsg = 'New password must be at least 6 characters.'; }); return; }
    if (_pw1.text != _pw2.text) { setState(() { _pwOk = false; _pwMsg = 'New passwords do not match.'; }); return; }
    setState(() { _savingPw = true; _pwMsg = ''; });
    final r = await Api.instance.changePassword(_cur.text, _pw1.text);
    if (!mounted) return;
    setState(() {
      _savingPw = false;
      _pwOk = r['ok'] == true;
      _pwMsg = _pwOk
          ? 'Password updated.'
          : (r['offline'] == true ? 'No internet connection.' : (r['error'] ?? 'Could not change password').toString());
      if (_pwOk) { _cur.clear(); _pw1.clear(); _pw2.clear(); }
    });
  }

  Widget _msg(PosColors c, String m, bool ok) => m.isEmpty
      ? const SizedBox.shrink()
      : Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: ok ? c.primaryA : c.redA, borderRadius: BorderRadius.circular(10)),
          child: Text(m, style: TextStyle(color: ok ? c.text : c.red, fontSize: 12, fontWeight: FontWeight.w800)),
        );

  Widget _label(PosColors c, String t) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 10),
        child: Text(t.toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: c.textMute, letterSpacing: .5)));

  @override
  Widget build(BuildContext context) {
    final c = PT.c;
    final role = widget.previewAccount?['role']?.toString() ?? Api.instance.accountRole;
    final roleLabel = switch (role) {
      'STORE_OWNER' => 'Owner',
      'STAFF' => 'Staff',
      '' => '—',
      _ => role,
    };
    return ListView(padding: const EdgeInsets.all(24), children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Text('Account', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: c.text))),
      Text('This is the restaurant account this device is linked to. Changes apply to the web dashboard too.',
          style: TextStyle(color: c.textMute, fontWeight: FontWeight.w600, fontSize: 13, height: 1.5)),

      _label(c, 'Profile'),
      Row(children: [
        Expanded(child: PField(label: 'Name', child: PInput(controller: _name, capitalization: TextCapitalization.words))),
        const SizedBox(width: 14),
        Expanded(child: PField(label: 'Email (sign-in)', child: PInput(controller: _email, keyboardType: TextInputType.emailAddress))),
      ]),
      Row(children: [
        Expanded(child: PField(label: 'Role', child: _readonly(c, roleLabel))),
        const SizedBox(width: 14),
        Expanded(child: PField(label: 'Restaurant', child: _readonly(c, Api.instance.storeName.isEmpty ? '—' : Api.instance.storeName))),
      ]),
      _msg(c, _profileMsg, _profileOk),
      Align(
        alignment: Alignment.centerLeft,
        child: PButton(Text(_savingProfile ? 'Saving…' : 'Save profile'), onPressed: _savingProfile ? null : _saveProfile)),

      _label(c, 'Change password'),
      PField(label: 'Current password', child: PInput(controller: _cur, hintText: '••••••••', obscure: true)),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: PField(label: 'New password', hint: 'At least 6 characters.',
            child: PInput(controller: _pw1, hintText: '••••••••', obscure: true))),
        const SizedBox(width: 14),
        Expanded(child: PField(label: 'Confirm new password',
            child: PInput(controller: _pw2, hintText: '••••••••', obscure: true, onSubmitted: (_) => _changePassword()))),
      ]),
      _msg(c, _pwMsg, _pwOk),
      Align(
        alignment: Alignment.centerLeft,
        child: PButton(Text(_savingPw ? 'Updating…' : 'Update password'),
            variant: PBtnVariant.secondary, onPressed: _savingPw ? null : _changePassword)),
      const SizedBox(height: 8),
      Text('Forgot your password? Sign out of this device and use "Forgot password?" on the sign-in screen.',
          style: TextStyle(color: c.textDim, fontWeight: FontWeight.w600, fontSize: 12, height: 1.5)),
    ]);
  }

  Widget _readonly(PosColors c, String v) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: c.card.withValues(alpha: .5),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.border),
        ),
        child: Text(v, style: TextStyle(color: c.textMute, fontSize: 14, fontWeight: FontWeight.w700)),
      );
}
