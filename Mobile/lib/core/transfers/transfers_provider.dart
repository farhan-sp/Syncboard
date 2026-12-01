import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../connection/connection_provider.dart';
import '../db/database_service.dart';
import '../db/models.dart';
import '../db/settings_provider.dart';
import 'file_transfer_manager.dart';
import 'retention_cleanup_service.dart';
import 'text_transfer_manager.dart';

/// Persists pin timestamps (`transferId -> pinnedAtMs`) so newly pinned items
/// always sort to the very top without modifying the SQLite schema.
final pinnedOrderProvider =
    StateNotifierProvider<PinnedOrderNotifier, Map<String, int>>((ref) {
  final notifier = PinnedOrderNotifier();
  notifier.load();
  return notifier;
});

class PinnedOrderNotifier extends StateNotifier<Map<String, int>> {
  static const String _prefsKey = 'riwayat_pinned_order';

  PinnedOrderNotifier() : super(const {});

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final mapped = <String, int>{};
        for (final entry in decoded.entries) {
          if (entry.key is String && entry.value is num) {
            mapped[entry.key as String] = (entry.value as num).toInt();
          }
        }
        state = mapped;
      }
    } catch (_) {}
  }

  Future<void> setPinned(String id, bool pinned) async {
    final next = Map<String, int>.from(state);
    if (pinned) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final maxExisting = next.values.fold<int>(0, (m, v) => v > m ? v : m);
      next[id] = nowMs > maxExisting ? nowMs : maxExisting + 1;
    } else {
      next.remove(id);
    }
    state = next;
    await _persist(next);
  }

  Future<void> remove(String id) async {
    if (!state.containsKey(id)) return;
    final next = Map<String, int>.from(state)..remove(id);
    state = next;
    await _persist(next);
  }

  Future<void> clear() async {
    if (state.isEmpty) return;
    state = const {};
    await _persist(const {});
  }

  Future<void> _persist(Map<String, int> map) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(map));
    } catch (_) {}
  }
}

final fileTransferManagerProvider = Provider<FileTransferManager>((ref) {
  final connectionManager = ref.watch(connectionManagerProvider);
  final dbService = ref.watch(databaseServiceProvider);

  final manager = FileTransferManager(
    connectionManager: connectionManager,
    databaseService: dbService,
    getSaveFolder: () => ref.read(settingsProvider).saveFolder,
  );

  ref.onDispose(() {
    manager.dispose();
  });

  return manager;
});

final textTransferManagerProvider = Provider<TextTransferManager>((ref) {
  final connectionManager = ref.watch(connectionManagerProvider);
  final dbService = ref.watch(databaseServiceProvider);

  final manager = TextTransferManager(
    connectionManager: connectionManager,
    databaseService: dbService,
  );

  ref.onDispose(() {
    manager.dispose();
  });

  return manager;
});

final Provider<RetentionCleanupService> retentionCleanupServiceProvider =
    Provider<RetentionCleanupService>((ref) {
  final dbService = ref.watch(databaseServiceProvider);
  final service = RetentionCleanupService(
    databaseService: dbService,
    onRecordsCleaned: () {
      ref.read(transfersProvider.notifier).loadInitialTransfers();
    },
  );
  service.start();
  ref.onDispose(() {
    service.stop();
  });
  return service;
});

final StateNotifierProvider<TransfersNotifier, List<TransferItem>> transfersProvider =
    StateNotifierProvider<TransfersNotifier, List<TransferItem>>((ref) {
  final dbService = ref.watch(databaseServiceProvider);
  final connManager = ref.watch(connectionManagerProvider);
  final textManager = ref.watch(textTransferManagerProvider);
  final fileManager = ref.watch(fileTransferManagerProvider);

  // Keep retention cleanup service active
  ref.watch(retentionCleanupServiceProvider);

  final notifier = TransfersNotifier(
    dbService: dbService,
    textManager: textManager,
    fileManager: fileManager,
    getSettings: () => ref.read(settingsProvider),
    onPinOrderChanged: (id, pinned) {
      ref.read(pinnedOrderProvider.notifier).setPinned(id, pinned);
    },
    onItemRemoved: (id) {
      ref.read(pinnedOrderProvider.notifier).remove(id);
    },
    onAllCleared: () {
      ref.read(pinnedOrderProvider.notifier).clear();
    },
  );

  try {
    final unpairSub = connManager.peerUnpairedStream.listen((_) {
      notifier.clearLocalState();
    });
    ref.onDispose(unpairSub.cancel);
  } catch (_) {}

  notifier.loadInitialTransfers();
  return notifier;
});

