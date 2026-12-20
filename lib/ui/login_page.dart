import 'package:material_ui/material_ui.dart';

import '../tv/tv.dart';

import '../app_model.dart';
import '../xtream/xtream_exception.dart';
import 'theme.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({
    required this.model,
    this.profile,
    this.adding = false,
    super.key,
  });

  final AppModel model;

  /// Gesetzt, wenn ein vorhandenes Profil geändert wird.
  final Profile? profile;

  /// Ein weiteres Profil wird angelegt.
  final bool adding;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late final _name = TextEditingController(text: widget.profile?.name);
  late final _server = TextEditingController(text: widget.profile?.server);
  late final _user = TextEditingController(text: widget.profile?.username);
  late final _password = TextEditingController(
    text: switch (widget.profile) {
      final profile? => widget.model.passwordOf(profile.id),
      null => null,
    },
  );

  /// Als eigene Seite geöffnet, also mit Weg zurück.
  bool get _sub => widget.adding || widget.profile != null;
  bool _busy = false;
  bool _hidden = true;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _server.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  /// Wird ein kompletter M3U-Link eingefügt, wandern Name und Passwort gleich
  /// in ihre Felder.
  void _splitLink(String text) {
    final query = Uri.tryParse(text.trim())?.queryParameters;
    final user = query?['username'];
    final password = query?['password'];
    if (user != null) _user.text = user;
    if (password != null) _password.text = password;
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_server.text.trim().isEmpty ||
        _user.text.trim().isEmpty ||
        _password.text.trim().isEmpty) {
      setState(() => _error = 'Bitte alle drei Felder ausfüllen.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final navigator = Navigator.of(context);
      final sub = _sub;
      await widget.model.saveProfile(
        id: widget.profile?.id,
        name: _name.text,
        server: _server.text,
        username: _user.text,
        password: _password.text,
      );
      if (sub && mounted) navigator.pop();
    } on XtreamException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object {
      if (mounted) setState(() => _error = 'Anmeldung nicht möglich.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: _sub
        ? AppBar(
            title: Text(widget.adding ? 'Neues Profil' : 'Profil bearbeiten'),
          )
        : null,
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Center(child: Image.asset('assets/logo.png', width: 260)),
              const Text(
                'Filme und Serien aus deinem Xtream-Zugang speichern.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textMuted),
              ),
              TvInput(
                builder: (node, focus) => TextField(
                  focusNode: node,
                  autofocus: focus,
                  controller: _name,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Profilname (freiwillig)',
                    prefixIcon: Icon(Icons.badge_outlined),
                  ),
                ),
              ),
              TvInput(
                autofocus: true,
                builder: (node, focus) => TextField(
                  focusNode: node,
                  autofocus: focus,
                  controller: _server,
                  onChanged: _splitLink,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Server-Adresse',
                    hintText: 'http://anbieter.example:8080',
                    prefixIcon: Icon(Icons.dns_outlined),
                  ),
                ),
              ),
              TvInput(
                builder: (node, focus) => TextField(
                  focusNode: node,
                  autofocus: focus,
                  controller: _user,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Benutzername',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
              ),
              TvInput(
                builder: (node, focus) => TextField(
                  focusNode: node,
                  autofocus: focus,
                  controller: _password,
                  obscureText: _hidden,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: 'Passwort',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      tooltip: _hidden ? 'Anzeigen' : 'Verbergen',
                      icon: Icon(
                        _hidden ? Icons.visibility : Icons.visibility_off,
                      ),
                      onPressed: () => setState(() => _hidden = !_hidden),
                    ),
                  ),
                ),
              ),
              if (_error != null)
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.error),
                ),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(
                  _busy
                      ? 'Anmelden …'
                      : widget.profile != null
                      ? 'Speichern'
                      : 'Anmelden',
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
