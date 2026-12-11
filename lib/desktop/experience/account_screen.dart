import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../cloud/azonne_account.dart';
import '../../cloud/sync_coordinator.dart';
import '../../cloud/guest_import.dart';
import 'desktop_experience.dart';
import 'settings_hub.dart';

const _avatars = <String, (IconData, String)>{
  'sun': (Icons.wb_sunny_outlined, 'Sonne'),
  'moon': (Icons.dark_mode_outlined, 'Mond'),
  'star': (Icons.star_outline_rounded, 'Stern'),
  'rocket': (Icons.rocket_launch_outlined, 'Rakete'),
  'planet': (Icons.public, 'Planet'),
  'leaf': (Icons.eco_outlined, 'Blatt'),
  'cat': (Icons.pets, 'Pfote'),
  'game': (Icons.sports_esports_outlined, 'Controller'),
};

class AzonneAccountScreen extends StatefulWidget {
  const AzonneAccountScreen({super.key});
  @override
  State<AzonneAccountScreen> createState() => _AzonneAccountScreenState();
}

class _AzonneAccountScreenState extends State<AzonneAccountScreen> {
  final account = AzonneAccount.instance;
  bool _busy = false;
  String? _message;

  static const _folderImportedKey = 'azonne.folderSync.imported';

  Future<void> _enableFolderSync() async {
    if (_busy || !mounted) return;
    final directory = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Synchronisationsordner wählen',
    );
    if (directory == null || !mounted) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await account.enableFolderSync(directory);
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_folderImportedKey) != true) {
        // Bring the history, bookmarks and add-ons this device already has into
        // the new shared profile, then let the coordinator publish them.
        await GuestImport.intoCurrentProfile();
        await prefs.setBool(_folderImportedKey, true);
      }
      await AzonneSyncCoordinator.instance.syncNow();
      if (mounted)
        setState(() => _message =
            'Ordner-Synchronisation aktiv. Add-ons und Verlauf werden in „$directory“ abgeglichen.');
    } catch (e) {
      if (mounted)
        setState(() => _message =
            'Der Ordner konnte nicht eingerichtet werden. Bitte prüfe den Pfad und versuche es erneut.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopFolderSync() async {
    setState(() => _busy = true);
    try {
      await account.signOut();
      if (mounted) setState(() => _message = 'Ordner-Synchronisation beendet.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
  @override
  void initState() {
    super.initState();
    if (account.signedIn)
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _run(account.refreshDevices),
      );
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await operation();
    } catch (e) {
      if (mounted)
        setState(
          () => _message = e is AzonneCloudException
              ? e.message
              : 'Die Verbindung ist momentan nicht verfügbar. Deine lokalen Daten bleiben erhalten.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editProfile([Map<String, dynamic>? profile]) async {
    final tv = DesktopExperience.of(context).isTv;
    final name = TextEditingController(text: profile?['name'] as String?);
    final form = GlobalKey<FormState>();
    var child = profile?['is_child'] == true;
    var avatar = profile?['avatar'] as String? ?? 'sun';
    if (!_avatars.containsKey(avatar)) avatar = 'sun';
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(
              profile == null ? 'Neues Zuschauerprofil' : 'Profil bearbeiten'),
          content: SizedBox(
            width: tv ? 720 : 480,
            child: SingleChildScrollView(
                child: Form(
                    key: form,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextFormField(
                          controller: name,
                          autofocus: true,
                          maxLength: 60,
                          decoration: const InputDecoration(labelText: 'Name'),
                          validator: (value) => value?.trim().isNotEmpty == true
                              ? null
                              : 'Bitte gib einen Namen ein.',
                        ),
                        const SizedBox(height: 16),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          for (final entry in _avatars.entries)
                            ChoiceChip(
                                labelStyle: TextStyle(fontSize: tv ? 22 : 14),
                                padding: EdgeInsets.all(tv ? 12 : 4),
                                label: Text(entry.value.$2),
                                avatar:
                                    Icon(entry.value.$1, size: tv ? 28 : 20),
                                selected: avatar == entry.key,
                                onSelected: (_) =>
                                    setLocal(() => avatar = entry.key))
                        ]),
                        const SizedBox(height: 16),
                        SwitchListTile(
                          value: child,
                          onChanged: (v) => setLocal(() => child = v),
                          title: const Text('Kinderprofil'),
                          subtitle: const Text(
                              'Eigenes Profil und eigener Verlauf. Keine PIN- oder Altersfreigabensperre.'),
                        ),
                      ],
                    ))),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) Navigator.pop(context, true);
              },
              child: Text(profile == null ? 'Hinzufügen' : 'Speichern'),
            ),
          ],
        ),
      ),
    );
    final value = name.text.trim();
    name.dispose();
    if (result == true && value.isNotEmpty)
      await _run(() => profile == null
          ? account.createProfile(value, child: child, avatar: avatar)
          : account.updateProfile(profile['id'] as String, value,
              child: child, avatar: avatar));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: account,
        builder: (context, _) {
          final tv = DesktopExperience.of(context).isTv;
          return Scaffold(
            body: SafeArea(
              child: ListView(
                padding: EdgeInsets.all(tv ? 40 : 28),
                children: [
                  Text(
                    'Mein AZonne',
                    style: Theme.of(context).textTheme.headlineLarge,
                  ),
                  const SizedBox(height: 24),
                  if (_busy) const LinearProgressIndicator(),
                  if (account.statusMessage != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(account.statusMessage!),
                    ),
                  if (_message != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(_message!),
                    ),
                  if (!account.signedIn) ...[
                    Card(
                      child: Padding(
                        padding: EdgeInsets.all(tv ? 36 : 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.cloud_sync_rounded, size: 48),
                            const SizedBox(height: 18),
                            Text(
                              'Dein Kino. Auf jedem Gerät.',
                              style: Theme.of(context).textTheme.headlineMedium,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Mit einem kostenlosen AZonne-Konto nimmst du Listen, Fortschritt, Seh-Statistik und eingerichtete Add-ons mit. Zuschauerprofile behalten ihren eigenen Verlauf.',
                            ),
                            const SizedBox(height: 24),
                            FilledButton.icon(
                              onPressed: () => openSettingsFlyout(
                                context,
                                const AzonneLoginPanel(),
                              ),
                              icon: const Icon(Icons.login),
                              label: const Text('Anmelden oder registrieren'),
                            ),
                            const SizedBox(height: 16),
                            const Text(
                              'Du schaust gerade als Gast. Deine Statistik bleibt ausschließlich auf diesem Gerät.',
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: EdgeInsets.all(tv ? 36 : 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.folder_shared_outlined, size: 48),
                            const SizedBox(height: 18),
                            Text(
                              'Ohne Konto: Cloud-Ordner nutzen',
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Wähle einen Ordner, den Google Drive, OneDrive oder Nextcloud bereits synchronisiert. Add-ons, Merkliste, Verlauf und Einstellungen werden dann über diesen Ordner zwischen deinen Geräten abgeglichen – ohne Anmeldung und ohne Server.',
                            ),
                            const SizedBox(height: 24),
                            FilledButton.icon(
                              onPressed: _busy ? null : _enableFolderSync,
                              icon: const Icon(Icons.folder_open),
                              label: const Text('Ordner wählen und synchronisieren'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ] else ...[
                    ListenableBuilder(
                      listenable: AzonneSyncCoordinator.instance,
                      builder: (context, _) {
                        final sync = AzonneSyncCoordinator.instance;
                        return Card(
                          child: ListTile(
                            leading: Icon(
                              sync.error == null
                                  ? Icons.cloud_sync_outlined
                                  : Icons.cloud_off_outlined,
                            ),
                            title: const Text('Synchronisierung'),
                            subtitle: Text(sync.description),
                            trailing: IconButton(
                              tooltip: 'Jetzt synchronisieren',
                              onPressed:
                                  sync.busy ? null : () => _run(sync.syncNow),
                              icon: const Icon(Icons.sync),
                            ),
                          ),
                        );
                      },
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const CircleAvatar(
                        child: Icon(Icons.person_outline),
                      ),
                      title: Text(account.email ?? 'AZonne-Konto'),
                      subtitle: Text('Aktives Profil: ${account.profileName}'),
                      trailing: TextButton(
                        onPressed: _busy ? null : () => _run(account.signOut),
                        child: Text(account.folderMode ? 'Ordner-Sync beenden' : 'Abmelden'),
                      ),
                    ),
                    if (account.folderMode)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.folder_shared_outlined),
                          title: const Text('Synchronisationsordner'),
                          subtitle: Text(account.folderPath ?? ''),
                          trailing: Wrap(
                            spacing: 8,
                            children: [
                              OutlinedButton(
                                onPressed: _busy ? null : _enableFolderSync,
                                child: const Text('Ordner ändern'),
                              ),
                              TextButton(
                                onPressed: _busy ? null : _stopFolderSync,
                                child: const Text('Beenden'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.move_to_inbox_outlined),
                        title: const Text('Lokale Gastdaten übernehmen'),
                        subtitle: Text(
                          'Merkliste, Verlauf, Seh-Statistik und eingerichtete Add-ons in „${account.profileName}“ übernehmen. Die lokalen Originale bleiben erhalten.',
                        ),
                        trailing: OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => _run(GuestImport.intoCurrentProfile),
                          child: const Text('Übernehmen'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'Wer schaut?',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: [
                        for (final profile in account.profiles)
                          SizedBox(
                            width: tv ? 220 : 170,
                            child: Column(children: [
                              OutlinedButton(
                                onPressed: _busy
                                    ? null
                                    : () => _run(
                                          () => account.switchProfile(
                                            profile['id'] as String,
                                          ),
                                        ),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.all(24),
                                  backgroundColor:
                                      account.activeProfileId == profile['id']
                                          ? Theme.of(context)
                                              .colorScheme
                                              .primaryContainer
                                          : null,
                                ),
                                child: Column(
                                  children: [
                                    Icon(
                                      _avatars[profile['avatar']]?.$1 ??
                                          Icons.person_outline,
                                      size: 48,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      '${profile['name']}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (profile['is_child'] == true)
                                      const Padding(
                                          padding: EdgeInsets.only(top: 6),
                                          child: Text('Kind')),
                                    if (account.activeProfileId ==
                                        profile['id'])
                                      const Padding(
                                        padding: EdgeInsets.only(top: 8),
                                        child: Icon(Icons.check_circle_outline),
                                      ),
                                  ],
                                ),
                              ),
                              TextButton.icon(
                                onPressed:
                                    _busy ? null : () => _editProfile(profile),
                                icon: Icon(Icons.edit_outlined,
                                    size: tv ? 28 : 18),
                                label: const Text('Bearbeiten'),
                              )
                            ]),
                          ),
                        SizedBox(
                          width: tv ? 220 : 170,
                          child: OutlinedButton(
                            onPressed: _busy ? null : _editProfile,
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.all(24),
                            ),
                            child: const Column(
                              children: [
                                Icon(Icons.add, size: 48),
                                SizedBox(height: 12),
                                Text('Profil hinzufügen'),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 36),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Angemeldete Geräte',
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        ),
                        IconButton(
                          onPressed:
                              _busy ? null : () => _run(account.refreshDevices),
                          tooltip: 'Aktualisieren',
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    for (final device in account.devices)
                      Card(
                        child: ListTile(
                          leading: Icon(
                            device['platform'] == 'windows'
                                ? Icons.desktop_windows
                                : Icons.devices,
                          ),
                          title: Text(
                            '${device['name']}${device['session_id'] == account.sessionId ? ' · Dieses Gerät' : ''}',
                          ),
                          subtitle: Text(
                            device['revoked_at'] != null
                                ? 'Zugriff entzogen'
                                : 'Zuletzt aktiv: ${DateTime.tryParse('${device['last_seen_at']}')?.toLocal().toString().split('.').first ?? '–'}',
                          ),
                          trailing: device['revoked_at'] != null
                              ? const Icon(Icons.block)
                              : TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _run(
                                            () => account.revokeDevice(
                                              device['session_id'] as String,
                                            ),
                                          ),
                                  child: const Text('Zugriff entziehen'),
                                ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          );
        },
      );
}

enum _LoginStep { signIn, register, verify, recover, recoveryCode, newPassword }

class AzonneLoginPanel extends StatefulWidget {
  const AzonneLoginPanel({super.key});
  @override
  State<AzonneLoginPanel> createState() => _AzonneLoginPanelState();
}

class _AzonneLoginPanelState extends State<AzonneLoginPanel> {
  final _email = TextEditingController(),
      _password = TextEditingController(),
      _code = TextEditingController();
  final _form = GlobalKey<FormState>();
  _LoginStep _step = _LoginStep.signIn;
  bool _busy = false, _showPassword = false;
  bool _googlePending = false;
  AzonneLoginAttempt? _attempt;
  String? _message;
  @override
  void dispose() {
    _attempt?.cancel();
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _resend() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final a = AzonneAccount.instance;
      if (_step == _LoginStep.recoveryCode) {
        await a.requestPasswordReset(_email.text);
      } else {
        await a.resendConfirmation(_email.text);
      }
      if (mounted)
        setState(() => _message =
            'Ein neuer Code wurde angefordert. Bitte prüfe auch den Spamordner.');
    } catch (e) {
      if (mounted)
        setState(() => _message = e is AzonneCloudException
            ? e.message
            : 'Der Code konnte nicht angefordert werden. Bitte erneut versuchen.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit({bool google = false}) async {
    if (_busy || (!google && !_form.currentState!.validate())) return;
    final attempt = AzonneLoginAttempt();
    _attempt = attempt;
    setState(() {
      _busy = true;
      _googlePending = google;
      _message = null;
    });
    final a = AzonneAccount.instance;
    try {
      if (google) {
        await a.signInWithGoogle(attempt: attempt);
      } else {
        switch (_step) {
          case _LoginStep.signIn:
            await a.signIn(_email.text, _password.text, attempt: attempt);
          case _LoginStep.register:
            if (!await a.signUp(_email.text, _password.text,
                attempt: attempt)) {
              if (mounted)
                setState(() {
                  _step = _LoginStep.verify;
                  _message =
                      'Bitte bestätige deine E-Mail. Gib hier den Code aus der Nachricht ein.';
                });
              return;
            }
          case _LoginStep.verify:
            await a.verifyEmail(_email.text, _code.text, attempt: attempt);
          case _LoginStep.recover:
            await a.requestPasswordReset(_email.text);
            if (mounted)
              setState(() {
                _step = _LoginStep.recoveryCode;
                _message =
                    'Wenn ein Konto existiert, erhältst du einen Wiederherstellungscode.';
              });
            return;
          case _LoginStep.recoveryCode:
            await a.verifyEmail(_email.text, _code.text,
                type: 'recovery', attempt: attempt);
            if (mounted) _password.clear();
            if (mounted) setState(() => _step = _LoginStep.newPassword);
            return;
          case _LoginStep.newPassword:
            await a.updatePassword(_password.text);
        }
      }
      if (mounted) {
        _password.clear();
        Navigator.of(context, rootNavigator: true).pop();
      }
    } catch (e) {
      if (mounted)
        setState(
          () => _message = e is AzonneCloudException
              ? e.message
              : 'Die Anmeldung konnte nicht abgeschlossen werden. Bitte überprüfe deine Verbindung und versuche es erneut.',
        );
    } finally {
      if (identical(_attempt, attempt)) _attempt = null;
      if (mounted)
        setState(() {
          _busy = false;
          _googlePending = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tv = DesktopExperience.of(context).isTv;
    final code = _step == _LoginStep.verify || _step == _LoginStep.recoveryCode;
    final password = _step == _LoginStep.signIn ||
        _step == _LoginStep.register ||
        _step == _LoginStep.newPassword;
    final title = switch (_step) {
      _LoginStep.signIn => 'Willkommen bei AZonne',
      _LoginStep.register => 'Dein kostenloses Konto',
      _LoginStep.verify => 'E-Mail bestätigen',
      _ => 'Passwort wiederherstellen',
    };
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: tv ? 680 : 500),
            child: Form(
              key: _form,
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 24),
                    if (_step == _LoginStep.signIn ||
                        _step == _LoginStep.register) ...[
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _submit(google: true),
                        icon: const Icon(Icons.account_circle_outlined),
                        label: const Text('Mit Google fortfahren'),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          'oder mit E-Mail',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                    if (_step != _LoginStep.newPassword)
                      TextFormField(
                        controller: _email,
                        enabled: !_busy,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'E-Mail-Adresse',
                        ),
                        validator: (v) => v != null &&
                                RegExp(
                                  r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                                ).hasMatch(v.trim())
                            ? null
                            : 'Bitte gib eine gültige E-Mail-Adresse ein.',
                      ),
                    if (password) ...[
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _password,
                        enabled: !_busy,
                        obscureText: !_showPassword,
                        autocorrect: false,
                        enableSuggestions: false,
                        autofillHints: [
                          _step == _LoginStep.signIn
                              ? AutofillHints.password
                              : AutofillHints.newPassword,
                        ],
                        onFieldSubmitted: (_) => _submit(),
                        decoration: InputDecoration(
                          labelText: 'Passwort',
                          suffixIcon: IconButton(
                            tooltip: _showPassword
                                ? 'Passwort verbergen'
                                : 'Passwort anzeigen',
                            onPressed: () =>
                                setState(() => _showPassword = !_showPassword),
                            icon: Icon(
                              _showPassword
                                  ? Icons.visibility_off
                                  : Icons.visibility,
                            ),
                          ),
                        ),
                        validator: (v) => v != null &&
                                v.length >=
                                    (_step == _LoginStep.signIn ? 1 : 12)
                            ? null
                            : 'Bitte verwende mindestens 12 Zeichen.',
                      ),
                    ],
                    if (code) ...[
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _code,
                        enabled: !_busy,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Bestätigungscode',
                        ),
                        onFieldSubmitted: (_) => _submit(),
                        validator: (v) => v != null && v.trim().length >= 6
                            ? null
                            : 'Bitte gib deinen Code ein.',
                      ),
                    ],
                    if (_message != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Text(
                          _message!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ),
                    const SizedBox(height: 24),
                    if (_googlePending) ...[
                      const Text(
                          'Schließe die Google-Anmeldung im geöffneten Browser ab. Danach kehrst du zu AZonne zurück.'),
                      TextButton.icon(
                        onPressed: () => _attempt?.cancel(),
                        icon: const Icon(Icons.close),
                        label: const Text('Google-Anmeldung abbrechen'),
                      ),
                    ],
                    FilledButton(
                      onPressed: _busy ? null : () => _submit(),
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(switch (_step) {
                              _LoginStep.signIn => 'Anmelden',
                              _LoginStep.register => 'Konto erstellen',
                              _LoginStep.recover => 'Code anfordern',
                              _LoginStep.newPassword => 'Passwort speichern',
                              _ => 'Bestätigen',
                            }),
                    ),
                    if (_step == _LoginStep.signIn)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() => _step = _LoginStep.recover),
                        child: const Text('Passwort vergessen?'),
                      ),
                    if (code)
                      TextButton(
                          onPressed: _busy ? null : _resend,
                          child: const Text('Code erneut anfordern')),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _step = _step == _LoginStep.signIn
                                    ? _LoginStep.register
                                    : _LoginStep.signIn;
                                _message = null;
                              }),
                      child: Text(
                        _step == _LoginStep.signIn
                            ? 'Noch kein Konto? Kostenlos registrieren'
                            : 'Zur Anmeldung',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
