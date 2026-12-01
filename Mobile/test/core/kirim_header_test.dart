import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:syncboard_mobile/core/connection/connection_manager.dart';
import 'package:syncboard_mobile/core/connection/connection_provider.dart';
import 'package:syncboard_mobile/core/db/database_service.dart';
import 'package:syncboard_mobile/core/db/models.dart';
import 'package:syncboard_mobile/core/transfers/file_transfer_manager.dart';
import 'package:syncboard_mobile/core/transfers/text_transfer_manager.dart';
import 'package:syncboard_mobile/core/transfers/transfers_provider.dart';
import 'package:syncboard_mobile/features/kirim/kirim_screen.dart';
import 'package:syncboard_mobile/shared/theme/app_theme.dart';

class _FakeTransfersNotifier extends TransfersNotifier {
  _FakeTransfersNotifier(List<TransferItem> initial)
      : super(
          dbService: DatabaseService(),
          textManager: TextTransferManager(
            connectionManager: _FakeConnectionManager(),
            databaseService: DatabaseService(),
          ),
          fileManager: FileTransferManager(
            connectionManager: _FakeConnectionManager(),
            databaseService: DatabaseService(),
          ),
          getSettings: () => SettingsData(deviceId: 'p1', deviceName: 'Phone'),
        ) {
    state = initial;
  }
}

class _FakeConnectionManager extends Fake implements ConnectionManager {
  @override
  Stream<dynamic> get messageStream => const Stream.empty();
  @override
  Stream<ConnectionStatus> get statusStream => const Stream.empty();
  @override
  Stream<String> get peerUnpairedStream => const Stream.empty();
}

class _FakeActiveDeviceNotifier extends ActiveDeviceNotifier {
  final DeviceItem? _initial;
  _FakeActiveDeviceNotifier(this._initial);

  @override
  Future<DeviceItem?> build() async => _initial;
}

void main() {
  testWidgets('KirimScreen header, banner, empty state, and Send button state work properly',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('disconnected'),
        overrides: [
          activeDeviceProvider.overrideWith(() => _FakeActiveDeviceNotifier(null)),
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

    expect(find.text('SyncBoard'), findsOneWidget);
    expect(find.text('Tidak terhubung'), findsOneWidget);
    expect(find.text('Belum ada perangkat yang terhubung'), findsOneWidget);
    expect(find.text('Mulai Kirim'), findsOneWidget);
    expect(find.text('Kirim pesan, tautan atau file'), findsOneWidget);

    // Send button should be disabled when input is empty
    final emptySendBtn = tester.widget<IconButton>(find.byType(IconButton).last);
    expect(emptySendBtn.onPressed, isNull);

    // Typing text activates and brightens the Send button
    await tester.enterText(find.byType(TextField), 'Halo SyncBoard');
    await tester.pump();
    final activeSendBtn = tester.widget<IconButton>(find.byType(IconButton).last);
    expect(activeSendBtn.onPressed, isNotNull);

    final now = DateTime(2026, 11, 29, 0, 50);
    final mockDevice = DeviceItem(
      deviceId: 'desk-1',
      name: 'DESKTOP-RIJAL',
      certFingerprint: 'ab' * 32,
      lastHost: '192.168.1.10',
      port: 48620,
      pairedAt: now,
      lastConnectedAt: now,
      isActive: true,
    );
    final mockTransfer = TransferItem(
      id: 't1',
      deviceId: 'desk-1',
      direction: TransferDirection.outgoing,
      kind: TransferKind.text,
      textBody: 'Halo SyncBoard',
      status: TransferStatus.done,
      createdAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('connected'),
        overrides: [
          activeDeviceProvider.overrideWith(() => _FakeActiveDeviceNotifier(mockDevice)),
          connectionStatusProvider.overrideWith((ref) => ConnectionStatus.connected),
          transfersProvider.overrideWith((ref) => _FakeTransfersNotifier([mockTransfer])),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const KirimScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('DESKTOP-RIJAL'), findsOneWidget);
    expect(find.text('Terhubung'), findsOneWidget);
    expect(find.text('Mulai Kirim'), findsNothing);
    expect(find.text('Halo SyncBoard'), findsOneWidget);

    final greenDots = tester.widgetList<Container>(find.byType(Container)).where((c) {
      final dec = c.decoration;
      return dec is BoxDecoration &&
          dec.shape == BoxShape.circle &&
          dec.color == const Color(0xFF22C55E);
    });
    expect(greenDots.length, equals(1));
  });

  testWidgets('Tapping Pasangkan in KirimScreen pushes /pasangkan and allows navigating back',
      (WidgetTester tester) async {
    final router = GoRouter(
      initialLocation: '/kirim',
      routes: [
        GoRoute(
          path: '/kirim',
          builder: (_, __) => const KirimScreen(),
        ),
        GoRoute(
          path: '/pasangkan',
          builder: (_, __) => Scaffold(
            appBar: AppBar(title: const Text('Pasangkan Perangkat')),
            body: const Center(child: Text('Pairing Placeholder')),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeDeviceProvider.overrideWith(() => _FakeActiveDeviceNotifier(null)),
          connectionStatusProvider.overrideWith((ref) => ConnectionStatus.disconnected),
          transfersProvider.overrideWith((ref) => _FakeTransfersNotifier([])),
        ],
        child: MaterialApp.router(
          theme: AppTheme.darkTheme,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pasangkan'));
    await tester.pumpAndSettle();

    expect(find.text('Pasangkan Perangkat'), findsOneWidget);
    expect(router.canPop(), isTrue);
    expect(find.byType(BackButton), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('Mulai Kirim'), findsOneWidget);
  });
}
