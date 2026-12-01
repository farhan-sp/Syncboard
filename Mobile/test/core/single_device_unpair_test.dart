import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncboard_mobile/core/connection/connection_manager.dart';
import 'package:syncboard_mobile/core/connection/connection_provider.dart';
import 'package:syncboard_mobile/core/crypto/crypto_utils.dart';
import 'package:syncboard_mobile/core/db/database_service.dart';
import 'package:syncboard_mobile/core/db/models.dart';
import 'package:syncboard_mobile/core/db/settings_provider.dart';
import 'package:syncboard_mobile/core/pairing/pairing_manager.dart';
import 'package:syncboard_mobile/core/protocol/protocol_constants.dart';
import 'package:syncboard_mobile/core/protocol/protocol_models.dart';
import 'package:syncboard_mobile/core/secrets/secure_storage_service.dart';
import 'package:syncboard_mobile/core/transfers/file_transfer_manager.dart';
import 'package:syncboard_mobile/core/transfers/text_transfer_manager.dart';
import 'package:syncboard_mobile/core/transfers/transfers_provider.dart';
import 'package:syncboard_mobile/features/kirim/kirim_screen.dart';
import 'package:syncboard_mobile/features/pairing/pairing_screen.dart';
import 'package:syncboard_mobile/features/perangkat/perangkat_screen.dart';
import 'package:syncboard_mobile/shared/theme/app_theme.dart';

class _TrackingDatabaseService extends Fake implements DatabaseService {
  final List<DeviceItem> devices = [];
  final List<TransferItem> transfers = [];
  int clearAllDevicesCalls = 0;
  int clearAllTransfersCalls = 0;

  @override
  Future<List<DeviceItem>> getAllDevices() async => List.unmodifiable(devices);

  @override
  Future<DeviceItem?> getActiveDevice() async {
    for (final d in devices) {
      if (d.isActive) return d;
    }
    return null;
  }

  @override
  Future<void> setActiveDevice(String? deviceId) async {
    for (var i = 0; i < devices.length; i++) {
      devices[i] = devices[i].copyWith(isActive: devices[i].deviceId == deviceId);
    }
  }

  @override
  Future<void> clearAllDevices() async {
    clearAllDevicesCalls++;
    devices.clear();
  }

  @override
  Future<void> clearAllTransfers() async {
    clearAllTransfersCalls++;
    transfers.clear();
  }

  @override
  Future<List<TransferItem>> getAllTransfers() async => List.unmodifiable(transfers);
}

class _FakeConnectionManager extends Fake implements ConnectionManager {
  @override
  Stream<dynamic> get messageStream => const Stream.empty();
  @override
  Stream<ConnectionStatus> get statusStream => const Stream.empty();
  @override
  Stream<String> get peerUnpairedStream => const Stream.empty();
  @override
  ConnectionStatus get status => ConnectionStatus.disconnected;
}

class _FakeActiveDeviceNotifier extends ActiveDeviceNotifier {
  final DeviceItem? _initial;
  _FakeActiveDeviceNotifier(this._initial);

  @override
  Future<DeviceItem?> build() async => _initial;
}

class _FakeTrustedDevicesNotifier extends TrustedDevicesNotifier {
  _FakeTrustedDevicesNotifier(List<DeviceItem> initial) : super(_TrackingDatabaseService()) {
    state = initial;
  }

  @override
  Future<void> loadDevices() async {}
}

class _FakeTransfersNotifier extends TransfersNotifier {
  _FakeTransfersNotifier(List<TransferItem> initial)
      : super(
          dbService: _TrackingDatabaseService(),
          textManager: TextTransferManager(
            connectionManager: _FakeConnectionManager(),
            databaseService: _TrackingDatabaseService(),
          ),
          fileManager: FileTransferManager(
            connectionManager: _FakeConnectionManager(),
            databaseService: _TrackingDatabaseService(),
          ),
          getSettings: () => SettingsData(deviceId: 'p1', deviceName: 'Phone'),
        ) {
    state = initial;
  }
}

DeviceItem _sampleDevice({bool isActive = true}) {
  final now = DateTime(2026, 12, 1, 20, 0);
  return DeviceItem(
    deviceId: 'desktop-001',
    name: 'DESKTOP-SYNC',
    certFingerprint: 'ab' * 32,
    lastHost: '127.0.0.1',
    port: 48620,
    pairedAt: now,
    lastConnectedAt: now,
    isActive: isActive,
  );
}

