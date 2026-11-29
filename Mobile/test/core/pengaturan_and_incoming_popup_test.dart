import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncboard_mobile/core/db/models.dart';
import 'package:syncboard_mobile/core/db/settings_provider.dart';
import 'package:syncboard_mobile/core/protocol/protocol_models.dart';
import 'package:syncboard_mobile/core/transfers/file_transfer_manager.dart';
import 'package:syncboard_mobile/features/kirim/incoming_file_sheet.dart';
import 'package:syncboard_mobile/features/pengaturan/pengaturan_screen.dart';
import 'package:syncboard_mobile/shared/theme/app_theme.dart';

class _TestSettingsNotifier extends SettingsNotifier {
  _TestSettingsNotifier() : super();

  bool get currentRequireFileConfirmation => state.requireFileConfirmation;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.syncboard.mobile/floating_overlay'),
      (call) async {
        if (call.method == 'hasOverlayPermission' ||
            call.method == 'isVivoDevice') {
          return false;
        }
        return null;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.syncboard.mobile/floating_overlay'),
      null,
    );
  });

  testWidgets(
      'PengaturanScreen renders updated wording and toggles requireFileConfirmation',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(480, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final settingsNotifier = _TestSettingsNotifier();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith((ref) => settingsNotifier),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const PengaturanScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Menghapus riwayat hanya berlaku di perangkat ini; berkas yang tersimpan di perangkat lain tidak ikut terhapus.',
      ),
      findsOneWidget,
    );
    expect(find.text('Konfirmasi Penerimaan File'), findsOneWidget);
    expect(
      find.text(
        'Tampilkan pilihan konfirmasi Terima / Tolak untuk setiap tawaran berkas masuk dari desktop.',
      ),
      findsOneWidget,
    );
    expect(find.text('Mode Mengambang'), findsOneWidget);
    expect(
      find.text(
        'Menampilkan gelembung SyncBoard di tepi layar saat aplikasi diminimalkan untuk mengakses chat & riwayat dengan cepat.',
      ),
      findsOneWidget,
    );

    expect(find.text('Konfirmasi Penerimaan Berkas'), findsNothing);
    expect(find.text('Mode Mengambang Otomatis'), findsNothing);

    expect(settingsNotifier.currentRequireFileConfirmation, isTrue);
    await tester.tap(find.text('Konfirmasi Penerimaan File'));
    await tester.pumpAndSettle();
    expect(settingsNotifier.currentRequireFileConfirmation, isFalse);

    await tester.tap(find.text('Konfirmasi Penerimaan File'));
    await tester.pumpAndSettle();
    expect(settingsNotifier.currentRequireFileConfirmation, isTrue);

    await tester.scrollUntilVisible(
      find.text('Permudah transfer teks, tautan atau file'),
      300,
    );
    expect(
      find.text('Permudah transfer teks, tautan atau file'),
      findsOneWidget,
    );
  });

  testWidgets(
      'IncomingFileOfferCoordinator shows pop-up dialog, handles Terima/Tolak in FIFO queue, and auto-accepts when disabled',
      (WidgetTester tester) async {
    final navKey = GlobalKey<NavigatorState>();
    var settings = SettingsData(
      deviceId: 'phone-1',
      deviceName: 'Ponsel Uji',
      saveFolder: 'Unduhan/SyncBoard',
      requireFileConfirmation: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        theme: AppTheme.darkTheme,
        home: const Scaffold(body: Center(child: Text('Home'))),
      ),
    );
    await tester.pumpAndSettle();

    final coordinator = IncomingFileOfferCoordinator();

    final event1 = IncomingFileOfferEvent(
      offer: FileOfferMessage(
        id: 'offer-1',
        name: 'laporan.pdf',
        size: 2048,
        mime: 'application/pdf',
        sha256: 'abc123',
      ),
      senderDeviceName: 'Laptop Kerja',
      decisionCompleter: Completer<bool>(),
    );

    final event2 = IncomingFileOfferEvent(
      offer: FileOfferMessage(
        id: 'offer-2',
        name: 'foto_trip.jpg',
        size: 4096,
        mime: 'image/jpeg',
        sha256: 'def456',
      ),
      senderDeviceName: 'Laptop Kerja',
      decisionCompleter: Completer<bool>(),
    );

    unawaited(
      coordinator.enqueue(
        event: event1,
        readSettings: () => settings,
        getNavigatorContext: () => navKey.currentContext,
      ),
    );
    unawaited(
      coordinator.enqueue(
        event: event2,
        readSettings: () => settings,
        getNavigatorContext: () => navKey.currentContext,
      ),
    );
    await tester.pumpAndSettle();

    // First pop-up is visible; second waits cleanly in FIFO queue
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('Konfirmasi File Masuk'), findsOneWidget);
    expect(find.text('Dari Laptop Kerja'), findsOneWidget);
    expect(find.text('laporan.pdf'), findsOneWidget);
    expect(find.text('foto_trip.jpg'), findsNothing);

    // Tapping outside cannot dismiss pop-up unintentionally
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('laporan.pdf'), findsOneWidget);

    // Accept first file -> resolves true and opens second pop-up
    await tester.tap(find.text('Terima'));
    await tester.pumpAndSettle();
    expect(await event1.decisionCompleter.future, isTrue);

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('foto_trip.jpg'), findsOneWidget);

    // Reject second file -> resolves false and closes dialog
    await tester.tap(find.text('Tolak'));
    await tester.pumpAndSettle();
    expect(await event2.decisionCompleter.future, isFalse);
    expect(find.byType(Dialog), findsNothing);

    // When requireFileConfirmation is disabled, auto-accepts with no dialog
    settings = settings.copyWith(requireFileConfirmation: false);
    final event3 = IncomingFileOfferEvent(
      offer: FileOfferMessage(
        id: 'offer-3',
        name: 'auto_ok.zip',
        size: 512,
        mime: 'application/zip',
        sha256: 'ghi789',
      ),
      senderDeviceName: 'Laptop Kerja',
      decisionCompleter: Completer<bool>(),
    );

    await coordinator.enqueue(
      event: event3,
      readSettings: () => settings,
      getNavigatorContext: () => navKey.currentContext,
    );
    await tester.pumpAndSettle();

    expect(await event3.decisionCompleter.future, isTrue);
    expect(find.byType(Dialog), findsNothing);
  });
}
