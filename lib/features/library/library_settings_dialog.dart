import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/app_settings.dart';
import '../../state/noteflow_controller.dart';
import '../../storage/cloud_reader_sync_service.dart';
import '../../storage/drive_sync_service.dart';

Future<void> showLibrarySettingsDialog(
  BuildContext context, {
  required NoteflowController controller,
}) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) {
      return _LibrarySettingsDialog(controller: controller);
    },
  );
}

class _LibrarySettingsDialog extends StatefulWidget {
  const _LibrarySettingsDialog({required this.controller});

  final NoteflowController controller;

  @override
  State<_LibrarySettingsDialog> createState() => _LibrarySettingsDialogState();
}

class _LibrarySettingsDialogState extends State<_LibrarySettingsDialog> {
  late bool _enabled;
  late bool _includeJsonBackup;
  late DriveSyncMode _mode;
  late TextEditingController _urlController;
  late TextEditingController _secretController;
  late TextEditingController _oauthController;
  late TextEditingController _folderController;
  bool _showScript = false;

  late TextEditingController _cloudSupabaseUrlController;
  late TextEditingController _cloudAnonKeyController;
  late TextEditingController _cloudReaderUrlController;
  late TextEditingController _cloudEmailController;
  late TextEditingController _cloudPasswordController;
  late bool _cloudAutoPublish;
  bool _isCloudSigningIn = false;
  bool _isCloudPublishingAll = false;
  String? _cloudLocalError;

  @override
  void initState() {
    super.initState();
    final settings = widget.controller.settings;
    _enabled = settings.driveSyncEnabled;
    _includeJsonBackup = settings.driveIncludeJsonBackup;
    _mode = settings.driveSyncMode;
    _urlController = TextEditingController(
      text: settings.driveAppsScriptUrl ?? '',
    );
    _secretController = TextEditingController(
      text: settings.driveAppsScriptSecret ?? '',
    );
    _oauthController = TextEditingController(
      text: settings.driveOAuthToken ?? '',
    );
    _folderController = TextEditingController(
      text: settings.driveFolderId ?? '',
    );

    final cloud = widget.controller.cloudReaderSyncService;
    _cloudAutoPublish = cloud.autoPublishOnClose;
    _cloudSupabaseUrlController = TextEditingController(text: cloud.supabaseUrl);
    _cloudAnonKeyController = TextEditingController(text: cloud.supabaseAnonKey);
    _cloudReaderUrlController = TextEditingController(text: cloud.readerUrl);
    _cloudEmailController = TextEditingController(text: cloud.userEmail ?? '');
    _cloudPasswordController = TextEditingController();
    if (!cloud.isInitialized) {
      unawaited(_syncCloudFieldsAfterInit());
    }
  }

  Future<void> _syncCloudFieldsAfterInit() async {
    final cloud = widget.controller.cloudReaderSyncService;
    await cloud.initialize();
    if (!mounted) {
      return;
    }
    setState(() {
      _cloudAutoPublish = cloud.autoPublishOnClose;
      _cloudSupabaseUrlController.text = cloud.supabaseUrl;
      _cloudAnonKeyController.text = cloud.supabaseAnonKey;
      _cloudReaderUrlController.text = cloud.readerUrl;
      if (_cloudEmailController.text.isEmpty && cloud.userEmail != null) {
        _cloudEmailController.text = cloud.userEmail!;
      }
    });
  }

  @override
  void dispose() {
    _urlController.dispose();
    _secretController.dispose();
    _oauthController.dispose();
    _folderController.dispose();
    _cloudSupabaseUrlController.dispose();
    _cloudAnonKeyController.dispose();
    _cloudReaderUrlController.dispose();
    _cloudEmailController.dispose();
    _cloudPasswordController.dispose();
    super.dispose();
  }

