import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncboard_mobile/core/connection/connection_manager.dart';
import 'package:syncboard_mobile/core/connection/connection_provider.dart';
import 'package:syncboard_mobile/core/db/database_service.dart';
import 'package:syncboard_mobile/core/db/models.dart';
import 'package:syncboard_mobile/core/db/settings_provider.dart';
import 'package:syncboard_mobile/core/pairing/pairing_manager.dart';
import 'package:syncboard_mobile/core/protocol/protocol_models.dart';
import 'package:syncboard_mobile/core/secrets/secure_storage_service.dart';
import 'package:syncboard_mobile/features/pairing/pairing_screen.dart';
import 'package:syncboard_mobile/shared/theme/app_theme.dart';

class _FakeWebSocket extends Fake implements WebSocket {
  @override
  Future close([int? code, String? reason]) async {}
}

class _FakeStreamSubscription extends Fake implements StreamSubscription<dynamic> {
  @override
  Future<void> cancel() async {}
}

class _FakeConnectionManager extends Fake implements ConnectionManager {
  DeviceItem? connectedTo;

  @override
  Stream<dynamic> get messageStream => const Stream.empty();

  @override
  Stream<ConnectionStatus> get statusStream => const Stream.empty();

  @override
  Stream<String> get peerUnpairedStream => const Stream.empty();

  @override
  ConnectionStatus get status => ConnectionStatus.disconnected;

  @override
  Future<void> connectToDevice(DeviceItem device) async {
    connectedTo = device;
  }
}

class _FakeTrustedDevicesNotifier extends TrustedDevicesNotifier {
  _FakeTrustedDevicesNotifier() : super(DatabaseService());
}

class _FakeSettingsNotifier extends SettingsNotifier {
  _FakeSettingsNotifier() : super();
}

class _FakeActiveDeviceNotifier extends ActiveDeviceNotifier {
  @override
  Future<DeviceItem?> build() async => null;
}

class _FakePairingManager extends PairingManager {
  bool shouldRejectOnApproval = false;
  bool shouldFailOnInitiate = false;

  _FakePairingManager()
      : super(
          secureStorage: InMemorySecureStorageService(),
          databaseService: DatabaseService(),
        );

  @override
  Future<PairingSession> initiatePairing({
    required QrPayload qr,
    required String phoneDeviceName,
  }) async {
    if (shouldFailOnInitiate) {
      throw PairingRejectedException('Pemasangan ditolak oleh desktop.');
    }
    return PairingSession(
      qrPayload: qr,
      verificationCode: '123-456',
      clientSecret: 'secret-123',
      connectedHost: qr.hosts.first,
      webSocket: _FakeWebSocket(),
      approvalFuture: Future.value(
        DeviceItem(
          deviceId: qr.deviceId,
          name: qr.deviceName,
          certFingerprint: qr.certFingerprint,
          lastHost: qr.hosts.first,
          port: qr.port,
          pairedAt: DateTime.now(),
          lastConnectedAt: DateTime.now(),
          isActive: true,
        ),
      ),
      socketSubscription: _FakeStreamSubscription(),
    );
  }

  @override
  Future<DeviceItem> awaitDesktopApproval(PairingSession session) async {
    if (shouldRejectOnApproval) {
      throw PairingRejectedException('Pemasangan ditolak oleh aplikasi desktop.');
    }
    return session.approvalFuture;
  }

  @override
  void cancelPairing(PairingSession session) {}
}

String _makeQrJson({required int expiresAtOffsetSeconds}) {
  final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return jsonEncode(
    QrPayload(
      v: 1,
      deviceId: 'desktop-kerja',
      deviceName: 'PC Kerja Rijal',
      hosts: ['192.168.1.50'],
      port: 48620,
      certFingerprint: 'SHA256:AA:BB:CC:DD',
      pairToken: 'token-123',
      expiresAt: nowSec + expiresAtOffsetSeconds,
    ).toJson(),
  );
}

void main() {
  testWidgets(
      'PairingScreen removes quick-test area while preserving failure notifications and showing success notification',
      (WidgetTester tester) async {
    final qrController = StreamController<String>();
    addTearDown(qrController.close);

    final fakePairingManager = _FakePairingManager();
    final fakeConnManager = _FakeConnectionManager();
    final trustedNotifier = _FakeTrustedDevicesNotifier();
    final settingsNotifier = _FakeSettingsNotifier();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeDeviceProvider.overrideWith(() => _FakeActiveDeviceNotifier()),
          connectionManagerProvider.overrideWithValue(fakeConnManager),
          trustedDevicesProvider.overrideWith((ref) => trustedNotifier),
          settingsProvider.overrideWith((ref) => settingsNotifier),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: PairingScreen(
            pairingManager: fakePairingManager,
            requestCameraPermissionOnInit: false,
            testQrStream: qrController.stream,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Quick-test area and simulator buttons are completely removed
    expect(find.text('Opsi Uji Coba Cepat (Simulator QR Desktop):'), findsNothing);
    expect(find.text('Uji Pindai QR Valid (Desktop)'), findsNothing);
    expect(find.text('Uji QR Kedaluwarsa (Error Handling)'), findsNothing);

    // 1st failure notification: expired QR code
    qrController.add(_makeQrJson(expiresAtOffsetSeconds: -60));
    await tester.pumpAndSettle();
    expect(find.text('Kode QR Kedaluwarsa'), findsOneWidget);
    expect(
      find.text('Kode QR telah kedaluwarsa. Silakan segarkan di desktop.'),
      findsOneWidget,
    );

    // Dismiss failure banner
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Kode QR Kedaluwarsa'), findsNothing);

    // 2nd failure notification: pairing rejected by desktop
    fakePairingManager.shouldRejectOnApproval = true;
    qrController.add(_makeQrJson(expiresAtOffsetSeconds: 120));
    await tester.pumpAndSettle();
    expect(find.text('Konfirmasi Pemasangan'), findsOneWidget);
    await tester.tap(find.text('Pasangkan'));
    await tester.pumpAndSettle();
    expect(find.text('Pemasangan Ditolak'), findsOneWidget);
    expect(
      find.text('Pemasangan ditolak oleh aplikasi desktop.'),
      findsOneWidget,
    );

    // Dismiss 2nd failure banner
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    // Success flow: valid QR + desktop approval -> success notification dialog & SnackBar
    fakePairingManager.shouldRejectOnApproval = false;
    qrController.add(_makeQrJson(expiresAtOffsetSeconds: 120));
    await tester.pumpAndSettle();
    expect(find.text('Konfirmasi Pemasangan'), findsOneWidget);

    await tester.tap(find.text('Pasangkan'));
    await tester.pumpAndSettle();

    expect(find.text('Pemasangan Perangkat Berhasil'), findsOneWidget);
    expect(
      find.text(
        "Perangkat 'PC Kerja Rijal' telah berhasil dipasangkan dan siap digunakan.",
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();

    expect(
      find.text('Pemasangan perangkat berhasil: PC Kerja Rijal'),
      findsOneWidget,
    );
    expect(fakeConnManager.connectedTo?.name, equals('PC Kerja Rijal'));
  });
}
