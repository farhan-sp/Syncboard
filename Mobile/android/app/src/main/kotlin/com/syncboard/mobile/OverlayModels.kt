package com.syncboard.mobile

import android.graphics.Color

enum class EdgeSide {
    LEFT,
    RIGHT
}

enum class OverlayTab {
    CHAT,
    HISTORY,
    SETTINGS
}

/**
 * Exact Light & Dark color palette aligned 1:1 with Flutter SyncBoardPalette.
 */
data class OverlayPalette(
    val isDark: Boolean,
    val bgApp: Int,
    val chatBg: Int,
    val surface: Int,
    val surfaceInset: Int,
    val border: Int,
    val divider: Int,
    val control: Int,
    val controlBorder: Int,
    val controlTrack: Int,
    val controlSelected: Int,
    val controlSelectedText: Int,
    val tile: Int,
    val text: Int,
    val textSecondary: Int,
    val textMuted: Int,
    val iconMuted: Int,
    val accent: Int,
    val onAccent: Int,
    val accentTintBg: Int,
    val accentTintText: Int,
    val neutralFillBg: Int,
    val neutralFillText: Int,
    val dangerBg: Int,
    val dangerBorder: Int,
    val dangerText: Int
) {
    companion object {
        val light = OverlayPalette(
            isDark = false,
            bgApp = Color.parseColor("#F3F3F3"),
            chatBg = Color.parseColor("#FFFFFF"),
            surface = Color.parseColor("#FBFBFB"),
            surfaceInset = Color.parseColor("#F6F6F6"),
            border = Color.parseColor("#E5E5E5"),
            divider = Color.parseColor("#EDEDED"),
            control = Color.parseColor("#FFFFFF"),
            controlBorder = Color.parseColor("#D1D1D1"),
            controlTrack = Color.parseColor("#E9E9E9"),
            controlSelected = Color.parseColor("#DCDCDC"),
            controlSelectedText = Color.parseColor("#1A1A1A"),
            tile = Color.parseColor("#EAEAEA"),
            text = Color.parseColor("#1A1A1A"),
            textSecondary = Color.parseColor("#3B3B3B"),
            textMuted = Color.parseColor("#5F5F5F"),
            iconMuted = Color.parseColor("#8A8A8A"),
            accent = Color.parseColor("#2F6FB5"),
            onAccent = Color.parseColor("#FFFFFF"),
            accentTintBg = Color.parseColor("#E1ECF8"),
            accentTintText = Color.parseColor("#1F4F8A"),
            neutralFillBg = Color.parseColor("#DCDCDC"),
            neutralFillText = Color.parseColor("#1A1A1A"),
            dangerBg = Color.parseColor("#FDF1F1"),
            dangerBorder = Color.parseColor("#F5CFCF"),
            dangerText = Color.parseColor("#A32424")
        )

        val dark = OverlayPalette(
            isDark = true,
            bgApp = Color.parseColor("#202020"),
            chatBg = Color.parseColor("#303030"),
            surface = Color.parseColor("#2B2B2B"),
            surfaceInset = Color.parseColor("#232323"),
            border = Color.parseColor("#343434"),
            divider = Color.parseColor("#363636"),
            control = Color.parseColor("#373737"),
            controlBorder = Color.parseColor("#3F3F3F"),
            controlTrack = Color.parseColor("#1F1F1F"),
            controlSelected = Color.parseColor("#4A4A4A"),
            controlSelectedText = Color.parseColor("#FFFFFF"),
            tile = Color.parseColor("#383838"),
            text = Color.parseColor("#FFFFFF"),
            textSecondary = Color.parseColor("#E6E6E6"),
            textMuted = Color.parseColor("#B3B3B3"),
            iconMuted = Color.parseColor("#8A8A8A"),
            accent = Color.parseColor("#4F9DF0"),
            onAccent = Color.parseColor("#000000"),
            accentTintBg = Color.parseColor("#283F59"),
            accentTintText = Color.parseColor("#9AC9FA"),
            neutralFillBg = Color.parseColor("#B3B3B3"),
            neutralFillText = Color.parseColor("#000000"),
            dangerBg = Color.parseColor("#3B2527"),
            dangerBorder = Color.parseColor("#5C3336"),
            dangerText = Color.parseColor("#FF99A4")
        )

        fun of(isDark: Boolean): OverlayPalette = if (isDark) dark else light
    }
}

