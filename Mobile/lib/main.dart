import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'core/connection/connection_provider.dart';
import 'core/db/models.dart';
import 'core/db/settings_provider.dart';
import 'core/service/floating_overlay_service.dart';
import 'core/share/share_receiver_service.dart';
import 'core/transfers/file_transfer_manager.dart';
import 'core/transfers/transfers_provider.dart';
import 'features/kirim/incoming_file_sheet.dart';
import 'features/kirim/share_confirmation_dialog.dart';
import 'router/app_router.dart';
import 'shared/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('id_ID', null);
  runApp(const ProviderScope(child: SyncBoardApp()));
}

class SyncBoardApp extends ConsumerStatefulWidget {
  const SyncBoardApp({super.key});

  @override
  ConsumerState<SyncBoardApp> createState() => _SyncBoardAppState();
}

class _SyncBoardAppState extends ConsumerState<SyncBoardApp> with WidgetsBindingObserver {
  StreamSubscription<SharedContent>? _shareSub;
  StreamSubscription<IncomingFileOfferEvent>? _offerSub;
  StreamSubscription<String>? _peerUnpairedSub;
  final IncomingFileOfferCoordinator _incomingOfferCoordinator = IncomingFileOfferCoordinator();

  final List<ProviderSubscription<dynamic>> _overlaySubscriptions = [];
  bool _isAppForeground = true;
  Timer? _syncDebounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ShareReceiverService.init();

    _shareSub = ShareReceiverService.sharedContentStream.listen((sharedContent) {
      ShareReceiverService.consumePendingInitialContent();
      _presentShareDialog(sharedContent);
    });

