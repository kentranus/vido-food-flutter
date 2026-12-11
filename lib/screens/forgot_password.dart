import 'package:flutter/material.dart';
import '../api.dart';
import '../ui/pos_theme.dart';
import '../ui/pos_widgets.dart';

/// Forgot password — 2 steps, same dark card as CloudLoginScreen.
///  1. Email → server emails a 6-digit reset code (valid 15 minutes).
///  2. Code + new password → `/api/auth/reset-password` → back to sign-in.
/// Pops with the email on success so the login form can prefill it.
class ForgotPasswordScreen extends StatefulWidget {
  final String initialEmail;
  /// QA/preview: start on step 2 without sending anything.
  final bool startAtCode;
  const ForgotPasswordScreen({super.key, this.initialEmail = '', this.startAtCode = false});
  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  late final _email = TextEditingController(text: widget.initialEmail);
  final _code = TextEditingController();
  final _pw1 = TextEditingController();
  final _pw2 = TextEditingController();
  late int _step = widget.startAtCode ? 2 : 1;
  bool _busy = false;
  String _error = '';
  String _info = '';

  @override
  void dispose() {
    _email.dispose(); _code.dispose(); _pw1.dispose(); _pw2.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Enter the restaurant email you sign in with.');
      return;
    }
    setState(() { _busy = true; _error = ''; _info = ''; });
    final r = await Api.instance.forgotPassword(email);
    if (!mounted) return;
    if (r['offline'] == true) {
      setState(() { _busy = false; _error = 'No internet connection. Check the network and try again.'; });
      return;
    }
    setState(() {
      _busy = false;
      _step = 2;
      _info = 'If that email is registered, a 6-digit code has been sent. It expires in 15 minutes.';
    });
  }

  Future<void> _reset() async {
    final code = _code.text.trim();
    if (code.length != 6 || int.tryParse(code) == null) {
      setState(() => _error = 'Enter the 6-digit code from the email.');
      return;
    }
    if (_pw1.text.length < 6) {
      setState(() => _error = 'New password must be at least 6 characters.');
      return;
    }
    if (_pw1.text != _pw2.text) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    setState(() { _busy = true; _error = ''; });
    final r = await Api.instance.resetPassword(_email.text, code, _pw1.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r['ok'] != true) {
      setState(() => _error = r['offline'] == true
          ? 'No internet connection. Check the network and try again.'
          : (r['error'] ?? 'Could not reset password').toString());
      return;
    }
    Navigator.of(context).pop(_email.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final c = PT.c;
    return Scaffold(
      backgroundColor: c.bg,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Container(
            width: 420,
            decoration: BoxDecoration(
              color: c.panel,
              border: Border.all(color: c.border),
              borderRadius: BorderRadius.circular(18),
              boxShadow: [BoxShadow(color: c.shadow, blurRadius: 60, offset: const Offset(0, 20))],
            ),
            padding: const EdgeInsets.all(26),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                const BrandMark(size: 56, radius: 16),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text('Reset password', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: c.text)),
                  const SizedBox(height: 2),
                  Text(_step == 1 ? 'Step 1 of 2 — your email' : 'Step 2 of 2 — code & new password',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textMute)),
                ])),
              ]),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Text(
                  _step == 1
                      ? 'Enter your restaurant email. We will email you a 6-digit code to set a new password.'
                      : 'Check your inbox for the 6-digit code, then choose a new password (at least 6 characters).',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.textMute, height: 1.4)),
              ),
              if (_step == 1)
                PField(label: 'Restaurant email', child: PInput(
                  controller: _email, hintText: 'owner@restaurant.com', autofocus: true,
                  keyboardType: TextInputType.emailAddress, onSubmitted: (_) => _sendCode())),
              if (_step == 2) ...[
                PField(label: 'Email', child: PInput(controller: _email, keyboardType: TextInputType.emailAddress)),
                PField(label: '6-digit code', hint: 'From the email we just sent.', child: PInput(
                  controller: _code, hintText: '123456', autofocus: true, keyboardType: TextInputType.number)),
                PField(label: 'New password', child: PInput(controller: _pw1, hintText: '••••••••', obscure: true)),
                PField(label: 'Confirm new password', child: PInput(
                  controller: _pw2, hintText: '••••••••', obscure: true, onSubmitted: (_) => _reset())),
              ],
              if (_info.isNotEmpty)
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(color: c.primaryA, borderRadius: BorderRadius.circular(10)),
                  child: Text(_info, style: TextStyle(color: c.text, fontSize: 12, fontWeight: FontWeight.w700, height: 1.4)),
                ),
              if (_error.isNotEmpty)
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(color: c.redA, borderRadius: BorderRadius.circular(10)),
                  child: Text(_error, style: TextStyle(color: c.red, fontSize: 12, fontWeight: FontWeight.w800)),
                ),
              const SizedBox(height: 6),
              PButton(
                _busy
                    ? Row(mainAxisSize: MainAxisSize.min, children: [
                        SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: c.bg)),
                        const SizedBox(width: 8), Text(_step == 1 ? 'Sending…' : 'Updating…'),
                      ])
                    : Text(_step == 1 ? 'Send code' : 'Set new password'),
                size: PBtnSize.lg, expand: true,
                onPressed: _busy ? null : (_step == 1 ? _sendCode : _reset),
              ),
              if (_step == 2)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: GestureDetector(
                    onTap: _busy ? null : () => setState(() { _step = 1; _error = ''; _info = ''; }),
                    child: Text("Didn't get a code? Send again",
                        textAlign: TextAlign.center,
                        style: TextStyle(color: c.primary, fontWeight: FontWeight.w800, fontSize: 13)),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: GestureDetector(
                  onTap: _busy ? null : () => Navigator.of(context).pop(),
                  child: Text('Back to sign in',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.textMute, fontWeight: FontWeight.w800, fontSize: 12)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