  void _saveDriveSettings() {
    final url = _urlController.text.trim();
    final secret = _secretController.text.trim();
    final token = _oauthController.text.trim();
    final folder = _folderController.text.trim();
    widget.controller.updateDriveSyncSettings(
      enabled: _enabled,
      mode: _mode,
      includeJsonBackup: _includeJsonBackup,
      appsScriptUrl: url.isEmpty ? null : url,
      clearAppsScriptUrl: url.isEmpty,
      appsScriptSecret: secret.isEmpty ? null : secret,
      clearAppsScriptSecret: secret.isEmpty,
      oauthToken: token.isEmpty ? null : token,
      clearOAuthToken: token.isEmpty,
      folderId: folder.isEmpty ? null : folder,
      clearFolderId: folder.isEmpty,
    );
  }

  Future<bool> _applyCloudConfiguration() async {
    final supaUrl = _cloudSupabaseUrlController.text.trim();
    final anonKey = _cloudAnonKeyController.text.trim();
    final readerUrl = _cloudReaderUrlController.text.trim();
    try {
      validateSupabasePublishableKey(anonKey);
      await widget.controller.cloudReaderSyncService.configure(
        supabaseUrl: supaUrl.isEmpty ? null : supaUrl,
        supabaseAnonKey: anonKey,
        readerUrl: readerUrl.isEmpty ? null : readerUrl,
        autoPublishOnClose: _cloudAutoPublish,
      );
      if (mounted && _cloudLocalError != null) {
        setState(() => _cloudLocalError = null);
      }
      return true;
    } on ArgumentError catch (err) {
      if (mounted) {
        setState(() => _cloudLocalError = err.message.toString());
      }
      return false;
    }
  }

