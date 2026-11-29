import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncboard_mobile/core/connection/connection_provider.dart';
import 'package:syncboard_mobile/core/db/models.dart';
import 'package:syncboard_mobile/core/service/floating_overlay_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Floating Overlay Payload & Settings', () {
    test('SettingsData defaults autoFloatingBubble to false and supports copyWith', () {
      final defaults = SettingsData(
        deviceId: 'phone-1',
        deviceName: 'Ponsel Uji',
      );
      expect(defaults.autoFloatingBubble, isFalse);

      final enabled = defaults.copyWith(autoFloatingBubble: true);
      expect(enabled.autoFloatingBubble, isTrue);
      expect(enabled.deviceId, equals('phone-1'));
      expect(enabled.deviceName, equals('Ponsel Uji'));
    });

    test('resolveIsDark respects light, dark, and system theme modes', () {
      expect(
        FloatingOverlayService.resolveIsDark(ThemeModeOption.light, Brightness.dark),
        isFalse,
      );
      expect(
        FloatingOverlayService.resolveIsDark(ThemeModeOption.dark, Brightness.light),
        isTrue,
      );
      expect(
        FloatingOverlayService.resolveIsDark(ThemeModeOption.system, Brightness.dark),
        isTrue,
      );
      expect(
        FloatingOverlayService.resolveIsDark(ThemeModeOption.system, Brightness.light),
        isFalse,
      );
    });

    test('buildOverlayPayload preserves pinned and newest transfers and connection info', () {
      final now = DateTime(2026, 11, 28, 21, 30);
      final settings = SettingsData(
        deviceId: 'phone-1',
        deviceName: 'Ponsel Uji',
        themeMode: ThemeModeOption.dark,
        autoFloatingBubble: true,
      );
      final device = DeviceItem(
        deviceId: 'desk-1',
        name: 'DESKTOP-RIJAL',
        certFingerprint: 'ab' * 32,
        lastHost: '192.168.1.25',
        port: 48620,
        pairedAt: now,
        lastConnectedAt: now,
        isActive: true,
      );

      final transfers = [
        TransferItem(
          id: 'tr-1',
          deviceId: 'desk-1',
          direction: TransferDirection.incoming,
          kind: TransferKind.link,
          textBody: 'https://syncboard.local',
          status: TransferStatus.done,
          pinned: true,
          createdAt: now.subtract(const Duration(hours: 2)),
        ),
        TransferItem(
          id: 'tr-2',
          deviceId: 'desk-1',
          direction: TransferDirection.outgoing,
          kind: TransferKind.text,
          textBody: 'Halo Desktop',
          status: TransferStatus.done,
          pinned: false,
          createdAt: now,
        ),
      ];

      final payload = FloatingOverlayService.buildOverlayPayload(
        settings: settings,
        platformBrightness: Brightness.light,
        isAppForeground: false,
        connectionStatus: ConnectionStatus.connected,
        activeDevice: device,
        transfers: transfers,
      );

      expect(payload['enabled'], isTrue);
      expect(payload['isAppForeground'], isFalse);
      expect(payload['isDark'], isTrue);
      expect(payload['connectionStatus'], equals('connected'));
      expect(payload['connectionLabel'], equals('Terhubung'));
      expect(payload['activeDeviceName'], equals('DESKTOP-RIJAL'));
      expect(payload['activeDeviceHost'], equals('192.168.1.25:48620'));
      expect(payload['requireFileConfirmation'], isTrue);
      expect(payload['themeMode'], equals('dark'));
      expect(payload['saveFolder'], equals('Unduhan/SyncBoard'));

      final list = payload['transfers'] as List<dynamic>;
      expect(list.length, equals(2));
      expect((list.first as Map)['id'], equals('tr-1'));
      expect((list.first as Map)['pinned'], isTrue);
      expect((list[1] as Map)['direction'], equals('out'));
      expect((list[1] as Map)['timeLabel'], equals('21:30'));
    });

    test('handleMethodCall dispatches updateSetting and navigate routes cleanly', () async {
      String? navigatedRoute;
      String? updatedKey;
      dynamic updatedValue;

      FloatingOverlayService.registerHandlers(
        onSendText: (_) async => true,
        onOpenFile: (_) async => true,
        onNavigate: (route) => navigatedRoute = route,
        onUpdateSetting: (key, value) async {
          updatedKey = key;
          updatedValue = value;
          return true;
        },
      );
      addTearDown(FloatingOverlayService.clearHandlers);

      final navOk = await FloatingOverlayService.handleMethodCall(
        const MethodCall('navigate', {'route': '/pengaturan'}),
      );
      expect(navOk, isTrue);
      expect(navigatedRoute, equals('/pengaturan'));

      final settingOk = await FloatingOverlayService.handleMethodCall(
        const MethodCall('updateSetting', {'key': 'themeMode', 'value': 'light'}),
      );
      expect(settingOk, isTrue);
      expect(updatedKey, equals('themeMode'));
      expect(updatedValue, equals('light'));
    });
  });
}