Future<({HttpServer server, Stream<WebSocket> sockets, int port})> _startLoopbackWsServer() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final controller = StreamController<WebSocket>();
  server.listen((HttpRequest req) async {
    if (WebSocketTransformer.isUpgradeRequest(req)) {
      final ws = await WebSocketTransformer.upgrade(req);
      controller.add(ws);
    } else {
      req.response.statusCode = 200;
      await req.response.close();
    }
  });
  return (server: server, sockets: controller.stream, port: server.port);
}

Future<void> _authenticateServerSocket(
  WebSocket serverWs,
  String clientSecret, {
  void Function(dynamic raw)? onPostAuthMessage,
  void Function()? onDone,
}) async {
  final authCompleter = Completer<void>();
  bool authed = false;

  serverWs.listen(
    (raw) {
      if (!authed && raw is String) {
        final msg = jsonDecode(raw) as Map<String, dynamic>;
        if (msg['type'] == ProtocolConstants.typeAuthHello) {
          serverWs.add(jsonEncode({'type': ProtocolConstants.typeAuthChallenge, 'challenge': 'chal-123'}));
        } else if (msg['type'] == ProtocolConstants.typeAuthResponse) {
          final expected = CryptoUtils.computeAuthHmac(clientSecret, 'chal-123', '');
          expect(msg['signature'], isNotEmpty);
          expect(expected.length, 64);
          serverWs.add(jsonEncode({
            'type': ProtocolConstants.typeAuthOk,
            'deviceId': 'desktop-001',
            'deviceName': 'DESKTOP-SYNC',
          }));
          authed = true;
          if (!authCompleter.isCompleted) authCompleter.complete();
        }
        return;
      }
      if (authed) {
        onPostAuthMessage?.call(raw);
      }
    },
    onDone: onDone,
  );

  return authCompleter.future;
}

