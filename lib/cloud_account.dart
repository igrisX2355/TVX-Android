import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'tvx_cloud_client.dart';
import 'account_avatar.dart';

const tvxApiOrigin = String.fromEnvironment(
  'TVX_API_ORIGIN',
  defaultValue: 'https://api.example.com',
);

String workspaceCounts(Map cloud, Map local) {
  List list(dynamic value) => value is List ? value : const [];
  Map map(dynamic value) => value is Map ? value : const {};
  String summary(Map data) {
    final charts = list(data['charts']).whereType<Map>();
    final lists = map(data['watchlists']);
    final symbols = <String>{
      for (final keys in lists.values) ...list(keys).whereType<String>(),
      if (lists.isEmpty) ...list(data['watch']).whereType<String>(),
    };
    final settings = map(data['settings']);
    final stars = map(data['globalFavorites'] ?? settings['globalFavorites']);
    int countStars(String key, String legacy) => stars[key] is List
        ? list(stars[key]).toSet().length
        : {for (final chart in charts) ...list(chart[legacy])}.length;
    var tools = list(stars['drawingTools']);
    if (!stars.containsKey('drawingTools')) {
      final raw = map(
        data['records'] ?? settings['records'],
      )['tvx_starred_drawing_tools_v1'];
      if (raw is String) {
        try {
          tools = list(jsonDecode(raw));
        } on FormatException {
          tools = const [];
        }
      }
    }
    final starred =
        countStars('timeframes', 'starredFrames') +
        countStars('chartStyles', 'starredStyles') +
        tools.toSet().length;
    var drawings = 0;
    for (final chart in charts) {
      for (final rows in [
        chart['drawings'],
        ...map(chart['savedDrawings']).values,
      ]) {
        drawings += list(rows)
            .where(
              (row) =>
                  row is! Map ||
                  (row['alert'] != true &&
                      row['alertId'] == null &&
                      row['cloudAlertId'] == null),
            )
            .length;
      }
    }
    final totalLists = lists.isEmpty && data['watch'] is List
        ? 1
        : lists.length;
    return '$totalLists watchlists · ${symbols.length} symbols · $starred starred · '
        '${charts.length} chart panes · $drawings drawings · ${map(data['scripts']).length} scripts · '
        '${list(data['backtests']).length} backtests';
  }

  return 'Cloud: ${summary(cloud)}\nThis device: ${summary(local)}';
}

class _ResetDialog extends StatefulWidget {
  const _ResetDialog(this.email);
  final String email;

  @override
  State<_ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends State<_ResetDialog> {
  String password = '', confirmation = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reset all account data?'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Permanently delete drawings, watchlists, stars, settings, scripts, layouts, '
          'alerts and history, paper accounts and trades, backtests and unsynced edits '
          'for ${widget.email} in the cloud and on devices when they reconnect. '
          'Older apps must update. Login and Telegram linking stay. '
          'Internet required. This cannot be undone.',
        ),
        TextField(
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(labelText: 'Account password'),
          onChanged: (value) => setState(() => password = value),
        ),
        TextField(
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Type RESET to confirm'),
          onChanged: (value) => setState(() => confirmation = value),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
        onPressed: password.isEmpty || confirmation != 'RESET'
            ? null
            : () => Navigator.pop(context, (password, confirmation)),
        child: const Text('Delete permanently'),
      ),
    ],
  );
}

class CloudAccountScreen extends StatefulWidget {
  const CloudAccountScreen({
    super.key,
    required this.client,
    required this.workspace,
    this.workspaceStatus,
    this.paperPanel,
    required this.onRestore,
    required this.onSessionChanged,
    required this.onSignedIn,
    required this.onSignedOut,
    required this.onManualSync,
    this.onReset,
    required this.autoSyncEnabled,
    required this.onAutoSyncChanged,
    required this.avatarStyle,
    required this.onAvatarStyleChanged,
  });
  final TvxCloudClient client;
  final Map<String, Object?> Function() workspace;
  final ValueNotifier<String>? workspaceStatus;
  final Widget? paperPanel;
  final FutureOr<void> Function(Map<String, dynamic>) onRestore;
  final ValueChanged<Map<String, dynamic>?> onSessionChanged;
  final Future<void> Function() onSignedIn;
  final Future<void> Function() onSignedOut;
  final Future<void> Function() onManualSync;
  final Future<void> Function(String password, String confirmation)? onReset;
  final bool autoSyncEnabled;
  final ValueChanged<bool> onAutoSyncChanged;
  final String avatarStyle;
  final ValueChanged<String> onAvatarStyleChanged;

