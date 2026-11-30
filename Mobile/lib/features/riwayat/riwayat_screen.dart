import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/db/models.dart';
import '../../core/transfers/transfers_provider.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/transfer_status_chip.dart';

enum RiwayatFilter {
  all('Semua'),
  text('Teks'),
  link('Tautan'),
  photo('Foto'),
  file('File');

  final String label;
  const RiwayatFilter(this.label);
}

class RiwayatScreen extends ConsumerStatefulWidget {
  const RiwayatScreen({super.key});

  @override
  ConsumerState<RiwayatScreen> createState() => _RiwayatScreenState();
}

class _RiwayatScreenState extends ConsumerState<RiwayatScreen> {
  RiwayatFilter _selectedFilter = RiwayatFilter.all;
  String _searchQuery = '';
  final Set<String> _selectedItemIds = {};
  bool _isSelectionMode = false;

  List<TransferItem> _filterItems(List<TransferItem> allItems) {
    return allItems.where((item) {
      switch (_selectedFilter) {
        case RiwayatFilter.all:
          break;
        case RiwayatFilter.text:
          if (item.kind != TransferKind.text) return false;
          break;
        case RiwayatFilter.link:
          if (item.kind != TransferKind.link) return false;
          break;
        case RiwayatFilter.photo:
          if (item.kind != TransferKind.photo) return false;
          break;
        case RiwayatFilter.file:
          if (item.kind != TransferKind.file) return false;
          break;
      }

      if (_searchQuery.isNotEmpty) {
        final query = _searchQuery.toLowerCase();
        final textMatches = item.textBody?.toLowerCase().contains(query) ?? false;
        final fileMatches = item.fileName?.toLowerCase().contains(query) ?? false;
        if (!textMatches && !fileMatches) return false;
      }

      return true;
    }).toList();
  }

