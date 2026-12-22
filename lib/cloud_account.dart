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

class CloudAccountScreen extends StatefulWidget {
  const CloudAccountScreen({
    super.key,
    required this.client,
    required this.workspace,
    required this.onRestore,
    required this.onSessionChanged,
    required this.avatarStyle,
    required this.onAvatarStyleChanged,
  });
  final TvxCloudClient client;
  final Map<String, Object?> workspace;
  final ValueChanged<Map<String, dynamic>> onRestore;
  final ValueChanged<Map<String, dynamic>?> onSessionChanged;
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
  bool get signedIn => widget.client.signedIn;

  @override
  void initState() {
    super.initState();
    if (signedIn) {
      unawaited(_loadAccount());
    }
  }

  Future<void> _loadAccount() async {
    try {
      final user = await widget.client.me();
      if (!mounted) return;
      setState(() {
        accountName = user['name'] as String?;
        accountEmail = user['email'] as String?;
      });
      widget.onSessionChanged(user);
      await refreshBot();
    } catch (error) {
      if (mounted) setState(() => status = _message(error));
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
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => status = _message(error));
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
    setState(() {
      accountName = user['name'] as String;
      accountEmail = user['email'] as String;
    });
    widget.onSessionChanged(user);
    await refreshBot();
  });

  Future<void> refreshBot() async {
    final result = await widget.client.botStatus();
    if (mounted)
      setState(
        () => status = result['enabled'] == false
            ? 'Telegram bot is currently unavailable.'
            : result['linked'] == true
            ? 'Telegram is linked.'
            : 'Telegram is not linked.',
      );
  }

  Future<void> fetchCode() => run(() async {
    final result = await widget.client.createBotLinkCode();
    setState(() {
      linkCode = result['code'] as String?;
      status = 'Code expires in ${result['expires_in_seconds']} seconds.';
    });
  });

  Future<void> syncUpload() => run(() async {
    final encoded = utf8.encode(jsonEncode(widget.workspace));
    if (encoded.length > 2 * 1024 * 1024) {
      throw const FormatException(
        'Cloud workspace must be smaller than 2 MiB. Remove large drawings or Pine scripts and retry.',
      );
    }
    final remote = await widget.client.workspace();
    final currentRevision = remote['revision'] as int? ?? 0;
    if (currentRevision != workspaceRevision) {
      setState(() {
        workspaceRevision = currentRevision;
        status = currentRevision == 0
            ? 'Cloud workspace is empty. Press Sync now again to upload.'
            : 'Cloud workspace has revision $currentRevision. Review it before uploading.';
      });
      return;
    }
    final saved = await widget.client.saveWorkspace(
      revision: currentRevision,
      payload: widget.workspace,
    );
    setState(() {
      workspaceRevision = saved['revision'] as int;
      status = 'Workspace uploaded.';
    });
  });

  Future<void> syncDownload() => run(() async {
    final remote = await widget.client.workspace();
    final payload = remote['payload'];
    if (payload is Map &&
        payload.isNotEmpty &&
        remote['revision'] is int &&
        (remote['revision'] as int) > 0) {
      setState(() {
        workspaceRevision = remote['revision'] as int;
        preview = Map<String, dynamic>.from(payload);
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
    if (data == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Replace synced chart data?'),
        content: const Text(
          'This replaces local chart panes, drawings, indicator settings, and Pine scripts with the cloud copy. Paper accounts and replay sessions remain on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep local'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Replace synced items'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      widget.onRestore(data);
      setState(() {
        preview = null;
        status = 'Cloud charts and scripts imported.';
      });
    } catch (error) {
      setState(() => status = 'Cloud import was rejected: ${_message(error)}');
    }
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
            onPressed: busy ? null : authenticate,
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
              subtitle: Text(accountEmail ?? ''),
              trailing: TextButton(
                onPressed: busy
                    ? null
                    : () => run(() async {
                        await widget.client.logout();
                        setState(() {
                          accountEmail = null;
                          accountName = null;
                          linkCode = null;
                        });
                        widget.onSessionChanged(null);
                      }),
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
          SwitchListTile(
            value: false,
            onChanged: null,
            title: const Text('Automatic sync'),
            subtitle: const Text(
              'Automatic sync is planned but not implemented yet. Use Sync now.',
            ),
            activeColor: Theme.of(context).colorScheme.primary,
          ),
          FilledButton.tonalIcon(
            onPressed: busy ? null : syncUpload,
            icon: const Icon(Icons.cloud_upload_outlined),
            label: const Text('Sync now — upload local'),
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
                      '${(preview!['charts'] as List? ?? const []).length} chart panes · ${(preview!['drawings'] as List? ?? const []).length} drawings · ${(preview!['scripts'] as Map? ?? const {}).length} Pine scripts',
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
                    await widget.client.unlinkBot();
                    setState(() {
                      linkCode = null;
                      status = 'Telegram unlinked.';
                    });
                  }),
            icon: const Icon(Icons.link_off),
            label: const Text('Unlink Telegram'),
          ),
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
            'Your sign-in token stays in memory and is cleared when the app closes.',
          ),
        ),
      ],
    ),
  );
}