class TransfersNotifier extends StateNotifier<List<TransferItem>> {
  final DatabaseService dbService;
  final TextTransferManager textManager;
  final FileTransferManager fileManager;
  final SettingsData Function() getSettings;
  final void Function(String id, bool pinned)? onPinOrderChanged;
  final void Function(String id)? onItemRemoved;
  final void Function()? onAllCleared;

  late final StreamSubscription<TransferItem> _incomingTextSub;
  late final StreamSubscription<TransferItem> _transferUpdateSub;

  TransfersNotifier({
    required this.dbService,
    required this.textManager,
    required this.fileManager,
    required this.getSettings,
    this.onPinOrderChanged,
    this.onItemRemoved,
    this.onAllCleared,
  }) : super([]) {
    // 1. Listen to incoming text stream
    _incomingTextSub = textManager.incomingTextStream.listen((incomingItem) {
      _upsertItem(incomingItem);
    });

    // 2. Listen to file transfer progress & state updates
    _transferUpdateSub = fileManager.transferUpdateStream.listen((updatedItem) {
      _upsertItem(updatedItem);
    });
  }

  @override
  void dispose() {
    _incomingTextSub.cancel();
    _transferUpdateSub.cancel();
    super.dispose();
  }

  void _upsertItem(TransferItem newItem) {
    state = [
      ...state.where((item) => item.id != newItem.id),
      newItem,
    ];
  }

  Future<void> loadInitialTransfers() async {
    try {
      final items = await dbService.getAllTransfers();
      state = items;
    } catch (_) {}
  }

  Future<TransferItem> sendText(String text, {String? targetDeviceId}) async {
    final devId = targetDeviceId ?? 'desktop';
    final isUrl = TextTransferManager.isWebUrl(text);

    final tempId = 'temp-${DateTime.now().millisecondsSinceEpoch}';
    final tempItem = TransferItem(
      id: tempId,
      deviceId: devId,
      direction: TransferDirection.outgoing,
      kind: isUrl ? TransferKind.link : TransferKind.text,
      textBody: text, // Preserved without trimming
      status: TransferStatus.sending,
      createdAt: DateTime.now(),
    );

    state = [...state, tempItem];

    try {
      final settings = getSettings();
      final resultItem = await textManager.sendText(
        body: text,
        targetDeviceId: devId,
        retentionMode: settings.retentionMode,
        retentionDurationMinutes: settings.retentionDurationMinutes,
      );

      state = [
        for (final item in state)
          if (item.id == tempId) resultItem else item
      ];
      return resultItem;
    } catch (_) {
      final failedItem = tempItem.copyWith(status: TransferStatus.failed);
      state = [
        for (final item in state)
          if (item.id == tempId) failedItem else item
      ];
      return failedItem;
    }
  }

  Future<TransferItem> sendFile(File file, {required String targetDeviceId, bool isPhoto = false}) async {
    return await fileManager.sendFile(
      file: file,
      targetDeviceId: targetDeviceId,
      isPhoto: isPhoto,
    );
  }

  Future<void> togglePin(String id) async {
    TransferItem? current;
    for (final t in state) {
      if (t.id == id) {
        current = t;
        break;
      }
    }
    if (current == null) return;

    final newPinned = !current.pinned;
    onPinOrderChanged?.call(id, newPinned);
    await dbService.setTransferPinned(id, newPinned);

    state = [
      for (final item in state)
        if (item.id == id) item.copyWith(pinned: newPinned) else item
    ];
  }

  Future<void> delete(String id) async {
    onItemRemoved?.call(id);
    await dbService.deleteTransfer(id);
    state = state.where((item) => item.id != id).toList();
  }

  Future<void> clearAll() async {
    onAllCleared?.call();
    await dbService.clearAllTransfers();
    state = [];
  }

  void clearLocalState() {
    onAllCleared?.call();
    state = [];
  }

  Future<void> retry(String id) async {
    TransferItem? item;
    for (final t in state) {
      if (t.id == id) {
        item = t;
        break;
      }
    }
    if (item == null) return;

    if (item.kind == TransferKind.text || item.kind == TransferKind.link) {
      final settings = getSettings();
      final updated = await textManager.retrySendText(
        item,
        retentionDurationMinutes: settings.retentionDurationMinutes,
      );
      state = [
        for (final it in state)
          if (it.id == id) updated else it
      ];
    } else if (item.savedPath != null) {
      final file = File(item.savedPath!);
      if (file.existsSync()) {
        await fileManager.sendFile(
          file: file,
          targetDeviceId: item.deviceId,
          isPhoto: item.kind == TransferKind.photo,
        );
      }
    }
  }

  void cancel(String id) {
    fileManager.cancelTransfer(id);
    dbService.updateTransferStatus(id, TransferStatus.cancelled);
    state = [
      for (final item in state)
        if (item.id == id) item.copyWith(status: TransferStatus.cancelled) else item
    ];
  }
}
