import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme_tokens.dart';
import '../../models/app_settings.dart';
import '../../state/noteflow_controller.dart';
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
  late DriveSyncMode _mode;
  late TextEditingController _urlController;
  late TextEditingController _secretController;
  late TextEditingController _oauthController;
  late TextEditingController _folderController;
  bool _showScript = false;

  @override
  void initState() {
    super.initState();
    final settings = widget.controller.settings;
    _enabled = settings.driveSyncEnabled;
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
  }

  @override
  void dispose() {
    _urlController.dispose();
    _secretController.dispose();
    _oauthController.dispose();
    _folderController.dispose();
    super.dispose();
  }

  void _saveSettings() {
    final url = _urlController.text.trim();
    final secret = _secretController.text.trim();
    final token = _oauthController.text.trim();
    final folder = _folderController.text.trim();
    widget.controller.updateDriveSyncSettings(
      enabled: _enabled,
      mode: _mode,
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

  Future<void> _handleSyncNow() async {
    _saveSettings();
    final ok = await widget.controller.syncAllToDriveNow();
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Synced notebooks (.pdf + .noteflow.json) to Google Drive.'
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
                  subtitle: const Text(
                    'Uploads .pdf and .noteflow.json backups on save/close with retry.',
                  ),
                  value: _enabled,
                  onChanged: (bool value) => setState(() => _enabled = value),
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
            onPressed: () {
              _saveSettings();
              Navigator.of(context).pop();
            },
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
