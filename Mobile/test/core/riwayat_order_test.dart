import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:syncboard_mobile/core/connection/connection_manager.dart';
import 'package:syncboard_mobile/core/connection/connection_provider.dart';
import 'package:syncboard_mobile/core/db/database_service.dart';
import 'package:syncboard_mobile/core/db/models.dart';
import 'package:syncboard_mobile/core/transfers/file_transfer_manager.dart';
import 'package:syncboard_mobile/core/transfers/text_transfer_manager.dart';
import 'package:syncboard_mobile/core/transfers/transfers_provider.dart';
import 'package:syncboard_mobile/features/riwayat/riwayat_screen.dart';
import 'package:syncboard_mobile/shared/theme/app_theme.dart';

class _FakeConnectionManager extends Fake implements ConnectionManager {
  @override
  Stream<dynamic> get messageStream => const Stream.empty();
  @override
  Stream<ConnectionStatus> get statusStream => const Stream.empty();
  @override
  Stream<String> get peerUnpairedStream => const Stream.empty();
}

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

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID', null);
  });

  test('PinnedOrderNotifier assigns strictly increasing timestamps for sequential pins', () async {
    final notifier = PinnedOrderNotifier();
    await notifier.setPinned('item-1', true);
    await notifier.setPinned('item-2', true);

    expect(notifier.state['item-2']!, greaterThan(notifier.state['item-1']!));

    await notifier.setPinned('item-1', false);
    expect(notifier.state.containsKey('item-1'), isFalse);
  });

  testWidgets('RiwayatScreen removes Disematkan filter chip and orders most-recently-pinned first then newest below',
      (WidgetTester tester) async {
    final now = DateTime.now();
    final olderText = TransferItem(
      id: 'text-old',
      deviceId: 'desk-1',
      direction: TransferDirection.incoming,
      kind: TransferKind.text,
      textBody: 'Pesan Lama Disematkan Pertama',
      status: TransferStatus.done,
      pinned: true,
      createdAt: now.subtract(const Duration(minutes: 30)),
    );
    final newerLink = TransferItem(
      id: 'link-mid',
      deviceId: 'desk-1',
      direction: TransferDirection.outgoing,
      kind: TransferKind.link,
      textBody: 'https://syncboard.local',
      status: TransferStatus.done,
      pinned: false,
      createdAt: now.subtract(const Duration(minutes: 10)),
    );
    final newestFile = TransferItem(
      id: 'file-new',
      deviceId: 'desk-1',
      direction: TransferDirection.incoming,
      kind: TransferKind.file,
      fileName: 'dokumen_baru.pdf',
      fileSize: 2048,
      status: TransferStatus.done,
      pinned: false,
      createdAt: now.subtract(const Duration(minutes: 2)),
    );
    final secondPinnedFile = TransferItem(
      id: 'file-pin-2',
      deviceId: 'desk-1',
      direction: TransferDirection.outgoing,
      kind: TransferKind.file,
      fileName: 'pin_kedua_paling_atas.zip',
      fileSize: 4096,
      status: TransferStatus.done,
      pinned: true,
      createdAt: now.subtract(const Duration(hours: 2)),
    );

    final pinnedNotifier = PinnedOrderNotifier()
      ..state = {
        'text-old': 1000,
        'file-pin-2': 2000, // pinned more recently, even though createdAt is older
      };

    // Pass items in scrambled list order to prove explicit sorting works
    final scrambled = [newerLink, olderText, secondPinnedFile, newestFile];

    tester.view.physicalSize = const Size(480, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          transfersProvider.overrideWith((ref) => _FakeTransfersNotifier(scrambled)),
          pinnedOrderProvider.overrideWith((ref) => pinnedNotifier),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const RiwayatScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Sub tab "Disematkan" chip is removed
    expect(find.text('Disematkan'), findsNothing);
    expect(find.text('Semua'), findsOneWidget);
    expect(find.text('Teks'), findsOneWidget);
    expect(find.text('Tautan'), findsOneWidget);
    expect(find.text('Foto'), findsOneWidget);
    expect(find.text('File'), findsOneWidget);

    // 2. Verify vertical Y order:
    // file-pin-2 (pinned latest) < text-old (pinned earlier) < file-new (newest unpinned) < link-mid (older unpinned)
    final yPinLatest = tester.getTopLeft(find.text('pin_kedua_paling_atas.zip')).dy;
    final yPinEarlier = tester.getTopLeft(find.text('Pesan Lama Disematkan Pertama')).dy;
    final yNewestUnpinned = tester.getTopLeft(find.text('dokumen_baru.pdf')).dy;
    final yOlderUnpinned = tester.getTopLeft(find.text('https://syncboard.local')).dy;

    expect(yPinLatest, lessThan(yPinEarlier));
    expect(yPinEarlier, lessThan(yNewestUnpinned));
    expect(yNewestUnpinned, lessThan(yOlderUnpinned));
  });
}