data class OverlayTransferItem(
    val id: String,
    val direction: String,
    val kind: String,
    val textBody: String?,
    val fileName: String?,
    val fileSize: Long?,
    val savedPath: String?,
    val status: String,
    val progress: Double,
    val pinned: Boolean,
    val pinnedAtMs: Long,
    val createdAtMs: Long,
    val timeLabel: String
) {
    companion object {
        fun fromMap(map: Map<*, *>): OverlayTransferItem {
            val id = map["id"] as? String ?: ""
            val direction = map["direction"] as? String ?: "out"
            val kind = map["kind"] as? String ?: "text"
            val textBody = map["textBody"] as? String
            val fileName = map["fileName"] as? String
            val fileSize = (map["fileSize"] as? Number)?.toLong()
            val savedPath = map["savedPath"] as? String
            val status = map["status"] as? String ?: "Menunggu"
            val progress = (map["progress"] as? Number)?.toDouble() ?: 0.0
            val pinned = map["pinned"] as? Boolean ?: false
            val pinnedAtMs = (map["pinnedAtMs"] as? Number)?.toLong() ?: 0L
            val createdAtMs = (map["createdAtMs"] as? Number)?.toLong() ?: 0L
            val timeLabel = map["timeLabel"] as? String ?: ""

            return OverlayTransferItem(
                id = id,
                direction = direction,
                kind = kind,
                textBody = textBody,
                fileName = fileName,
                fileSize = fileSize,
                savedPath = savedPath,
                status = status,
                progress = progress,
                pinned = pinned,
                pinnedAtMs = pinnedAtMs,
                createdAtMs = createdAtMs,
                timeLabel = timeLabel
            )
        }
    }
}

data class OverlayState(
    val enabled: Boolean = false,
    val isAppForeground: Boolean = true,
    val isDark: Boolean = false,
    val connectionStatus: String = "disconnected",
    val connectionLabel: String = "Tidak terhubung",
    val activeDeviceName: String? = null,
    val activeDeviceHost: String? = null,
    val requireFileConfirmation: Boolean = true,
    val themeMode: String = "system",
    val saveFolder: String = "Unduhan/SyncBoard",
    val transfers: List<OverlayTransferItem> = emptyList()
) {
    val isConnected: Boolean
        get() = connectionStatus == "connected" && !activeDeviceName.isNullOrBlank()

    companion object {
        fun fromMap(raw: Any?): OverlayState {
            val map = raw as? Map<*, *> ?: return OverlayState()
            val rawTransfers = map["transfers"] as? List<*> ?: emptyList<Any?>()
            val items = rawTransfers.mapNotNull { entry ->
                (entry as? Map<*, *>)?.let { OverlayTransferItem.fromMap(it) }
            }

            return OverlayState(
                enabled = map["enabled"] as? Boolean ?: false,
                isAppForeground = map["isAppForeground"] as? Boolean ?: true,
                isDark = map["isDark"] as? Boolean ?: false,
                connectionStatus = map["connectionStatus"] as? String ?: "disconnected",
                connectionLabel = map["connectionLabel"] as? String ?: "Tidak terhubung",
                activeDeviceName = map["activeDeviceName"] as? String,
                activeDeviceHost = map["activeDeviceHost"] as? String,
                requireFileConfirmation = map["requireFileConfirmation"] as? Boolean ?: true,
                themeMode = map["themeMode"] as? String ?: "system",
                saveFolder = map["saveFolder"] as? String ?: "Unduhan/SyncBoard",
                transfers = items
            )
        }
    }
}
