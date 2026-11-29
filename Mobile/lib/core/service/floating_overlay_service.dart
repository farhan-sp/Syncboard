import 'dart:io';
import 'package:flutter/services.dart';
import '../connection/connection_provider.dart';
import '../db/models.dart';

typedef OverlaySendTextCallback = Future<bool> Function(String text);
typedef OverlayOpenFileCallback = Future<bool> Function(String savedPath);
typedef OverlayNavigateCallback = void Function(String route);
typedef OverlayUpdateSettingCallback = Future<bool> Function(String key, dynamic value);

/// Bidirectional MethodChannel bridge to Android's native FloatingOverlayService.
class FloatingOverlayService {
  static const MethodChannel _channel = MethodChannel('com.syncboard.mobile/floating_overlay');

  static OverlaySendTextCallback? _onSendText;
  static OverlayOpenFileCallback? _onOpenFile;
  static OverlayNavigateCallback? _onNavigate;
  static OverlayUpdateSettingCallback? _onUpdateSetting;
  static bool _handlerRegistered = false;

  static void registerHandlers({
    required OverlaySendTextCallback onSendText,
    required OverlayOpenFileCallback onOpenFile,
    required OverlayNavigateCallback onNavigate,
    OverlayUpdateSettingCallback? onUpdateSetting,
  }) {
    _onSendText = onSendText;
    _onOpenFile = onOpenFile;
    _onNavigate = onNavigate;
    _onUpdateSetting = onUpdateSetting;

    if (_handlerRegistered || !Platform.isAndroid) return;
    _handlerRegistered = true;

    _channel.setMethodCallHandler(handleMethodCall);
  }

  static Future<dynamic> handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'sendText':
        final args = call.arguments as Map?;
        final text = args?['text'] as String?;
        if (text == null || text.isEmpty) return false;
        if (_onSendText != null) {
          return await _onSendText!(text);
        }
        return false;

      case 'openFile':
        final args = call.arguments as Map?;
        final savedPath = args?['savedPath'] as String?;
        if (savedPath == null || savedPath.isEmpty) return false;
        if (_onOpenFile != null) {
          return await _onOpenFile!(savedPath);
        }
        return false;

      case 'navigate':
        final args = call.arguments as Map?;
        final route = args?['route'] as String?;
        if (route != null && route.isNotEmpty) {
          _onNavigate?.call(route);
        }
        return true;

      case 'updateSetting':
        final args = call.arguments as Map?;
        final key = args?['key'] as String?;
        final value = args?['value'];
        if (key == null || key.isEmpty) return false;
        if (_onUpdateSetting != null) {
          return await _onUpdateSetting!(key, value);
        }
        return false;

      default:
        return null;
    }
  }

  static void clearHandlers() {
    _onSendText = null;
    _onOpenFile = null;
    _onNavigate = null;
    _onUpdateSetting = null;
  }

  static Future<bool> hasOverlayPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      final granted = await _channel.invokeMethod<bool>('hasOverlayPermission');
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> requestOverlayPermission() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('requestOverlayPermission');
    } catch (_) {}
  }

  static Future<bool> isVivoDevice() async {
    if (!Platform.isAndroid) return false;
    try {
      final isVivo = await _channel.invokeMethod<bool>('isVivoDevice');
      return isVivo ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> syncState(Map<String, dynamic> payload) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('syncState', payload);
    } catch (_) {}
  }

  static Future<bool> showBubble(Map<String, dynamic> payload) async {
    if (!Platform.isAndroid) return false;
    try {
      final shown = await _channel.invokeMethod<bool>('showBubble', payload);
      return shown ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> hideOverlay() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('hideOverlay');
    } catch (_) {}
  }

  static Future<void> stopOverlay() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('stopOverlay');
    } catch (_) {}
  }

  static bool resolveIsDark(ThemeModeOption themeMode, Brightness platformBrightness) {
    return switch (themeMode) {
      ThemeModeOption.dark => true,
      ThemeModeOption.light => false,
      ThemeModeOption.system => platformBrightness == Brightness.dark,
    };
  }

  /// Builds a compact, immutable snapshot of Riverpod state for the native Kotlin overlay.
  static Map<String, dynamic> buildOverlayPayload({
    required SettingsData settings,
    required Brightness platformBrightness,
    required bool isAppForeground,
    required ConnectionStatus connectionStatus,
    required DeviceItem? activeDevice,
    required List<TransferItem> transfers,
    Map<String, int> pinnedOrder = const {},
  }) {
    final isDark = resolveIsDark(settings.themeMode, platformBrightness);

    // Preserve pinned items (most recently pinned first) and newest transfers
    final pinned = transfers.where((t) => t.pinned).toList()
      ..sort((a, b) {
        final pinB = pinnedOrder[b.id] ?? 0;
        final pinA = pinnedOrder[a.id] ?? 0;
        if (pinB != pinA) return pinB.compareTo(pinA);
        return b.createdAt.compareTo(a.createdAt);
      });
    final unpinned = transfers.where((t) => !t.pinned).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    final selected = <TransferItem>[
      ...pinned.take(20),
      ...unpinned.take((40 - pinned.take(20).length).clamp(0, 40)),
    ];

    final serializedTransfers = selected.map((item) {
      final h = item.createdAt.hour.toString().padLeft(2, '0');
      final m = item.createdAt.minute.toString().padLeft(2, '0');
      return <String, dynamic>{
        'id': item.id,
        'direction': item.direction == TransferDirection.incoming ? 'in' : 'out',
        'kind': item.kind.name,
        'textBody': item.textBody,
        'fileName': item.fileName,
        'fileSize': item.fileSize,
        'savedPath': item.savedPath,
        'status': item.status.label,
        'progress': item.progress,
        'pinned': item.pinned,
        'pinnedAtMs': pinnedOrder[item.id] ?? 0,
        'createdAtMs': item.createdAt.millisecondsSinceEpoch,
        'timeLabel': '$h:$m',
      };
    }).toList();

    return <String, dynamic>{
      'enabled': settings.autoFloatingBubble,
      'isAppForeground': isAppForeground,
      'isDark': isDark,
      'connectionStatus': connectionStatus.name,
      'connectionLabel': connectionStatus.label,
      'activeDeviceName': activeDevice?.name,
      'activeDeviceHost': activeDevice != null ? '${activeDevice.lastHost}:${activeDevice.port}' : null,
      'requireFileConfirmation': settings.requireFileConfirmation,
      'themeMode': settings.themeMode.name,
      'saveFolder': settings.saveFolder,
      'transfers': serializedTransfers,
    };
  }
}
