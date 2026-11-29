import 'package:flutter/material.dart';
import '../../core/db/models.dart';
import '../theme/app_theme.dart';

class DeviceCard extends StatelessWidget {
  final DeviceItem device;
  final VoidCallback? onRename;
  final VoidCallback? onDisconnect;
  final VoidCallback? onConnect;
  final VoidCallback? onUnpair;

  const DeviceCard({
    super.key,
    required this.device,
    this.onRename,
    this.onDisconnect,
    this.onConnect,
    this.onUnpair,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Rounded square tile matching Desktop DeviceCard
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: device.isActive ? p.tile : p.surfaceInset,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.border, width: 1),
                  ),
                  child: Icon(
                    Icons.laptop_mac_rounded,
                    color: device.isActive ? p.accent : p.iconMuted,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              device.name,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: p.text,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (onRename != null)
                            InkWell(
                              onTap: onRename,
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(Icons.edit_outlined, size: 16, color: p.textMuted),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: device.isActive ? p.accent : p.iconMuted,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                device.isActive ? "Terhubung" : "Terputus",
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: device.isActive ? FontWeight.w600 : FontWeight.w500,
                                  color: device.isActive ? p.accent : p.textMuted,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            "${device.lastHost}:${device.port}",
                            style: TextStyle(
                              fontSize: 12,
                              fontFamily: 'monospace',
                              color: p.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: 14),
            Text(
              "FINGERPRINT SERTIFIKAT (SHA-256)",
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
                color: p.textMuted,
              ),
            ),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: p.surfaceInset,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.border, width: 1),
              ),
              child: Text(
                device.certFingerprint,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: p.accent,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),

            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (device.isActive && onDisconnect != null)
                  _DeviceActionButton(
                    icon: Icons.link_off_rounded,
                    label: "Putuskan",
                    isDanger: true,
                    onTap: onDisconnect!,
                  )
                else if (!device.isActive && onConnect != null)
                  _DeviceActionButton(
                    icon: Icons.wifi_rounded,
                    label: "Hubungkan",
                    isPrimary: true,
                    onTap: onConnect!,
                  ),
                if (onUnpair != null) ...[
                  const SizedBox(width: 8),
                  _DeviceActionButton(
                    icon: Icons.delete_outline_rounded,
                    label: "Hapus Pasangan",
                    isDanger: true,
                    onTap: onUnpair!,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DeviceActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isDanger;
  final bool isPrimary;

  const _DeviceActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDanger = false,
    this.isPrimary = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    final Color bg = isDanger
        ? p.dangerBg
        : (isPrimary ? p.accent : p.control);
    final Color fg = isDanger
        ? p.dangerText
        : (isPrimary ? p.onAccent : p.textSecondary);
    final Color? borderColor = isDanger
        ? p.dangerBorder
        : (isPrimary ? null : p.controlBorder);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: borderColor != null ? Border.all(color: borderColor, width: 1) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
