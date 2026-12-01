import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../db/database_service.dart';
import '../db/models.dart';
import '../secrets/secure_storage_service.dart';
import 'connection_manager.dart';

enum ConnectionStatus {
  connected('Terhubung'),
  connecting('Menghubungkan'),
  disconnected('Tidak terhubung');

  final String label;
  const ConnectionStatus(this.label);
}

final databaseServiceProvider = Provider<DatabaseService>((ref) {
  return DatabaseService();
});

final secureStorageServiceProvider = Provider<ISecureStorageService>((ref) {
  return SecureStorageService();
});

// ConnectionManager singleton provider
final connectionManagerProvider = Provider<ConnectionManager>((ref) {
  final secureStorage = ref.watch(secureStorageServiceProvider);
  final dbService = ref.watch(databaseServiceProvider);

  final manager = ConnectionManager(
    secureStorage: secureStorage,
    databaseService: dbService,
  );

  ref.onDispose(() {
    manager.dispose();
  });

  return manager;
});

// Connection status stream provider
final connectionStatusProvider = StateProvider<ConnectionStatus>((ref) {
  final manager = ref.watch(connectionManagerProvider);
  final sub = manager.statusStream.listen((newStatus) {
    ref.controller.state = newStatus;
  });
  ref.onDispose(sub.cancel);
  return manager.status;
});

// ─────────────────────────────────────────────────────────────────────────────
// FIX: activeDeviceProvider — Gunakan AsyncNotifier agar tidak ada race condition.
// ─────────────────────────────────────────────────────────────────────────────
final activeDeviceProvider =
    AsyncNotifierProvider<ActiveDeviceNotifier, DeviceItem?>(
  ActiveDeviceNotifier.new,
);

class ActiveDeviceNotifier extends AsyncNotifier<DeviceItem?> {
  bool _hasManualUpdate = false;
  DeviceItem? _manualDevice;

  @override
  Future<DeviceItem?> build() async {
    _hasManualUpdate = false;
    final dbService = ref.read(databaseServiceProvider);
    final connManager = ref.read(connectionManagerProvider);

    DeviceItem? active;
    try {
      active = await dbService.getActiveDevice();
    } catch (_) {
      return _hasManualUpdate ? _manualDevice : null;
    }

    if (_hasManualUpdate) {
      return _manualDevice;
    }

    try {
      final sub = connManager.peerUnpairedStream.listen((_) {
        setDevice(null);
      });
      ref.onDispose(sub.cancel);
    } catch (_) {}

    if (active != null && connManager.status == ConnectionStatus.disconnected) {
      // Mulai koneksi secara async tanpa memblokir state awal AsyncData(active),
      // sambil tetap menangkap error agar tidak terjadi unhandled exception.
      unawaited(connManager.connectToDevice(active).catchError((_) {}));
    }

    return active;
  }

  /// Memperbarui state device aktif secara sinkron (mis. saat rename, connect, disconnect).
  void setDevice(DeviceItem? device) {
    _hasManualUpdate = true;
    _manualDevice = device;
    state = AsyncData(device);
  }

  /// Dipanggil setelah pairing berhasil atau pengguna memilih device.
  Future<void> setActiveDevice(DeviceItem device) async {
    setDevice(device);
    final connManager = ref.read(connectionManagerProvider);
    if (connManager.status == ConnectionStatus.disconnected) {
      try {
        await connManager.connectToDevice(device);
      } catch (_) {}
    }
  }

  /// Dipanggil saat pengguna menekan "Putuskan".
  Future<void> disconnect() async {
    final connManager = ref.read(connectionManagerProvider);
    await connManager.unpairAndClearAll(
      notifyPeer: true,
      reason: 'Diputuskan oleh ponsel',
    );
    setDevice(null);
  }

  /// Dipanggil saat pengguna menghapus pasangan perangkat.
  Future<void> unpair(String deviceId) async {
    final connManager = ref.read(connectionManagerProvider);
    await connManager.unpairAndClearAll(
      deviceId: deviceId,
      notifyPeer: true,
      reason: 'Diputuskan oleh ponsel',
    );
    setDevice(null);
  }
}

// All trusted paired devices
final trustedDevicesProvider = StateNotifierProvider<TrustedDevicesNotifier, List<DeviceItem>>((ref) {
  final dbService = ref.watch(databaseServiceProvider);
  final connManager = ref.watch(connectionManagerProvider);
  final notifier = TrustedDevicesNotifier(dbService);
  notifier.loadDevices();
  try {
    final sub = connManager.peerUnpairedStream.listen((_) {
      notifier.clearLocalState();
    });
    ref.onDispose(sub.cancel);
  } catch (_) {}
  return notifier;
});

class TrustedDevicesNotifier extends StateNotifier<List<DeviceItem>> {
  final DatabaseService _dbService;

  TrustedDevicesNotifier(this._dbService) : super([]);

  Future<void> loadDevices() async {
    try {
      final devices = await _dbService.getAllDevices();
      state = devices;
    } catch (_) {
      // If DB is in memory or test environment
    }
  }

  Future<void> rename(String deviceId, String newName) async {
    await _dbService.updateDeviceName(deviceId, newName);
    state = [
      for (final dev in state)
        if (dev.deviceId == deviceId) dev.copyWith(name: newName) else dev
    ];
  }

  Future<void> unpair(String deviceId) async {
    await _dbService.deleteDevice(deviceId);
    state = state.where((dev) => dev.deviceId != deviceId).toList();
  }

  Future<void> setActive(String? deviceId) async {
    await _dbService.setActiveDevice(deviceId);
    state = [
      for (final dev in state)
        dev.copyWith(isActive: dev.deviceId == deviceId)
    ];
  }

  void addDevice(DeviceItem device) {
    state = [device];
  }

  void clearLocalState() {
    state = [];
  }
}