void main() {
  group('1-to-1 Pairing & Bi-directional Unpair + History Wipe', () {
    test('PairingManager rejects pairing when already paired to 1 device', () async {
      final secureStorage = InMemorySecureStorageService();
      final db = _TrackingDatabaseService()..devices.add(_sampleDevice());
      final manager = PairingManager(
        secureStorage: secureStorage,
        databaseService: db,
      );

      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final qr = QrPayload(
        v: 1,
        deviceId: 'desktop-002',
        deviceName: 'Other PC',
        hosts: ['127.0.0.1'],
        port: 48620,
        certFingerprint: 'cd' * 32,
        pairToken: 'tok-xyz',
        expiresAt: nowSec + 120,
      );

      expect(
        () => manager.initiatePairing(qr: qr, phoneDeviceName: 'Pixel'),
        throwsA(isA<AlreadyPairedException>()),
      );
    });

    test('Desktop sending device.unpair wipes Mobile secrets, devices, and transfers', () async {
      final srv = await _startLoopbackWsServer();
      addTearDown(() => srv.server.close(force: true));

      final secureStorage = InMemorySecureStorageService();
      const secret = 'super-secret-32-bytes';
      await secureStorage.storeClientSecret('desktop-001', secret);

      final db = _TrackingDatabaseService();
      final dev = _sampleDevice();
      db.devices.add(dev);
      db.transfers.add(TransferItem(
        id: 'tr-1',
        deviceId: 'desktop-001',
        direction: TransferDirection.incoming,
        kind: TransferKind.text,
        textBody: 'Halo',
        status: TransferStatus.done,
        createdAt: DateTime.now(),
      ));

      final conn = ConnectionManager(
        secureStorage: secureStorage,
        databaseService: db,
        socketConnector: (d) => WebSocket.connect('ws://127.0.0.1:${srv.port}'),
      );
      addTearDown(conn.dispose);

      final serverSocketFuture = srv.sockets.first;
      final connectFuture = conn.connectToDevice(dev);
      final serverWs = await serverSocketFuture;
      await _authenticateServerSocket(serverWs, secret);
      await connectFuture;

      expect(conn.status, ConnectionStatus.connected);

      final unpairedCompleter = Completer<String>();
      final sub = conn.peerUnpairedStream.listen((reason) {
        if (!unpairedCompleter.isCompleted) unpairedCompleter.complete(reason);
      });
      addTearDown(sub.cancel);

      serverWs.add(jsonEncode({
        'type': ProtocolConstants.typeDeviceUnpair,
        'reason': 'Diputuskan oleh desktop',
      }));
      await serverWs.close(ProtocolConstants.wsCloseCodeUnpaired, 'Diputuskan oleh desktop');

      final reason = await unpairedCompleter.future.timeout(const Duration(seconds: 3));
      expect(reason, 'Diputuskan oleh desktop');
      expect(conn.status, ConnectionStatus.disconnected);
      expect(await secureStorage.getClientSecret('desktop-001'), isNull);
      expect(db.devices, isEmpty);
      expect(db.transfers, isEmpty);
      expect(db.clearAllDevicesCalls, greaterThanOrEqualTo(1));
      expect(db.clearAllTransfersCalls, greaterThanOrEqualTo(1));
    });

    test('Offline reconnect receiving auth.revoked wipes Mobile pairing & history', () async {
      final srv = await _startLoopbackWsServer();
      addTearDown(() => srv.server.close(force: true));

      final secureStorage = InMemorySecureStorageService();
      await secureStorage.storeClientSecret('desktop-001', 'secret-1');
      final db = _TrackingDatabaseService()..devices.add(_sampleDevice());
      db.transfers.add(TransferItem(
        id: 'tr-2',
        deviceId: 'desktop-001',
        direction: TransferDirection.outgoing,
        kind: TransferKind.text,
        textBody: 'Belum sempat baca',
        status: TransferStatus.done,
        createdAt: DateTime.now(),
      ));

      final conn = ConnectionManager(
        secureStorage: secureStorage,
        databaseService: db,
        socketConnector: (d) => WebSocket.connect('ws://127.0.0.1:${srv.port}'),
      );
      addTearDown(conn.dispose);

      final unpairedCompleter = Completer<String>();
      final sub = conn.peerUnpairedStream.listen((r) {
        if (!unpairedCompleter.isCompleted) unpairedCompleter.complete(r);
      });
      addTearDown(sub.cancel);

      final serverWsFuture = srv.sockets.first;
      unawaited(conn.connectToDevice(_sampleDevice()));
      final serverWs = await serverWsFuture;

      await serverWs.firstWhere((raw) {
        final m = jsonDecode(raw as String) as Map<String, dynamic>;
        return m['type'] == ProtocolConstants.typeAuthHello;
      });
      serverWs.add(jsonEncode({
        'type': ProtocolConstants.typeAuthRevoked,
        'reason': 'Perangkat dicabut saat offline',
      }));
      await serverWs.close(4401, 'Revoked');

      final reason = await unpairedCompleter.future.timeout(const Duration(seconds: 3));
      expect(reason, 'Perangkat dicabut saat offline');
      expect(await secureStorage.getClientSecret('desktop-001'), isNull);
      expect(db.devices, isEmpty);
      expect(db.transfers, isEmpty);
    });

    test('Mobile unpairAndClearAll sends device.unpair + 4410 and wipes local DB', () async {
      final srv = await _startLoopbackWsServer();
      addTearDown(() => srv.server.close(force: true));

      final secureStorage = InMemorySecureStorageService();
      const secret = 'secret-2';
      await secureStorage.storeClientSecret('desktop-001', secret);
      final db = _TrackingDatabaseService()..devices.add(_sampleDevice());
      db.transfers.add(TransferItem(
        id: 'tr-3',
        deviceId: 'desktop-001',
        direction: TransferDirection.incoming,
        kind: TransferKind.text,
        textBody: 'Akan dihapus',
        status: TransferStatus.done,
        createdAt: DateTime.now(),
      ));

      final conn = ConnectionManager(
        secureStorage: secureStorage,
        databaseService: db,
        socketConnector: (d) => WebSocket.connect('ws://127.0.0.1:${srv.port}'),
      );
      addTearDown(conn.dispose);

      final receivedUnpair = Completer<int?>();
      bool sawDeviceUnpairMsg = false;

      final serverWsFuture = srv.sockets.first;
      final connectFuture = conn.connectToDevice(_sampleDevice());
      final serverWs = await serverWsFuture;
      await _authenticateServerSocket(
        serverWs,
        secret,
        onPostAuthMessage: (raw) {
          if (raw is String) {
            final msg = jsonDecode(raw) as Map<String, dynamic>;
            if (msg['type'] == ProtocolConstants.typeDeviceUnpair) {
              sawDeviceUnpairMsg = true;
            }
          }
        },
        onDone: () {
          if (!receivedUnpair.isCompleted) {
            receivedUnpair.complete(serverWs.closeCode);
          }
        },
      );
      await connectFuture;

      await conn.unpairAndClearAll(deviceId: 'desktop-001');
      final closeCode = await receivedUnpair.future.timeout(const Duration(seconds: 3));

      expect(sawDeviceUnpairMsg, isTrue);
      expect(closeCode, ProtocolConstants.wsCloseCodeUnpaired);
      expect(await secureStorage.getClientSecret('desktop-001'), isNull);
      expect(db.devices, isEmpty);
      expect(db.transfers, isEmpty);
    });

    test('Normal network disconnect preserves secret, device, and transfer history', () async {
      final srv = await _startLoopbackWsServer();
      addTearDown(() => srv.server.close(force: true));

      final secureStorage = InMemorySecureStorageService();
      const secret = 'secret-3';
      await secureStorage.storeClientSecret('desktop-001', secret);
      final db = _TrackingDatabaseService()..devices.add(_sampleDevice());
      db.transfers.add(TransferItem(
        id: 'tr-4',
        deviceId: 'desktop-001',
        direction: TransferDirection.incoming,
        kind: TransferKind.text,
        textBody: 'Tetap ada saat Wi-Fi putus',
        status: TransferStatus.done,
        createdAt: DateTime.now(),
      ));

      final conn = ConnectionManager(
        secureStorage: secureStorage,
        databaseService: db,
        socketConnector: (d) => WebSocket.connect('ws://127.0.0.1:${srv.port}'),
      );
      addTearDown(conn.dispose);

      bool unpairedFired = false;
      final sub = conn.peerUnpairedStream.listen((_) => unpairedFired = true);
      addTearDown(sub.cancel);

      final serverWsFuture = srv.sockets.first;
      final connectFuture = conn.connectToDevice(_sampleDevice());
      final serverWs = await serverWsFuture;
      await _authenticateServerSocket(serverWs, secret);
      await connectFuture;

      await serverWs.close(1000, 'Wi-Fi drop');
      await Future.delayed(const Duration(milliseconds: 150));

      expect(unpairedFired, isFalse);
      expect(await secureStorage.getClientSecret('desktop-001'), secret);
      expect(db.devices.length, 1);
      expect(db.transfers.length, 1);
    });
  });

  group('Mobile UI hides QR when paired & unifies disconnect button', () {
    testWidgets('PerangkatScreen hides Pasangkan button and Hapus Pasangan when paired',
        (WidgetTester tester) async {
      final dev = _sampleDevice();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeDeviceProvider.overrideWith(() => _FakeActiveDeviceNotifier(dev)),
            trustedDevicesProvider.overrideWith((ref) => _FakeTrustedDevicesNotifier([dev])),
            connectionStatusProvider.overrideWith((ref) => ConnectionStatus.connected),
            connectionManagerProvider.overrideWithValue(_FakeConnectionManager()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const PerangkatScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Perangkat Terpasang (1/1)'), findsOneWidget);
      expect(find.text('Pasangkan Perangkat Baru'), findsNothing);
      expect(find.text('Putuskan'), findsOneWidget);
      expect(find.text('Hapus Pasangan'), findsNothing);
    });

    testWidgets('KirimScreen hides Pasangkan QR button when paired (even if temporarily offline)',
        (WidgetTester tester) async {
      final dev = _sampleDevice(isActive: false);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeDeviceProvider.overrideWith(() => _FakeActiveDeviceNotifier(dev)),
            trustedDevicesProvider.overrideWith((ref) => _FakeTrustedDevicesNotifier([dev])),
            connectionStatusProvider.overrideWith((ref) => ConnectionStatus.disconnected),
            transfersProvider.overrideWith((ref) => _FakeTransfersNotifier([])),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const KirimScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pasangkan'), findsNothing);
      expect(find.text('Perangkat'), findsOneWidget);
      expect(find.textContaining('Menghubungkan ulang ke DESKTOP-SYNC'), findsOneWidget);
    });

    testWidgets('PairingScreen hides scanner when already paired', (WidgetTester tester) async {
      final dev = _sampleDevice();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeDeviceProvider.overrideWith(() => _FakeActiveDeviceNotifier(dev)),
            trustedDevicesProvider.overrideWith((ref) => _FakeTrustedDevicesNotifier([dev])),
            connectionManagerProvider.overrideWithValue(_FakeConnectionManager()),
            settingsProvider.overrideWith((ref) => SettingsNotifier()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const PairingScreen(requestCameraPermissionOnInit: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Perangkat Sudah Terhubung'), findsOneWidget);
      expect(find.text('Buka Menu Perangkat'), findsOneWidget);
      expect(find.text('Arahkan kamera ke kode QR yang tampil di desktop SyncBoard'), findsNothing);
    });
  });
}
