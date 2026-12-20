import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../models/app_settings.dart';
import '../editor_controller.dart';

/// Native Apple Pencil hardware gesture events emitted by iOS
/// `UIPencilInteractionDelegate`.
enum ApplePencilGesture {
  doubleTap,
  squeeze,
}

String applePencilGestureActionLabel(ApplePencilGestureAction action) {
  switch (action) {
    case ApplePencilGestureAction.toggleEraser:
      return 'Toggle Eraser';
    case ApplePencilGestureAction.switchLastTool:
      return 'Switch to Last Tool';
    case ApplePencilGestureAction.toggleColorPalette:
      return 'Toggle Color Palette';
    case ApplePencilGestureAction.undo:
      return 'Undo Last Action';
    case ApplePencilGestureAction.none:
      return 'Off';
  }
}

/// Bridges the iOS `com.noteflow/apple_pencil` [MethodChannel] to Dart.
///
/// Channel calls are strictly guarded behind
/// `!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS`. Tests can invoke
/// [handleMethodCall] or [simulateGesture] directly on any platform.
class ApplePencilService {
  ApplePencilService({
    MethodChannel? channel,
    this.onGesture,
    this.isIosOverride,
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.noteflow/apple_pencil';

  final MethodChannel _channel;
  final ValueChanged<ApplePencilGesture>? onGesture;
  final bool? isIosOverride;

  bool _attached = false;

  bool get isSupportedPlatform =>
      isIosOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  bool get isAttached => _attached;

  void attach() {
    if (_attached || !isSupportedPlatform) {
      return;
    }
    _channel.setMethodCallHandler(handleMethodCall);
    _attached = true;
  }

  void detach() {
    if (!_attached) {
      return;
    }
    if (isSupportedPlatform) {
      _channel.setMethodCallHandler(null);
    }
    _attached = false;
  }

  /// Parses an incoming method call and forwards recognized gestures to
  /// [onGesture]. Safe to invoke directly in unit and widget tests.
  Future<void> handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'doubleTap':
        onGesture?.call(ApplePencilGesture.doubleTap);
      case 'squeeze':
        onGesture?.call(ApplePencilGesture.squeeze);
      default:
        break;
    }
  }

  /// Deterministically dispatches a simulated gesture (for tests or debug UI).
  void simulateGesture(ApplePencilGesture gesture) {
    onGesture?.call(gesture);
  }
}

/// Executes a configured [ApplePencilGestureAction] against [editorController]
/// and optional UI callbacks.
void dispatchApplePencilAction(
  ApplePencilGestureAction action, {
  required EditorController editorController,
  VoidCallback? onToggleColorPalette,
}) {
  switch (action) {
    case ApplePencilGestureAction.toggleEraser:
      editorController.toggleEraser();
    case ApplePencilGestureAction.switchLastTool:
      editorController.switchLastTool();
    case ApplePencilGestureAction.toggleColorPalette:
      onToggleColorPalette?.call();
    case ApplePencilGestureAction.undo:
      if (editorController.canUndo) {
        editorController.undo();
      }
    case ApplePencilGestureAction.none:
      break;
  }
}