  Map<String, List<TransferItem>> _groupByDate(List<TransferItem> items) {
    final Map<String, List<TransferItem>> groups = {};
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));

    for (final item in items) {
      final itemDate = DateTime(item.createdAt.year, item.createdAt.month, item.createdAt.day);
      String label;
      if (itemDate == today) {
        label = "Hari Ini";
      } else if (itemDate == yesterday) {
        label = "Kemarin";
      } else {
        label = DateFormat('d MMMM yyyy', 'id_ID').format(item.createdAt);
      }
      groups.putIfAbsent(label, () => []).add(item);
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final allTransfers = ref.watch(transfersProvider);
    final pinnedOrder = ref.watch(pinnedOrderProvider);
    final filteredTransfers = _filterItems(allTransfers);

    final pinnedTransfers = filteredTransfers.where((t) => t.pinned).toList()
      ..sort((a, b) {
        final pinB = pinnedOrder[b.id] ?? 0;
        final pinA = pinnedOrder[a.id] ?? 0;
        if (pinB != pinA) return pinB.compareTo(pinA);
        return b.createdAt.compareTo(a.createdAt);
      });

    final nonPinnedTransfers = filteredTransfers.where((t) => !t.pinned).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    final groupedTransfers = _groupByDate(nonPinnedTransfers);

    return Scaffold(
      backgroundColor: p.chatBg,
      appBar: AppBar(
        title: _isSelectionMode
            ? Text("${_selectedItemIds.length} Dipilih")
            : const Text("Riwayat"),
        leading: _isSelectionMode
            ? IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  setState(() {
                    _isSelectionMode = false;
                    _selectedItemIds.clear();
                  });
                },
              )
            : null,
        actions: [
          if (_isSelectionMode) ...[
            IconButton(
              icon: Icon(Icons.push_pin_rounded, color: p.accent),
              tooltip: "Sematkan / Lepas Sematan",
              onPressed: () async {
                final ids = _selectedItemIds.toList();
                setState(() {
                  _isSelectionMode = false;
                  _selectedItemIds.clear();
                });
                final notifier = ref.read(transfersProvider.notifier);
                for (final id in ids) {
                  await notifier.togglePin(id);
                }
              },
            ),
            IconButton(
              icon: Icon(Icons.delete_rounded, color: p.dangerText),
              tooltip: "Hapus Dipilih",
              onPressed: () async {
                final ids = _selectedItemIds.toList();
                setState(() {
                  _isSelectionMode = false;
                  _selectedItemIds.clear();
                });
                final notifier = ref.read(transfersProvider.notifier);
                for (final id in ids) {
                  await notifier.delete(id);
                }
              },
            ),
          ] else ...[
            if (allTransfers.isNotEmpty)
              IconButton(
                icon: Icon(Icons.delete_sweep_rounded, color: p.textSecondary),
                tooltip: "Hapus Semua",
                onPressed: () => _confirmClearAll(context),
              ),
          ],
        ],
      ),
      body: Column(
        children: [
          // Search Field matching Desktop inset input
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: TextField(
              onChanged: (val) => setState(() => _searchQuery = val.trim()),
              style: TextStyle(color: p.text, fontSize: 13),
              decoration: InputDecoration(
                hintText: "Cari riwayat transfer...",
                hintStyle: TextStyle(color: p.textMuted, fontSize: 13),
                prefixIcon: Icon(Icons.search_rounded, size: 19, color: p.textMuted),
                filled: true,
                fillColor: p.surfaceInset,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: p.border, width: 1),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: p.accent, width: 1.5),
                ),
              ),
            ),
          ),

          // Filter Chips aligned with Desktop chip-border & accent
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: RiwayatFilter.values.map((f) {
                final isSelected = _selectedFilter == f;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    onTap: () => setState(() => _selectedFilter = f),
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(
                        color: isSelected ? p.accent : p.surface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: isSelected ? p.accent : p.chipBorder,
                          width: 1,
                        ),
                      ),
                      child: Text(
                        f.label,
                        style: TextStyle(
                          color: isSelected ? p.onAccent : p.textSecondary,
                          fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),

          // Retention Explanatory Banner
          Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: p.surfaceInset,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.border, width: 1),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 15, color: p.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    "Menghapus riwayat hanya berlaku di perangkat ini; berkas yang tersimpan tetap ada di penyimpanan.",
                    style: TextStyle(fontSize: 11, color: p.textMuted, height: 1.35),
                  ),
                ),
              ],
            ),
          ),

          // Main List
          Expanded(
            child: filteredTransfers.isEmpty
                ? _buildEmptyState(p)
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                    children: [
                      // Pinned Section
                      if (pinnedTransfers.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              Icon(Icons.push_pin_rounded, size: 15, color: p.accent),
                              const SizedBox(width: 6),
                              Text(
                                "DISEMATKAN (${pinnedTransfers.length})",
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: p.accent,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ],
                          ),
                        ),
                        ...pinnedTransfers.map((item) => _buildTransferTile(item, p, showFullDate: true)),
                        Divider(height: 24, color: p.divider),
                      ],

                      // Date Grouped Sections
                      for (final entry in groupedTransfers.entries) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 6, bottom: 10),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                              decoration: BoxDecoration(
                                color: p.dateChipBg,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: p.border, width: 1),
                              ),
                              child: Text(
                                entry.key,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: p.dateChipText,
                                ),
                              ),
                            ),
                          ),
                        ),
                        ...entry.value.map((item) => _buildTransferTile(item, p)),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildTransferTile(TransferItem item, SyncBoardPalette p, {bool showFullDate = false}) {
    final isSelected = _selectedItemIds.contains(item.id);
    final isIncoming = item.direction == TransferDirection.incoming;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Dismissible(
        key: Key(item.id),
        direction: DismissDirection.horizontal,
        background: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: p.accent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(Icons.push_pin_rounded, color: p.onAccent),
        ),
        secondaryBackground: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: p.dangerBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.dangerBorder, width: 1),
          ),
          child: Icon(Icons.delete_outline_rounded, color: p.dangerText),
        ),
        confirmDismiss: (direction) async {
          if (direction == DismissDirection.startToEnd) {
            ref.read(transfersProvider.notifier).togglePin(item.id);
            return false;
          } else {
            ref.read(transfersProvider.notifier).delete(item.id);
            return true;
          }
        },
        child: Card(
          color: isSelected ? p.accentSelectedBg : p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: isSelected ? p.accent : p.border,
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onLongPress: () {
              setState(() {
                _isSelectionMode = true;
                _selectedItemIds.add(item.id);
              });
            },
            onTap: () {
              if (_isSelectionMode) {
                setState(() {
                  if (isSelected) {
                    _selectedItemIds.remove(item.id);
                    if (_selectedItemIds.isEmpty) _isSelectionMode = false;
                  } else {
                    _selectedItemIds.add(item.id);
                  }
                });
              }
            },
            child: Padding(
              padding: const EdgeInsets.all(13),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_isSelectionMode)
                    Checkbox(
                      value: isSelected,
                      onChanged: (val) {
                        setState(() {
                          if (val == true) {
                            _selectedItemIds.add(item.id);
                          } else {
                            _selectedItemIds.remove(item.id);
                            if (_selectedItemIds.isEmpty) _isSelectionMode = false;
                          }
                        });
                      },
                    )
                  else
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: p.tile,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: p.border, width: 1),
                      ),
                      child: Icon(
                        item.kind == TransferKind.photo
                            ? Icons.image_outlined
                            : (item.kind == TransferKind.file
                                ? Icons.description_outlined
                                : (item.kind == TransferKind.link
                                    ? Icons.link_rounded
                                    : Icons.text_snippet_outlined)),
                        color: (item.kind == TransferKind.link || isIncoming)
                            ? p.accent
                            : p.textSecondary,
                        size: 20,
                      ),
                    ),

                  const SizedBox(width: 12),

                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  item.direction.label,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isIncoming ? p.accent : p.textSecondary,
                                  ),
                                ),
                                if (item.pinned) ...[
                                  const SizedBox(width: 6),
                                  Icon(Icons.push_pin_rounded, size: 13, color: p.accent),
                                ],
                              ],
                            ),
                            TransferStatusChip(status: item.status, compact: true),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          item.textBody ?? item.fileName ?? "Transfer",
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: p.text,
                            fontFamily: item.fileName != null ? 'monospace' : null,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Text(
                              _formatTimestamp(item.createdAt, includeDate: showFullDate),
                              style: TextStyle(fontSize: 11, color: p.textMuted),
                            ),
                            if (item.fileSize != null) ...[
                              const SizedBox(width: 8),
                              Text(
                                "• ${_formatBytes(item.fileSize!)}",
                                style: TextStyle(fontSize: 11, color: p.textMuted),
                              ),
                            ],
                            const Spacer(),
                            if (item.textBody != null)
                              InkWell(
                                onTap: () {
                                  Clipboard.setData(ClipboardData(text: item.textBody!));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text("Teks berhasil disalin ke papan klip")),
                                  );
                                },
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: p.control,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: p.controlBorder, width: 1),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(Icons.copy_rounded, size: 12, color: p.textSecondary),
                                      const SizedBox(width: 4),
                                      Text(
                                        "Salin",
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: p.textSecondary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(SyncBoardPalette p) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: p.border, width: 1),
              ),
              child: Icon(Icons.history_toggle_off_rounded, size: 30, color: p.iconMuted),
            ),
            const SizedBox(height: 16),
            Text(
              "Belum ada riwayat transfer",
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text),
            ),
            const SizedBox(height: 6),
            Text(
              "Semua teks, foto, dan berkas yang ditransfer akan tercatat di sini.",
              style: TextStyle(fontSize: 12, color: p.textMuted),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  void _confirmClearAll(BuildContext context) {
    final p = context.palette;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Hapus Semua Riwayat?"),
        content: const Text(
          "Menghapus riwayat hanya berlaku di perangkat ini; berkas yang tersimpan tetap ada di penyimpanan.",
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Batal"),
          ),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              backgroundColor: p.dangerBg,
              foregroundColor: p.dangerText,
              side: BorderSide(color: p.dangerBorder, width: 1),
            ),
            onPressed: () {
              ref.read(transfersProvider.notifier).clearAll();
              Navigator.pop(ctx);
            },
            child: const Text("Ya, Hapus Semua"),
          ),
        ],
      ),
    );
  }

  String _formatTimestamp(DateTime dt, {required bool includeDate}) {
    final timeStr = DateFormat('HH:mm').format(dt);
    if (!includeDate) return timeStr;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final itemDate = DateTime(dt.year, dt.month, dt.day);
    if (itemDate == today) return "Hari Ini, $timeStr";
    if (itemDate == yesterday) return "Kemarin, $timeStr";
    return "${DateFormat('d MMM yyyy', 'id_ID').format(dt)}, $timeStr";
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return "$bytes B";
    if (bytes < 1024 * 1024) return "${(bytes / 1024).toStringAsFixed(1)} KB";
    return "${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB";
  }
}