  Future<void> _handleSaveAll() async {
    _saveDriveSettings();
    final cloudValid = await _applyCloudConfiguration();
    if (!cloudValid || !mounted) {
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _handleCloudSignIn() async {
    if (_isCloudSigningIn) {
      return;
    }
    final validConfig = await _applyCloudConfiguration();
    if (!validConfig || !mounted) {
      return;
    }
    final email = _cloudEmailController.text.trim();
    final password = _cloudPasswordController.text;
    setState(() {
      _isCloudSigningIn = true;
      _cloudLocalError = null;
    });
    final ok = await widget.controller.cloudReaderSyncService.signIn(
      email,
      password,
    );
    if (!mounted) {
      return;
    }
    if (ok) {
      _cloudPasswordController.clear();
      // Auto-publish defaults ON once signed in unless explicitly turned off.
      await widget.controller.cloudReaderSyncService.setAutoPublishOnClose(
        _cloudAutoPublish,
      );
    }
    if (!mounted) {
      return;
    }
    setState(() => _isCloudSigningIn = false);
  }

  Future<void> _handleCloudSignOut() async {
    await widget.controller.cloudReaderSyncService.signOut();
    if (mounted) {
      setState(() => _cloudLocalError = null);
    }
  }

  Future<void> _handlePublishAllNow() async {
    if (_isCloudPublishingAll) {
      return;
    }
    final validConfig = await _applyCloudConfiguration();
    if (!validConfig || !mounted) {
      return;
    }
    setState(() => _isCloudPublishingAll = true);
    final ok = await widget.controller.publishAllToCloudReaderNow();
    if (!mounted) {
      return;
    }
    setState(() => _isCloudPublishingAll = false);
    final cloud = widget.controller.cloudReaderSyncService;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Published notebooks to Web Reader.'
                : cloud.lastError ??
                    'Web Reader publish queued (${cloud.pendingQueue.length} pending).',
          ),
        ),
      );
  }

  String _formatLastSynced(DateTime? ts) {
    if (ts == null) {
      return 'Never';
    }
    final local = ts.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  Future<void> _handleSyncNow() async {
    _saveDriveSettings();
    final ok = await widget.controller.syncAllToDriveNow();
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (_includeJsonBackup
                  ? 'Synced notebooks (.pdf + .noteflow.json) to Google Drive.'
                  : 'Synced notebooks (.pdf) to Google Drive.')
              : widget.controller.driveSyncService.status.lastError ??
                  'Drive sync queued for retry.',
        ),
      ),
    );
  }

  Future<void> _copyBridgeScript() async {
    await Clipboard.setData(
      const ClipboardData(text: kGoogleAppsScriptBridgeTemplate),
    );
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Copied Google Apps Script bridge to clipboard.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final media = MediaQuery.sizeOf(context);
    final maxWidth = math.min(480.0, media.width - 24.0);

    return AlertDialog(
      backgroundColor: tokens.modalSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      title: Row(
        children: <Widget>[
          Icon(
            Icons.cloud_sync_rounded,
            color: tokens.accent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Google Drive Auto-Sync',
              style: TextStyle(
                color: tokens.primaryText,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          AnimatedBuilder(
            animation: widget.controller.driveSyncService,
            builder: (BuildContext _, _) => DriveSyncStatusBadge(
              status: widget.controller.driveSyncService.status,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth,
          maxHeight: media.height * 0.68,
        ),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                SwitchListTile.adaptive(
                  key: const ValueKey<String>('drive-sync-enable-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-sync updated notebooks'),
                  subtitle: Text(
                    _includeJsonBackup
                        ? 'Uploads .pdf and .noteflow.json backups on save/close with retry.'
                        : 'Uploads clean .pdf exports on save/close with retry.',
                  ),
                  value: _enabled,
                  onChanged: (bool value) => setState(() => _enabled = value),
                ),
                SwitchListTile.adaptive(
                  key: const ValueKey<String>(
                    'drive-include-json-backup-switch',
                  ),
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Include editable backup (.noteflow.json)',
                  ),
                  subtitle: const Text(
                    'Off by default: syncs lightweight PDF files only.',
                  ),
                  value: _includeJsonBackup,
                  onChanged: (bool value) =>
                      setState(() => _includeJsonBackup = value),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    SizedBox(
                      height: 44,
                      child: ChoiceChip(
                        key: const ValueKey<String>('drive-mode-apps-script'),
                        label: const Text('Apps Script Bridge'),
                        selected: _mode == DriveSyncMode.appsScriptBridge,
                        onSelected: (_) => setState(
                          () => _mode = DriveSyncMode.appsScriptBridge,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 44,
                      child: ChoiceChip(
                        key: const ValueKey<String>('drive-mode-oauth'),
                        label: const Text('OAuth Bearer Token'),
                        selected: _mode == DriveSyncMode.oauthBearer,
                        onSelected: (_) => setState(
                          () => _mode = DriveSyncMode.oauthBearer,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_mode == DriveSyncMode.appsScriptBridge) ...<Widget>[
                  Text(
                    'Recommended for sideloaded iPads: avoids Bundle ID OAuth conflicts.',
                    style: TextStyle(
                      color: tokens.secondaryText,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey<String>('drive-apps-script-url'),
                    controller: _urlController,
                    decoration: const InputDecoration(
                      labelText: 'Apps Script Web App URL',
                      hintText: 'https://script.google.com/macros/s/.../exec',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey<String>('drive-apps-script-secret'),
                    controller: _secretController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Bridge Secret Token (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      SizedBox(
                        height: 44,
                        child: OutlinedButton.icon(
                          key: const ValueKey<String>(
                            'drive-copy-script-button',
                          ),
                          onPressed: _copyBridgeScript,
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          label: const Text('Copy .gs Script'),
                        ),
                      ),
                      SizedBox(
                        height: 44,
                        child: TextButton(
                          onPressed: () =>
                              setState(() => _showScript = !_showScript),
                          child: Text(
                            _showScript ? 'Hide Script' : 'View Script',
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_showScript) ...<Widget>[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: tokens.cardSurface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: tokens.hairlineDivider),
                      ),
                      child: SelectableText(
                        kGoogleAppsScriptBridgeTemplate,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: tokens.primaryText,
                        ),
                      ),
                    ),
                  ],
                ] else ...<Widget>[
                  TextField(
                    key: const ValueKey<String>('drive-oauth-token'),
                    controller: _oauthController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Google Drive OAuth Bearer Token',
                      hintText: 'ya29....',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey<String>('drive-folder-id'),
                  controller: _folderController,
                  decoration: const InputDecoration(
                    labelText: 'Google Drive Folder ID (optional)',
                    hintText: 'Leave blank to use root Drive folder',
                    border: OutlineInputBorder(),
                  ),
                ),
                AnimatedBuilder(
                  animation: widget.controller.driveSyncService,
                  builder: (BuildContext _, _) {
                    final err = widget.controller.driveSyncService.status.lastError;
                    if (err == null) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        err,
                        style: TextStyle(
                          color: tokens.destructive,
                          fontSize: 12,
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 20),
                Divider(height: 1, color: tokens.hairlineDivider),
                const SizedBox(height: 16),
                AnimatedBuilder(
                  animation: widget.controller.cloudReaderSyncService,
                  builder: (BuildContext _, _) {
                    final cloud = widget.controller.cloudReaderSyncService;
                    final authOrSyncError = _cloudLocalError ?? cloud.lastError;
                    return Column(
                      key: const ValueKey<String>('web-reader-sync-section'),
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Icon(
                              Icons.menu_book_rounded,
                              size: 20,
                              color: tokens.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Web Reader Sync',
                                style: TextStyle(
                                  color: tokens.primaryText,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            WebReaderSyncStatusBadge(status: cloud.status),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Publishes edited notebooks and newly recorded page audio when closing a notebook.',
                          style: TextStyle(
                            color: tokens.secondaryText,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          key: const ValueKey<String>('web-reader-supabase-url'),
                          controller: _cloudSupabaseUrlController,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: 'Supabase Project URL',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          key: const ValueKey<String>('web-reader-anon-key'),
                          controller: _cloudAnonKeyController,
                          decoration: const InputDecoration(
                            labelText: 'Supabase Publishable Key',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          key: const ValueKey<String>('web-reader-url'),
                          controller: _cloudReaderUrlController,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: 'Web Reader URL',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (!cloud.isAuthenticated) ...<Widget>[
                          TextField(
                            key: const ValueKey<String>('web-reader-email'),
                            controller: _cloudEmailController,
                            keyboardType: TextInputType.emailAddress,
                            autofillHints: const <String>[AutofillHints.email],
                            decoration: const InputDecoration(
                              labelText: 'Email',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            key: const ValueKey<String>('web-reader-password'),
                            controller: _cloudPasswordController,
                            obscureText: true,
                            autofillHints: const <String>[
                              AutofillHints.password,
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Password',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(
                              minHeight: 44,
                              minWidth: 44,
                            ),
                            child: FilledButton.icon(
                              key: const ValueKey<String>(
                                'web-reader-signin-button',
                              ),
                              onPressed: _isCloudSigningIn
                                  ? null
                                  : _handleCloudSignIn,
                              icon: Icon(
                                _isCloudSigningIn
                                    ? Icons.hourglass_top_rounded
                                    : Icons.login_rounded,
                                size: 18,
                              ),
                              label: Text(
                                _isCloudSigningIn
                                    ? 'Signing In...'
                                    : 'Sign In to Web Reader',
                              ),
                            ),
                          ),
                        ] else ...<Widget>[
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: tokens.cardSurface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: tokens.hairlineDivider,
                              ),
                            ),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: <Widget>[
                                Text(
                                  'Signed in: ${cloud.userEmail ?? cloud.userId}',
                                  key: const ValueKey<String>(
                                    'web-reader-signed-in-email',
                                  ),
                                  style: TextStyle(
                                    color: tokens.primaryText,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 44,
                                    minWidth: 44,
                                  ),
                                  child: OutlinedButton.icon(
                                    key: const ValueKey<String>(
                                      'web-reader-signout-button',
                                    ),
                                    onPressed: _handleCloudSignOut,
                                    icon: const Icon(
                                      Icons.logout_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('Sign Out'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: 44,
                            minWidth: 44,
                          ),
                          child: SwitchListTile.adaptive(
                            key: const ValueKey<String>(
                              'web-reader-auto-publish-switch',
                            ),
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Auto-publish when closing a notebook',
                            ),
                            subtitle: const Text(
                              'Never uploads while writing or drawing.',
                            ),
                            value: _cloudAutoPublish,
                            onChanged: (bool value) {
                              setState(() => _cloudAutoPublish = value);
                              unawaited(
                                widget.controller.cloudReaderSyncService
                                    .setAutoPublishOnClose(value),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 12,
                          runSpacing: 6,
                          children: <Widget>[
                            Text(
                              'Last synced: ${_formatLastSynced(cloud.lastSyncedAt)}',
                              key: const ValueKey<String>(
                                'web-reader-last-synced-label',
                              ),
                              style: TextStyle(
                                color: tokens.secondaryText,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              'Pending offline queue: ${cloud.pendingQueue.length}',
                              key: const ValueKey<String>(
                                'web-reader-pending-count-label',
                              ),
                              style: TextStyle(
                                color: tokens.secondaryText,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: 44,
                            minWidth: 44,
                          ),
                          child: OutlinedButton.icon(
                            key: const ValueKey<String>(
                              'web-reader-publish-all-button',
                            ),
                            onPressed: cloud.isAuthenticated &&
                                    !_isCloudPublishingAll &&
                                    !cloud.isSyncing
                                ? _handlePublishAllNow
                                : null,
                            icon: Icon(
                              _isCloudPublishingAll
                                  ? Icons.hourglass_top_rounded
                                  : Icons.cloud_upload_outlined,
                              size: 18,
                            ),
                            label: Text(
                              _isCloudPublishingAll
                                  ? 'Publishing...'
                                  : 'Publish All Now',
                            ),
                          ),
                        ),
                        if (authOrSyncError != null &&
                            authOrSyncError.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 8),
                          Text(
                            authOrSyncError,
                            key: const ValueKey<String>(
                              'web-reader-error-text',
                            ),
                            style: TextStyle(
                              color: tokens.destructive,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      actions: <Widget>[
        SizedBox(
          height: 44,
          child: OutlinedButton.icon(
            key: const ValueKey<String>('drive-sync-now-button'),
            onPressed: _enabled ? _handleSyncNow : null,
            icon: const Icon(Icons.sync_rounded, size: 18),
            label: const Text('Sync Now'),
          ),
        ),
        SizedBox(
          height: 44,
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
        SizedBox(
          height: 44,
          child: FilledButton(
            key: const ValueKey<String>('drive-save-button'),
            onPressed: () => unawaited(_handleSaveAll()),
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}

class DriveSyncStatusBadge extends StatelessWidget {
  const DriveSyncStatusBadge({super.key, required this.status});

  final DriveSyncStatus status;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final (IconData icon, String label, Color color) = switch (status.state) {
      DriveSyncState.idle => (
          Icons.cloud_done_outlined,
          'Idle',
          tokens.secondaryText,
        ),
      DriveSyncState.queued => (
          Icons.cloud_queue_rounded,
          'Queued (${status.pendingCount})',
          tokens.accent,
        ),
      DriveSyncState.syncing => (
          Icons.cloud_upload_outlined,
          'Syncing...',
          tokens.accent,
        ),
      DriveSyncState.synced => (
          Icons.cloud_done_rounded,
          'Synced',
          const Color(0xFF16A34A),
        ),
      DriveSyncState.error => (
          Icons.cloud_off_rounded,
          'Retry (${status.pendingCount})',
          tokens.destructive,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class WebReaderSyncStatusBadge extends StatelessWidget {
  const WebReaderSyncStatusBadge({super.key, required this.status});

  final CloudSyncStatus status;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final (IconData icon, String label, Color color) = switch (status.state) {
      CloudSyncState.idle => (
          Icons.menu_book_outlined,
          'Idle',
          tokens.secondaryText,
        ),
      CloudSyncState.queued => (
          Icons.schedule_rounded,
          'Queued (${status.pendingCount})',
          tokens.accent,
        ),
      CloudSyncState.syncing => (
          Icons.cloud_upload_outlined,
          'Publishing...',
          tokens.accent,
        ),
      CloudSyncState.synced => (
          Icons.cloud_done_rounded,
          'Published',
          const Color(0xFF15803D),
        ),
      CloudSyncState.error => (
          Icons.cloud_off_rounded,
          'Offline (${status.pendingCount})',
          tokens.destructive,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