    _initFloatingOverlayBridge();
    _offerSub = ref.read(fileTransferManagerProvider).incomingOfferStream.listen(_handleIncomingFileOffer);
    _peerUnpairedSub = ref.read(connectionManagerProvider).peerUnpairedStream.listen((_) {
      if (!mounted) return;
      ref.read(activeDeviceProvider.notifier).setDevice(null);
      ref.read(trustedDevicesProvider.notifier).clearLocalState();
      ref.read(transfersProvider.notifier).clearLocalState();
      _syncOverlayStateNow();

      final navContext = rootNavigatorKey.currentContext;
      if (navContext != null && navContext.mounted) {
        final messenger = ScaffoldMessenger.maybeOf(navContext);
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          const SnackBar(
            content: Text("Koneksi diputuskan. Pasangan dan seluruh riwayat telah dihapus."),
          ),
        );
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncOverlayStateNow();
      final pendingShare = ShareReceiverService.consumePendingInitialContent();
      if (pendingShare != null) {
        _presentShareDialog(pendingShare);
      }
    });
  }

  void _presentShareDialog(SharedContent sharedContent) {
    final navContext = rootNavigatorKey.currentContext;
    if (navContext != null && navContext.mounted) {
      showDialog(
        context: navContext,
        builder: (ctx) => ShareConfirmationDialog(content: sharedContent),
      );
    }
  }

  void _initFloatingOverlayBridge() {
    FloatingOverlayService.registerHandlers(
      onSendText: (text) async {
        final activeDevice = ref.read(activeDeviceProvider).valueOrNull;
        final status = ref.read(connectionStatusProvider);
        if (activeDevice == null || status != ConnectionStatus.connected) {
          return false;
        }
        final sent = await ref.read(transfersProvider.notifier).sendText(
              text,
              targetDeviceId: activeDevice.deviceId,
            );
        return sent.status == TransferStatus.done;
      },
      onOpenFile: (savedPath) async {
        try {
          await FileTransferManager.openFileSafely(savedPath);
          return true;
        } catch (_) {
          return false;
        }
      },
      onNavigate: (route) {
        if (route == '/pasangkan') {
          final hasPaired = ref.read(trustedDevicesProvider).isNotEmpty ||
              ref.read(activeDeviceProvider).valueOrNull != null;
          if (hasPaired) {
            appRouter.go('/perangkat');
          } else {
            appRouter.go('/kirim');
            appRouter.push('/pasangkan');
          }
        } else if (route == '/riwayat' || route == '/perangkat' || route == '/pengaturan') {
          appRouter.go(route);
        } else {
          appRouter.go('/kirim');
        }
      },
      onUpdateSetting: (key, value) async {
        final notifier = ref.read(settingsProvider.notifier);
        if (key == 'requireFileConfirmation' && value is bool) {
          await notifier.updateRequireConfirmation(value);
          return true;
        }
        if (key == 'themeMode' && value is String) {
          final mode = ThemeModeOption.values.firstWhere(
            (m) => m.name == value,
            orElse: () => ThemeModeOption.system,
          );
          await notifier.updateThemeMode(mode);
          return true;
        }
        return false;
      },
    );

    _overlaySubscriptions.addAll([
      ref.listenManual<SettingsData>(settingsProvider, (prev, next) {
        if (prev?.autoFloatingBubble == true && !next.autoFloatingBubble) {
          FloatingOverlayService.stopOverlay();
        } else {
          _syncOverlayStateNow();
        }
      }),
      ref.listenManual<ConnectionStatus>(connectionStatusProvider, (_, __) {
        _syncOverlayStateNow();
      }),
      ref.listenManual<AsyncValue<DeviceItem?>>(activeDeviceProvider, (_, __) {
        _syncOverlayStateNow();
      }),
      ref.listenManual<List<TransferItem>>(transfersProvider, (_, __) {
        _scheduleOverlaySync();
      }),
      ref.listenManual<Map<String, int>>(pinnedOrderProvider, (_, __) {
        _scheduleOverlaySync();
      }),
    ]);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppForeground = true;
      FloatingOverlayService.hideOverlay();
      _syncOverlayStateNow();
      ref.read(retentionCleanupServiceProvider).runCleanup();
    } else if (state == AppLifecycleState.paused) {
      _isAppForeground = false;
      _handleAppMinimized();
    }
  }

  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    _syncOverlayStateNow();
  }

  Future<void> _handleAppMinimized() async {
    final settings = ref.read(settingsProvider);
    if (!settings.autoFloatingBubble) {
      await FloatingOverlayService.hideOverlay();
      return;
    }

    final hasPermission = await FloatingOverlayService.hasOverlayPermission();
    if (!hasPermission || _isAppForeground) {
      await _syncOverlayStateNow();
      return;
    }

    await FloatingOverlayService.showBubble(_buildCurrentOverlayPayload());
  }

  void _scheduleOverlaySync() {
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(milliseconds: 60), () {
      if (mounted) {
        _syncOverlayStateNow();
      }
    });
  }

  Future<void> _syncOverlayStateNow() async {
    await FloatingOverlayService.syncState(_buildCurrentOverlayPayload());
  }

  Map<String, dynamic> _buildCurrentOverlayPayload() {
    final settings = ref.read(settingsProvider);
    final connectionStatus = ref.read(connectionStatusProvider);
    final activeDevice = ref.read(activeDeviceProvider).valueOrNull;
    final transfers = ref.read(transfersProvider);
    final pinnedOrder = ref.read(pinnedOrderProvider);
    final platformBrightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;

    return FloatingOverlayService.buildOverlayPayload(
      settings: settings,
      platformBrightness: platformBrightness,
      isAppForeground: _isAppForeground,
      connectionStatus: connectionStatus,
      activeDevice: activeDevice,
      transfers: transfers,
      pinnedOrder: pinnedOrder,
    );
  }

  void _handleIncomingFileOffer(IncomingFileOfferEvent event) {
    _incomingOfferCoordinator.enqueue(
      event: event,
      readSettings: () => ref.read(settingsProvider),
      getNavigatorContext: () => rootNavigatorKey.currentContext,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncDebounce?.cancel();
    for (final sub in _overlaySubscriptions) {
      sub.close();
    }
    _overlaySubscriptions.clear();
    FloatingOverlayService.clearHandlers();
    _shareSub?.cancel();
    _offerSub?.cancel();
    _peerUnpairedSub?.cancel();
    ShareReceiverService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);

    final themeMode = switch (settings.themeMode) {
      ThemeModeOption.system => ThemeMode.system,
      ThemeModeOption.light => ThemeMode.light,
      ThemeModeOption.dark => ThemeMode.dark,
    };

    return MaterialApp.router(
      title: 'SyncBoard',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      routerConfig: appRouter,
    );
  }
}