  @override
  State<CloudAccountScreen> createState() => _CloudAccountScreenState();
}

class _CloudAccountScreenState extends State<CloudAccountScreen> {
  final email = TextEditingController();
  final password = TextEditingController();
  final name = TextEditingController();
  bool registering = false, busy = false;
  String? accountName, accountEmail, status, linkCode;
  int workspaceRevision = 0;
  Map<String, dynamic>? preview;
  int? _previewGeneration;
  String? _previewAccountId;
  late bool autoSyncEnabled = widget.autoSyncEnabled;
  bool get signedIn => widget.client.signedIn;

  bool _current(int generation, String? accountId) =>
      mounted &&
      signedIn &&
      widget.client.sessionGeneration == generation &&
      widget.client.user?['id'] == accountId;

  void _clearAccountState() {
    accountName = null;
    accountEmail = null;
    preview = null;
    workspaceRevision = 0;
    _previewGeneration = null;
    _previewAccountId = null;
    linkCode = null;
    status = null;
    password.clear();
  }

  @override
  void didUpdateWidget(covariant CloudAccountScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.autoSyncEnabled != widget.autoSyncEnabled) {
      autoSyncEnabled = widget.autoSyncEnabled;
    }
  }

  @override
  void initState() {
    super.initState();
    if (signedIn) {
      unawaited(_loadAccount());
    }
  }

  Future<void> _loadAccount() async {
    final generation = widget.client.sessionGeneration;
    final accountId = widget.client.user?['id'] as String?;
    try {
      final user = await widget.client.me();
      if (!_current(generation, accountId) || user['id'] != accountId) return;
      setState(() {
        accountName = user['name'] as String?;
        accountEmail = user['email'] as String?;
      });
      widget.onSessionChanged(user);
      await refreshBot();
    } catch (error) {
      if (_current(generation, accountId)) {
        setState(() => status = _message(error));
      }
    }
  }

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      status = null;
    });
    final generation = widget.client.sessionGeneration;
    try {
      await action();
    } catch (error) {
      if (mounted &&
          (widget.client.sessionGeneration == generation || !signedIn)) {
        setState(
          () => status = widget.client.sessionMessage ?? _message(error),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _message(Object error) => error is TvxCloudException
      ? switch (error.statusCode) {
          400 => 'Please check the information and try again.',
          401 => 'Email or password was not accepted.',
          409 => 'A sync conflict occurred. Fetch the latest workspace first.',
          _ => 'TVX service returned HTTP ${error.statusCode}.',
        }
      : error is FormatException
      ? 'The server returned an unexpected response.'
      : 'Could not connect to TVX. Check your connection and try again.';

  Future<void> authenticate() => run(() async {
    final user = registering
        ? await widget.client.register(
            email: email.text.trim(),
            password: password.text,
            name: name.text.trim(),
          )
        : await widget.client.login(
            email: email.text.trim(),
            password: password.text,
          );
    final generation = widget.client.sessionGeneration;
    final accountId = user['id'] as String;
    if (!_current(generation, accountId)) return;
    setState(() {
      _clearAccountState();
      accountName = user['name'] as String;
      accountEmail = user['email'] as String;
    });
    widget.onSessionChanged(user);
    await widget.onSignedIn();
    if (!_current(generation, accountId)) return;
    await refreshBot();
  });

  Future<void> signOut() => run(() async {
    try {
      await widget.onSignedOut();
    } finally {
      if (mounted && !signedIn) setState(_clearAccountState);
    }
    if (!mounted) return;
    widget.onSessionChanged(null);
    setState(
      () =>
          status = widget.client.sessionMessage ?? 'Signed out on this device.',
    );
  });

  Future<void> retrySession() => run(() async {
    await widget.client.restoreSession();
    if (!mounted) return;
    if (signedIn) {
      final generation = widget.client.sessionGeneration;
      final accountId = widget.client.user?['id'] as String?;
      await widget.onSignedIn();
      if (!_current(generation, accountId)) return;
      await _loadAccount();
    } else {
      setState(() => status = widget.client.sessionMessage);
    }
  });

  Future<void> refreshBot() async {
    final generation = widget.client.sessionGeneration;
    final accountId = widget.client.user?['id'] as String?;
    final result = await widget.client.botStatus();
    if (_current(generation, accountId)) {
      setState(
        () => status = result['enabled'] == false
            ? 'Telegram bot is currently unavailable.'
            : result['linked'] == true
            ? 'Telegram is linked.'
            : 'Telegram is not linked.',
      );
    }
  }

  Future<void> fetchCode() => run(() async {
    final generation = widget.client.sessionGeneration;
    final accountId = widget.client.user?['id'] as String?;
    final result = await widget.client.createBotLinkCode();
    if (!_current(generation, accountId)) return;
    setState(() {
      linkCode = result['code'] as String?;
      status = 'Code expires in ${result['expires_in_seconds']} seconds.';
    });
  });

  Future<void> confirmReset() async {
    final session = widget.client.sessionGeneration;
    final account = widget.client.user?['id'] as String?;
    final reset = widget.client.resetGeneration;
    final input = await showDialog<(String, String)>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          _ResetDialog(widget.client.user?['email'] as String? ?? ''),
    );
    if (input == null ||
        !_current(session, account) ||
        reset != widget.client.resetGeneration)
      return;
    await run(() async {
      try {
        await widget.onReset!(input.$1, input.$2);
        if (!_current(session, account)) return;
        setState(() {
          preview = null;
          workspaceRevision = 0;
          status = 'All account data reset.';
        });
      } on TvxCloudException catch (error) {
        if (!_current(session, account)) return;
        setState(
          () => status = switch (error.statusCode) {
            403 => 'Incorrect password. Nothing was deleted.',
            404 || 405 => 'Reset is not available on this server yet.',
            412 => 'Account changed. Sync before trying again.',
            _ => _message(error),
          },
        );
      }
    });
  }

  Future<void> syncUpload() => run(widget.onManualSync);

  Future<void> syncDownload() => run(() async {
    final generation = widget.client.sessionGeneration;
    final accountId = widget.client.user?['id'] as String?;
    final remote = await widget.client.workspace();
    if (!_current(generation, accountId)) return;
    final payload = remote['payload'];
    if (payload is Map &&
        payload.isNotEmpty &&
        remote['revision'] is int &&
        (remote['revision'] as int) > 0) {
      setState(() {
        workspaceRevision = remote['revision'] as int;
        preview = Map<String, dynamic>.from(payload);
        _previewGeneration = generation;
        _previewAccountId = accountId;
        status =
            'Cloud workspace revision $workspaceRevision is ready for review. Local data was not changed.';
      });
    } else {
      setState(() {
        workspaceRevision = remote['revision'] as int? ?? 0;
        status =
            'Cloud workspace is empty. Upload your local workspace to begin.';
        preview = null;
      });
    }
  });

  Future<void> restoreCloud() async {
    final data = preview;
    final generation = _previewGeneration;
    final accountId = _previewAccountId;
    if (data == null ||
        generation == null ||
        !_current(generation, accountId)) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Apply the latest cloud workspace?'),
        content: const Text(
          'Sync watchlists, stars, charts, drawings, settings, scripts and saved backtests. Pending local edits will be merged. Paper trading sync runs separately on supported servers.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep local'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Apply synced items'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !_current(generation, accountId) ||
        !identical(data, preview)) {
      return;
    }
    await run(() async {
      await widget.onRestore(data);
      if (_current(generation, accountId)) setState(() => preview = null);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('TVX Account')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (!signedIn) ...[
          const Text(
            'Your charts, your account',
            style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          const Text('Sign in is optional. Guest data stays on this device.'),
          const SizedBox(height: 20),
          if (widget.client.requiresLogout) ...[
            const Text(
              'A saved session needs attention. Retry it or log out before signing in.',
            ),
            TextButton(
              onPressed: busy ? null : retrySession,
              child: const Text('Retry session'),
            ),
            TextButton(
              onPressed: busy ? null : signOut,
              child: const Text('Log out saved session'),
            ),
          ],
          if (registering)
            TextField(
              controller: name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
          TextField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.username],
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          TextField(
            controller: password,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            decoration: const InputDecoration(
              labelText: 'Password (10–128 characters)',
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: busy || widget.client.requiresLogout
                ? null
                : authenticate,
            child: Text(
              busy
                  ? 'Please wait…'
                  : registering
                  ? 'Create account'
                  : 'Sign in',
            ),
          ),
          TextButton(
            onPressed: busy
                ? null
                : () => setState(() {
                    registering = !registering;
                    status = null;
                  }),
            child: Text(
              registering
                  ? 'Already have an account? Sign in'
                  : 'New to TVX? Create account',
            ),
          ),
        ] else ...[
          Card(
            child: ListTile(
              leading: AccountAvatar(
                style: widget.avatarStyle,
                name: accountName,
              ),
              title: Text(accountName ?? 'Signed in'),
              subtitle: accountEmail == null || accountEmail!.isEmpty
                  ? null
                  : Text(accountEmail!),
              trailing: TextButton(
                onPressed: busy ? null : signOut,
                child: const Text('Sign out'),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.face_outlined),
            title: const Text('Account avatar'),
            subtitle: const Text('Choose how your account appears in TVX'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final selected = await showModalBottomSheet<String>(
                context: context,
                builder: (ctx) => SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final item in const [
                        ('tvx_mark', 'TVX mark'),
                        ('initials', 'Initials'),
                        ('person', 'Person icon'),
                      ])
                        ListTile(
                          leading: AccountAvatar(
                            style: item.$1,
                            name: accountName,
                            radius: 18,
                          ),
                          title: Text(item.$2),
                          trailing: widget.avatarStyle == item.$1
                              ? const Icon(Icons.check)
                              : null,
                          onTap: () => Navigator.pop(ctx, item.$1),
                        ),
                    ],
                  ),
                ),
              );
              if (selected != null) widget.onAvatarStyleChanged(selected);
            },
          ),
          const SizedBox(height: 20),
          Text(
            'Cloud workspace',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (widget.workspaceStatus case final notifier?)
            ValueListenableBuilder<String>(
              valueListenable: notifier,
              builder: (context, value, child) => Container(
                constraints: const BoxConstraints(minHeight: 32),
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          SwitchListTile(
            value: autoSyncEnabled,
            onChanged: (enabled) {
              setState(() => autoSyncEnabled = enabled);
              widget.onAutoSyncChanged(enabled);
            },
            title: const Text('Automatic workspace sync'),
            subtitle: const Text(
              'Sync watchlists, stars, chart settings, drawings, scripts and saved backtests when you sign in and as you make changes.',
            ),
            activeColor: Theme.of(context).colorScheme.primary,
          ),
          FilledButton.tonalIcon(
            onPressed: busy ? null : syncUpload,
            icon: const Icon(Icons.cloud_upload_outlined),
            label: const Text('Sync now'),
          ),
          OutlinedButton.icon(
            onPressed: busy ? null : syncDownload,
            icon: const Icon(Icons.cloud_download_outlined),
            label: const Text('Check cloud workspace'),
          ),
          if (preview != null)
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.preview_outlined),
                    title: const Text('Cloud workspace preview'),
                    subtitle: Text(
                      workspaceCounts(preview!, widget.workspace()),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: FilledButton.tonalIcon(
                      onPressed: busy ? null : restoreCloud,
                      icon: const Icon(Icons.restore),
                      label: const Text('Review and import'),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 20),
          if (widget.paperPanel != null) widget.paperPanel!,
          Text('Telegram bot', style: Theme.of(context).textTheme.titleLarge),
          OutlinedButton.icon(
            onPressed: busy ? null : fetchCode,
            icon: const Icon(Icons.link),
            label: const Text('Get a link code'),
          ),
          if (linkCode != null)
            SelectableText(
              '/link $linkCode',
              style: const TextStyle(fontFamily: 'monospace', fontSize: 18),
            ),
          if (linkCode != null)
            TextButton.icon(
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: '/link $linkCode')),
              icon: const Icon(Icons.copy),
              label: const Text('Copy bot command'),
            ),
          TextButton.icon(
            onPressed: busy
                ? null
                : () => run(() async {
                    final generation = widget.client.sessionGeneration;
                    final accountId = widget.client.user?['id'] as String?;
                    await widget.client.unlinkBot();
                    if (!_current(generation, accountId)) return;
                    setState(() {
                      linkCode = null;
                      status = 'Telegram unlinked.';
                    });
                  }),
            icon: const Icon(Icons.link_off),
            label: const Text('Unlink Telegram'),
          ),
          if (widget.onReset != null &&
              widget.client.user?['resetGeneration'] is int) ...[
            const Divider(height: 32),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: busy ? null : confirmReset,
              icon: const Icon(Icons.delete_forever_outlined),
              label: const Text('Reset all account data'),
            ),
          ],
        ],
        if (busy) const LinearProgressIndicator(),
        if (status != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(status!),
          ),
        const Padding(
          padding: EdgeInsets.only(top: 20),
          child: Text(
            'Only one account can be signed in. Credentials are encrypted on this device. Log out before signing in to another account; local workspace data is kept.',
          ),
        ),
      ],
    ),
  );
}
