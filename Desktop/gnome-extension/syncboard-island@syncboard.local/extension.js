import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Pango from 'gi://Pango';
import Shell from 'gi://Shell';
import St from 'gi://St';
import { Extension } from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Config from 'resource:///org/gnome/shell/misc/config.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

const SHELL_MAJOR = parseInt(Config.PACKAGE_VERSION.split('.')[0], 10);
const VERTICAL_BOX_PROPS = SHELL_MAJOR >= 48
  ? { orientation: Clutter.Orientation.VERTICAL }
  : { vertical: true };

const DIMENSIONS = {
  collapsed: { width: 190, height: 40 },
  transfer_progress: { width: 380, height: 68 },
  file_offer: { width: 440, height: 68 },
  text_received: { width: 440, height: 68 },
  link_received: { width: 440, height: 68 },
  expanded: { width: 520, height: 470 },
};

function getActivityPriority(type) {
  switch (type) {
    case 'file_offer':
      return 4;
    case 'transfer_progress':
      return 3;
    case 'link_received':
    case 'text_received':
      return 2;
    case 'connection_change':
      return 1;
    default:
      return 0;
  }
}

function insertActivityPriority(queue, item) {
  const next = [...queue];
  let idx = 0;
  while (idx < next.length && next[idx].priority >= item.priority) {
    idx++;
  }
  next.splice(idx, 0, item);
  return next;
}

function formatBytes(bytes) {
  if (!bytes || bytes <= 0) return '0 B';
  const k = 1024;
  const sizes = ['B', 'KB', 'MB', 'GB'];
  const i = Math.min(sizes.length - 1, Math.floor(Math.log(bytes) / Math.log(k)));
  return `${parseFloat((bytes / Math.pow(k, i)).toFixed(1))} ${sizes[i]}`;
}

export default class SyncBoardIslandExtension extends Extension {
  enable() {
    this._state = 'collapsed'; // 'hidden' | 'collapsed' | 'activity' | 'expanded'
    this._activeTab = 'kirim'; // 'kirim' | 'riwayat' | 'perangkat' | 'pengaturan'
    this._enabled = true;
    this._theme = 'dark';
    this._isDark = true;
    this._devices = [];
    this._transfers = [];
    this._currentActivity = null;
    this._activityQueue = [];
    this._hasUnread = false;
    this._clipboardFlash = false;
    this._isHovered = false;
    this._inputDraft = '';

    this._conn = null;
    this._dataInput = null;
    this._outputStream = null;
    this._writeQueue = [];
    this._isWriting = false;
    this._cancellable = new Gio.Cancellable();
    this._reconnectTimerId = 0;
    this._activityTimerId = 0;
    this._clipboardFlashTimerId = 0;
    this._activityDeadline = 0;
    this._remainingMs = null;

    this._grab = null;
    this._capturedEventId = 0;
    this._monitorsChangedId = 0;
    this._activeEntry = null;

    this._container = new St.Bin({
      style_class: 'sb-island-root sb-dark',
      reactive: true,
      track_hover: true,
      can_focus: true,
      visible: false,
    });

    this._container.connect('enter-event', () => {
      this._isHovered = true;
      this._pauseActivityTimer();
    });

    this._container.connect('leave-event', () => {
      this._isHovered = false;
      this._resumeActivityTimer();
    });

    Main.layoutManager.addChrome(this._container, {
      affectsStruts: false,
      trackFullscreen: true,
    });

    this._monitorsChangedId = Main.layoutManager.connect('monitors-changed', () => {
      this._repositionCurrent(false);
    });

    this._render(false);
    this._connectSocket();
  }

  disable() {
    if (this._cancellable) {
      this._cancellable.cancel();
      this._cancellable = null;
    }

    this._clearTimers();
    this._releaseModal();
    this._closeSocket();

    if (this._monitorsChangedId) {
      Main.layoutManager.disconnect(this._monitorsChangedId);
      this._monitorsChangedId = 0;
    }

    if (this._container) {
      try {
        Main.layoutManager.removeChrome(this._container);
      } catch {}
      this._container.destroy();
      this._container = null;
    }

    this._activeEntry = null;
  }

  _clearTimers() {
    if (this._reconnectTimerId) {
      GLib.source_remove(this._reconnectTimerId);
      this._reconnectTimerId = 0;
    }
    if (this._activityTimerId) {
      GLib.source_remove(this._activityTimerId);
      this._activityTimerId = 0;
    }
    if (this._clipboardFlashTimerId) {
      GLib.source_remove(this._clipboardFlashTimerId);
      this._clipboardFlashTimerId = 0;
    }
  }

  _getSocketPath() {
    return GLib.build_filenamev([GLib.get_user_runtime_dir(), 'syncboard-island.sock']);
  }

  _connectSocket() {
    if (!this._cancellable || this._cancellable.is_cancelled()) return;

    const socketPath = this._getSocketPath();
    if (!GLib.file_test(socketPath, GLib.FileTest.EXISTS)) {
      this._scheduleReconnect();
      return;
    }

    const client = new Gio.SocketClient();
    const address = Gio.UnixSocketAddress.new(socketPath);

    client.connect_async(address, this._cancellable, (src, res) => {
      let conn;
      try {
        conn = src.connect_finish(res);
      } catch {
        this._handleDisconnect();
        return;
      }

      if (!conn || !this._cancellable || this._cancellable.is_cancelled()) {
        if (conn) {
          try {
            conn.close(null);
          } catch {}
        }
        return;
      }

      this._conn = conn;
      this._outputStream = conn.get_output_stream();
      this._dataInput = new Gio.DataInputStream({
        base_stream: conn.get_input_stream(),
      });
      this._writeQueue = [];
      this._isWriting = false;

      this._readNextLine();
      this._sendAction({ action: 'getSnapshot' });
    });
  }

  _readNextLine() {
    if (!this._dataInput || !this._cancellable || this._cancellable.is_cancelled()) return;

    this._dataInput.read_line_async(GLib.PRIORITY_DEFAULT, this._cancellable, (stream, res) => {
      let bytes;
      try {
        [bytes] = stream.read_line_finish_utf8(res);
      } catch {
        this._handleDisconnect();
        return;
      }

      if (bytes === null) {
        this._handleDisconnect();
        return;
      }

      const trimmed = bytes.trim();
      if (trimmed.length > 0) {
        try {
          const msg = JSON.parse(trimmed);
          this._handleServerMessage(msg);
        } catch (err) {
          logError(err, '[SyncBoard Island] JSON parse error');
        }
      }

      this._readNextLine();
    });
  }

  _sendAction(payload) {
    if (!this._outputStream || !this._cancellable || this._cancellable.is_cancelled()) return;
    const encoded = `${JSON.stringify(payload)}\n`;
    this._writeQueue.push(encoded);
    this._flushWriteQueue();
  }

  _flushWriteQueue() {
    if (this._isWriting || this._writeQueue.length === 0 || !this._outputStream) return;
    this._isWriting = true;
    const nextLine = this._writeQueue.shift();
    const bytes = new GLib.Bytes(new TextEncoder().encode(nextLine));

    this._outputStream.write_all_async(bytes, GLib.PRIORITY_DEFAULT, this._cancellable, (stream, res) => {
      this._isWriting = false;
      try {
        stream.write_all_finish(res);
      } catch {
        this._handleDisconnect();
        return;
      }
      this._flushWriteQueue();
    });
  }

  _closeSocket() {
    this._writeQueue = [];
    this._isWriting = false;
    this._dataInput = null;
    this._outputStream = null;
    if (this._conn) {
      try {
        this._conn.close(null);
      } catch {}
      this._conn = null;
    }
  }

  _handleDisconnect() {
    this._closeSocket();
    this._releaseModal();
    if (this._container) {
      this._container.hide();
    }
    this._scheduleReconnect();
  }

  _scheduleReconnect() {
    if (this._reconnectTimerId || !this._cancellable || this._cancellable.is_cancelled()) return;
    this._reconnectTimerId = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 3, () => {
      this._reconnectTimerId = 0;
      this._connectSocket();
      return GLib.SOURCE_REMOVE;
    });
  }

  _getActiveDevice() {
    const connected = this._devices.find((d) => d.status === 'connected');
    return connected || this._devices[0] || null;
  }

  _applyThemeClass() {
    if (!this._container) return;
    this._container.style_class = `sb-island-root ${this._isDark ? 'sb-dark' : 'sb-light'}`;
  }

  _handleServerMessage(msg) {
    if (!msg || typeof msg.type !== 'string') return;

    switch (msg.type) {
      case 'state.snapshot': {
        this._enabled = msg.enabled !== false;
        this._theme = msg.theme || 'dark';
        this._isDark = msg.isDark !== undefined ? Boolean(msg.isDark) : this._theme !== 'light';
        this._devices = Array.isArray(msg.devices) ? msg.devices : [];
        this._transfers = Array.isArray(msg.transfers) ? msg.transfers : [];
        this._applyThemeClass();
        if (!this._enabled) {
          this._state = 'hidden';
          this._releaseModal();
          this._container?.hide();
        } else {
          if (this._state === 'hidden') this._state = 'collapsed';
          this._render(false);
        }
        break;
      }

      case 'settings.update': {
        if (msg.enabled !== undefined) this._enabled = Boolean(msg.enabled);
        if (msg.theme) this._theme = msg.theme;
        if (msg.isDark !== undefined) this._isDark = Boolean(msg.isDark);
        this._applyThemeClass();
        this._refreshViewPreservingInput();
        break;
      }

      case 'island.visibility': {
        this._enabled = Boolean(msg.visible);
        if (!this._enabled) {
          this._state = 'hidden';
          this._releaseModal();
          this._container?.hide();
        } else {
          this._state = this._currentActivity ? 'activity' : 'collapsed';
          this._render(true);
        }
        break;
      }

      case 'island.toggle': {
        if (!this._enabled) return;
        if (this._state === 'expanded') {
          this._collapse();
        } else {
          this._expand();
        }
        break;
      }

      case 'devices.update': {
        this._devices = Array.isArray(msg.devices) ? msg.devices : [];
        this._refreshViewPreservingInput();
        break;
      }

      case 'transfers.update': {
        this._transfers = Array.isArray(msg.transfers) ? msg.transfers : [];
        this._refreshViewPreservingInput();
        break;
      }

      case 'clipboard.flash': {
        this._clipboardFlash = true;
        if (this._clipboardFlashTimerId) {
          GLib.source_remove(this._clipboardFlashTimerId);
        }
        this._clipboardFlashTimerId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 2000, () => {
          this._clipboardFlashTimerId = 0;
          this._clipboardFlash = false;
          if (this._state === 'collapsed') {
            this._render(false);
          }
          return GLib.SOURCE_REMOVE;
        });
        if (this._state === 'collapsed') {
          this._render(false);
        }
        break;
      }

      case 'activity': {
        const raw = msg.activity || msg;
        this._onIncomingActivity(raw);
        break;
      }

      case 'activity.update': {
        this._onActivityUpdate(msg);
        break;
      }

      default:
        break;
    }
  }

  _refreshViewPreservingInput() {
    if (this._state === 'expanded' && this._activeTab === 'kirim' && this._activeEntry) {
      this._inputDraft = this._activeEntry.get_text();
    }
    this._render(false);
  }

  _onIncomingActivity(act) {
    if (!act || !act.id) return;

    const activity = {
      id: act.id,
      type: act.type,
      priority: act.priority || getActivityPriority(act.type),
      title: act.filename || act.title || (act.isUrl ? 'Tautan' : 'Teks'),
      subtitle: act.subtitle,
      deviceName: act.deviceName || 'Perangkat',
      progress: act.percent ?? 0,
      status: act.status || 'active',
      url: act.isUrl ? act.text : act.url,
      text: act.text,
      offerId: act.offerId || act.requestId || act.id,
      fileSize: act.size ? formatBytes(act.size) : act.fileSize,
      timeoutMs: act.timeoutMs,
      createdAt: act.createdAt || Date.now(),
    };

    // Deduplicate: update active activity in-place if IDs match
    if (this._currentActivity && this._currentActivity.id === activity.id) {
      this._currentActivity = { ...this._currentActivity, ...activity };
      if (this._state === 'activity') {
        this._render(false);
      }
      return;
    }

    // Deduplicate in queue
    const qIdx = this._activityQueue.findIndex((item) => item.id === activity.id);
    if (qIdx !== -1) {
      this._activityQueue[qIdx] = { ...this._activityQueue[qIdx], ...activity };
      return;
    }

    if (this._state === 'expanded') {
      this._hasUnread = true;
      this._activityQueue = insertActivityPriority(this._activityQueue, activity);
      return;
    }

    if (this._state === 'activity' && this._currentActivity) {
      if (activity.priority > this._currentActivity.priority) {
        this._activityQueue = insertActivityPriority(this._activityQueue, this._currentActivity);
        this._currentActivity = activity;
        this._remainingMs = null;
        this._render(true);
        this._startActivityTimer();
      } else {
        this._activityQueue = insertActivityPriority(this._activityQueue, activity);
      }
      return;
    }

    this._currentActivity = activity;
    this._remainingMs = null;
    if (this._enabled) {
      this._state = 'activity';
      this._render(true);
      this._startActivityTimer();
    }
  }

  _onActivityUpdate(patch) {
    if (!patch || !patch.id) return;

    if (this._currentActivity && this._currentActivity.id === patch.id) {
      this._currentActivity = { ...this._currentActivity, ...patch };
      this._remainingMs = null;
      if (this._state === 'activity') {
        this._render(false);
        this._startActivityTimer();
      }
      return;
    }

    const qIdx = this._activityQueue.findIndex((item) => item.id === patch.id);
    if (qIdx !== -1) {
      this._activityQueue[qIdx] = { ...this._activityQueue[qIdx], ...patch };
    }
  }

  _startActivityTimer() {
    if (this._activityTimerId) {
      GLib.source_remove(this._activityTimerId);
      this._activityTimerId = 0;
    }

    const act = this._currentActivity;
    if (!act || this._state !== 'activity' || this._isHovered) return;

    let duration = act.timeoutMs;
    if (!duration) {
      if (act.type === 'link_received' || act.type === 'text_received') {
        duration = 5000;
      } else if (act.status === 'done') {
        duration = 3000;
      } else if (act.status === 'failed' || act.status === 'cancelled') {
        duration = 6000;
      }
    }

    if (!duration) return;

    const waitMs = this._remainingMs !== null ? this._remainingMs : duration;
    this._activityDeadline = GLib.get_monotonic_time() + waitMs * 1000;
    const expectedId = act.id;

    this._activityTimerId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, waitMs, () => {
      this._activityTimerId = 0;
      this._remainingMs = null;
      if (this._currentActivity && this._currentActivity.id === expectedId) {
        this._dismissCurrent();
      }
      return GLib.SOURCE_REMOVE;
    });
  }

  _pauseActivityTimer() {
    if (this._activityTimerId) {
      GLib.source_remove(this._activityTimerId);
      this._activityTimerId = 0;
      const nowUs = GLib.get_monotonic_time();
      const leftMs = Math.max(300, Math.round((this._activityDeadline - nowUs) / 1000));
      this._remainingMs = leftMs;
    }
  }

  _resumeActivityTimer() {
    if (this._state === 'activity' && this._currentActivity && !this._activityTimerId) {
      this._startActivityTimer();
    }
  }

  _dismissCurrent() {
    if (this._activityTimerId) {
      GLib.source_remove(this._activityTimerId);
      this._activityTimerId = 0;
    }
    this._remainingMs = null;

    if (this._activityQueue.length > 0) {
      const [nextAct, ...rest] = this._activityQueue;
      this._currentActivity = nextAct;
      this._activityQueue = rest;
      if (this._state !== 'expanded') {
        this._state = 'activity';
        this._render(true);
        this._startActivityTimer();
      }
      return;
    }

    this._currentActivity = null;
    if (this._state !== 'expanded') {
      this._state = 'collapsed';
      this._render(true);
    }
  }

  _expand() {
    if (!this._enabled) return;
    if (this._activityTimerId) {
      GLib.source_remove(this._activityTimerId);
      this._activityTimerId = 0;
    }
    this._state = 'expanded';
    this._hasUnread = false;
    this._render(true);
    this._acquireModal();
    if (this._activeTab === 'kirim' && this._activeEntry) {
      this._activeEntry.grab_key_focus();
    }
  }

  _collapse() {
    if (this._state === 'expanded' && this._activeTab === 'kirim' && this._activeEntry) {
      this._inputDraft = this._activeEntry.get_text();
    }
    this._releaseModal();
    this._hasUnread = false;

    if (this._currentActivity) {
      this._state = 'activity';
      this._render(true);
      this._startActivityTimer();
    } else if (this._activityQueue.length > 0) {
      const [nextAct, ...rest] = this._activityQueue;
      this._currentActivity = nextAct;
      this._activityQueue = rest;
      this._state = 'activity';
      this._render(true);
      this._startActivityTimer();
    } else {
      this._state = 'collapsed';
      this._render(true);
    }
  }

  _acquireModal() {
    if (this._grab || !this._container) return;
    try {
      this._grab = Main.pushModal(this._container, {
        actionMode: Shell.ActionMode.POPUP,
      });
    } catch (err) {
      this._grab = null;
      logError(err, '[SyncBoard Island] pushModal failed');
      return;
    }

    this._capturedEventId = global.stage.connect('captured-event', (_stage, event) => {
      const type = event.type();
      if (type === Clutter.EventType.KEY_PRESS) {
        if (event.get_key_symbol() === Clutter.KEY_Escape) {
          this._collapse();
          return Clutter.EVENT_STOP;
        }
      } else if (type === Clutter.EventType.BUTTON_PRESS) {
        const [px, py] = event.get_coords();
        const [ax, ay] = this._container.get_transformed_position();
        const [aw, ah] = this._container.get_transformed_size();
        const inside = px >= ax && px <= ax + aw && py >= ay && py <= ay + ah;
        if (!inside) {
          this._collapse();
          return Clutter.EVENT_STOP;
        }
      }
      return Clutter.EVENT_PROPAGATE;
    });
  }

  _releaseModal() {
    if (this._capturedEventId) {
      try {
        global.stage.disconnect(this._capturedEventId);
      } catch {}
      this._capturedEventId = 0;
    }
    if (this._grab) {
      try {
        Main.popModal(this._grab);
      } catch {}
      this._grab = null;
    }
  }

  _getCurrentDimensions() {
    if (this._state === 'expanded') return DIMENSIONS.expanded;
    if (this._state === 'activity' && this._currentActivity) {
      return DIMENSIONS[this._currentActivity.type] || DIMENSIONS.text_received;
    }
    return DIMENSIONS.collapsed;
  }

  _repositionCurrent(animate = true) {
    if (!this._container) return;
    const monitor = Main.layoutManager.primaryMonitor;
    if (!monitor) return;

    const { width, height } = this._getCurrentDimensions();
    const topOffset = (Main.panel?.height || 28) + 10;
    const targetX = monitor.x + Math.round((monitor.width - width) / 2);
    const targetY = monitor.y + topOffset;

    if (animate && this._container.visible) {
      this._container.remove_all_transitions();
      this._container.ease({
        x: targetX,
        y: targetY,
        width,
        height,
        duration: 220,
        mode: Clutter.AnimationMode.EASE_OUT_CUBIC,
      });
    } else {
      this._container.set_position(targetX, targetY);
      this._container.set_size(width, height);
    }
  }

  _render(animate = true) {
    if (!this._container) return;

    if (!this._enabled || this._state === 'hidden' || !this._conn) {
      this._container.hide();
      return;
    }

    this._activeEntry = null;

    let content;
    if (this._state === 'expanded') {
      content = this._buildExpandedView();
    } else if (this._state === 'activity' && this._currentActivity) {
      content = this._buildActivityView(this._currentActivity);
    } else {
      content = this._buildCollapsedView();
    }

    this._container.set_child(content);
    this._container.show();
    this._repositionCurrent(animate);
  }

  _buildCollapsedView() {
    const dev = this._getActiveDevice();
    const isConnected = dev?.status === 'connected';
    const deviceName = dev?.name || 'Belum terhubung';

    const pill = new St.Button({
      style_class: 'sb-pill-collapsed',
      reactive: true,
      can_focus: true,
      width: DIMENSIONS.collapsed.width,
      height: DIMENSIONS.collapsed.height,
    });
    pill.connect('clicked', () => this._expand());

    const row = new St.BoxLayout({
      x_align: Clutter.ActorAlign.CENTER,
      y_align: Clutter.ActorAlign.CENTER,
      style: 'spacing: 8px;',
    });

    const dotClass = this._clipboardFlash
      ? 'flash'
      : isConnected
        ? 'connected'
        : 'muted';
    const dot = new St.Widget({
      style_class: `sb-status-dot ${dotClass}`,
      y_align: Clutter.ActorAlign.CENTER,
    });

    const title = new St.Label({
      text: this._clipboardFlash ? 'Disalin!' : 'SyncBoard',
      style_class: 'sb-pill-title',
      y_align: Clutter.ActorAlign.CENTER,
    });

    const devLabel = new St.Label({
      text: this._clipboardFlash ? 'Clipboard' : deviceName,
      style_class: 'sb-pill-device',
      y_align: Clutter.ActorAlign.CENTER,
      style: 'max-width: 66px;',
    });
    devLabel.clutter_text.ellipsize = Pango.EllipsizeMode.END;

    row.add_child(dot);
    row.add_child(title);
    row.add_child(devLabel);
    pill.set_child(row);
    return pill;
  }

  _buildActivityView(act) {
    const dims = DIMENSIONS[act.type] || DIMENSIONS.text_received;
    const box = new St.BoxLayout({
      style_class: 'sb-pill-activity',
      reactive: true,
      width: dims.width,
      height: dims.height,
      y_align: Clutter.ActorAlign.CENTER,
    });

    box.connect('button-press-event', () => {
      this._expand();
      return Clutter.EVENT_STOP;
    });

    const deviceName = act.deviceName || 'Perangkat';

    if (act.type === 'transfer_progress') {
      const isDone = act.status === 'done';
      const isFailed = act.status === 'failed' || act.status === 'cancelled';
      const pct = Math.min(100, Math.max(0, Math.round(act.progress ?? 0)));

      const iconName = isDone
        ? 'emblem-ok-symbolic'
        : isFailed
          ? 'dialog-error-symbolic'
          : 'document-send-symbolic';
      const iconColorClass = isDone
        ? 'sb-tile-icon-accent'
        : isFailed
          ? 'sb-tile-icon-danger'
          : 'sb-tile-icon-secondary';

      const tile = new St.Bin({ style_class: 'sb-tile', y_align: Clutter.ActorAlign.CENTER });
      tile.set_child(new St.Icon({ icon_name: iconName, icon_size: 18, style_class: iconColorClass }));

      const info = new St.BoxLayout({
        ...VERTICAL_BOX_PROPS,
        x_expand: true,
        y_align: Clutter.ActorAlign.CENTER,
      });

      const title = new St.Label({
        text: act.title || 'Berkas',
        style_class: 'sb-activity-title',
      });
      title.clutter_text.ellipsize = Pango.EllipsizeMode.END;

      let subText = `Mengirim ke ${deviceName} · ${pct}%`;
      if (act.subtitle) subText = act.subtitle;
      else if (isDone) subText = 'Transfer selesai';
      else if (isFailed) subText = 'Transfer dibatalkan / gagal';

      const sub = new St.Label({ text: subText, style_class: 'sb-activity-sub' });
      sub.clutter_text.ellipsize = Pango.EllipsizeMode.END;

      const track = new St.Bin({
        style_class: 'sb-progress-track',
        x_expand: true,
        x_align: Clutter.ActorAlign.FILL,
      });
      const trackWidth = 235;
      const fillWidth = Math.max(6, Math.round((Math.min(100, Math.max(2, pct)) / 100) * trackWidth));
      const fill = new St.Widget({
        style_class: `sb-progress-fill ${isFailed ? 'danger' : 'accent'}`,
        width: fillWidth,
      });
      track.set_child(fill);

      info.add_child(title);
      info.add_child(sub);
      info.add_child(track);

      box.add_child(tile);
      box.add_child(info);

      if (!isDone && !isFailed) {
        const cancelBtn = new St.Button({
          style_class: 'sb-icon-btn',
          y_align: Clutter.ActorAlign.CENTER,
        });
        cancelBtn.set_child(new St.Icon({ icon_name: 'window-close-symbolic', icon_size: 15 }));
        cancelBtn.connect('clicked', () => {
          this._sendAction({ action: 'cancelTransfer', id: act.id });
          this._dismissCurrent();
        });
        box.add_child(cancelBtn);
      }

      return box;
    }

    if (act.type === 'file_offer') {
      const tile = new St.Bin({ style_class: 'sb-tile', y_align: Clutter.ActorAlign.CENTER });
      tile.set_child(new St.Icon({ icon_name: 'folder-download-symbolic', icon_size: 18, style_class: 'sb-tile-icon-accent' }));

      const info = new St.BoxLayout({
        ...VERTICAL_BOX_PROPS,
        x_expand: true,
        y_align: Clutter.ActorAlign.CENTER,
      });
      const title = new St.Label({ text: act.title || 'Berkas', style_class: 'sb-activity-title' });
      title.clutter_text.ellipsize = Pango.EllipsizeMode.END;
      const subText = act.fileSize ? `${act.fileSize} · dari ${deviceName}` : `dari ${deviceName}`;
      const sub = new St.Label({ text: subText, style_class: 'sb-activity-sub' });
      sub.clutter_text.ellipsize = Pango.EllipsizeMode.END;
      info.add_child(title);
      info.add_child(sub);

      const rejectBtn = new St.Button({
        label: 'Tolak',
        style_class: 'sb-btn-control',
        y_align: Clutter.ActorAlign.CENTER,
      });
      rejectBtn.connect('clicked', () => {
        this._sendAction({ action: 'respondFileOffer', offerId: act.offerId || act.id, accept: false });
        this._dismissCurrent();
      });

      const acceptBtn = new St.Button({
        label: 'Terima',
        style_class: 'sb-btn-accent',
        y_align: Clutter.ActorAlign.CENTER,
      });
      acceptBtn.connect('clicked', () => {
        this._sendAction({ action: 'respondFileOffer', offerId: act.offerId || act.id, accept: true });
        this._dismissCurrent();
      });

      box.add_child(tile);
      box.add_child(info);
      box.add_child(rejectBtn);
      box.add_child(acceptBtn);
      return box;
    }

    // Text / Link received
    const isUrl =
      act.type === 'link_received' ||
      Boolean(act.url) ||
      /^https?:\/\//i.test(act.text || act.title || '');
    const tile = new St.Bin({ style_class: 'sb-tile', y_align: Clutter.ActorAlign.CENTER });
    tile.set_child(
      new St.Icon({
        icon_name: isUrl ? 'insert-link-symbolic' : 'mail-unread-symbolic',
        icon_size: 18,
        style_class: isUrl ? 'sb-tile-icon-accent' : 'sb-tile-icon-secondary',
      })
    );

    const info = new St.BoxLayout({
      ...VERTICAL_BOX_PROPS,
      x_expand: true,
      y_align: Clutter.ActorAlign.CENTER,
    });
    const heading = new St.Label({
      text: isUrl ? `Tautan dari ${deviceName}` : `Teks dari ${deviceName}`,
      style_class: 'sb-activity-title',
    });
    heading.clutter_text.ellipsize = Pango.EllipsizeMode.END;
    const snippet = new St.Label({
      text: act.text || act.url || act.title || '',
      style_class: 'sb-activity-sub-mono',
    });
    snippet.clutter_text.ellipsize = Pango.EllipsizeMode.END;
    info.add_child(heading);
    info.add_child(snippet);

    const copyBtn = new St.Button({
      label: 'Salin',
      style_class: 'sb-btn-control',
      y_align: Clutter.ActorAlign.CENTER,
    });
    copyBtn.connect('clicked', () => {
      const textToCopy = act.url || act.text || act.title || '';
      St.Clipboard.get_default().set_text(St.ClipboardType.CLIPBOARD, textToCopy);
      this._sendAction({ action: 'copyToClipboard', text: textToCopy });
      copyBtn.label = 'Tersalin!';
    });

    box.add_child(tile);
    box.add_child(info);
    box.add_child(copyBtn);

    if (isUrl) {
      const openBtn = new St.Button({
        label: 'Buka',
        style_class: 'sb-btn-accent',
        y_align: Clutter.ActorAlign.CENTER,
      });
      openBtn.connect('clicked', () => {
        const url = act.url || act.text;
        if (url) {
          this._sendAction({ action: 'openExternal', url });
        }
      });
      box.add_child(openBtn);
    }

    return box;
  }

  _buildExpandedView() {
    const dev = this._getActiveDevice();
    const isConnected = dev?.status === 'connected';

    const panel = new St.BoxLayout({
      ...VERTICAL_BOX_PROPS,
      style_class: 'sb-panel-expanded',
      reactive: true,
      width: DIMENSIONS.expanded.width,
      height: DIMENSIONS.expanded.height,
    });

    // 1. Header
    const header = new St.BoxLayout({
      style_class: 'sb-header',
      y_align: Clutter.ActorAlign.CENTER,
    });

    const headerLeft = new St.BoxLayout({
      x_expand: true,
      y_align: Clutter.ActorAlign.CENTER,
      style: 'spacing: 8px;',
    });

    const dot = new St.Widget({
      style_class: `sb-status-dot ${isConnected ? 'connected' : 'muted'}`,
      y_align: Clutter.ActorAlign.CENTER,
    });
    const devTitle = new St.Label({
      text: dev?.name || 'SyncBoard Desktop',
      style_class: 'sb-header-title',
      y_align: Clutter.ActorAlign.CENTER,
    });
    const devStatus = new St.Label({
      text: `(${isConnected ? 'Terhubung' : 'Terputus'})`,
      style_class: 'sb-header-status',
      y_align: Clutter.ActorAlign.CENTER,
    });

    headerLeft.add_child(dot);
    headerLeft.add_child(devTitle);
    headerLeft.add_child(devStatus);

    const collapseBtn = new St.Button({
      style_class: 'sb-icon-btn',
      y_align: Clutter.ActorAlign.CENTER,
    });
    collapseBtn.set_child(new St.Icon({ icon_name: 'go-up-symbolic', icon_size: 16 }));
    collapseBtn.connect('clicked', () => this._collapse());

    header.add_child(headerLeft);
    header.add_child(collapseBtn);
    panel.add_child(header);

    // 2. Tab Navigation
    const tabBar = new St.BoxLayout({ style_class: 'sb-tabbar' });
    const tabs = [
      { key: 'kirim', label: 'Kirim' },
      { key: 'riwayat', label: 'Riwayat' },
      { key: 'perangkat', label: 'Perangkat' },
      { key: 'pengaturan', label: 'Pengaturan' },
    ];

    for (const tab of tabs) {
      const btn = new St.Button({
        label: tab.label,
        x_expand: true,
        style_class: `sb-tab-btn ${this._activeTab === tab.key ? 'active' : ''}`,
      });
      btn.connect('clicked', () => {
        if (this._activeTab === 'kirim' && this._activeEntry) {
          this._inputDraft = this._activeEntry.get_text();
        }
        this._activeTab = tab.key;
        this._render(false);
        if (tab.key === 'kirim' && this._activeEntry) {
          this._activeEntry.grab_key_focus();
        }
      });
      tabBar.add_child(btn);
    }
    panel.add_child(tabBar);

    // 3. Tab Content
    const contentWrap = new St.BoxLayout({
      ...VERTICAL_BOX_PROPS,
      style_class: 'sb-tab-content',
      y_expand: true,
      x_expand: true,
    });

    if (this._activeTab === 'kirim') {
      contentWrap.add_child(this._buildTabKirim(dev));
    } else if (this._activeTab === 'riwayat') {
      contentWrap.add_child(this._buildTabRiwayat());
    } else if (this._activeTab === 'perangkat') {
      contentWrap.add_child(this._buildTabPerangkat());
    } else {
      contentWrap.add_child(this._buildTabPengaturan());
    }

    panel.add_child(contentWrap);
    return panel;
  }

  _buildTabKirim(activeDevice) {
    const col = new St.BoxLayout({
      ...VERTICAL_BOX_PROPS,
      style: 'spacing: 14px;',
      x_expand: true,
    });

    // Quick Text / Link card
    const textCard = new St.BoxLayout({
      ...VERTICAL_BOX_PROPS,
      style_class: 'sb-card',
      x_expand: true,
    });

    const topRow = new St.BoxLayout({ x_expand: true });
    topRow.add_child(new St.Label({
      text: 'Kirim Teks atau Tautan',
      style_class: 'sb-label-secondary',
      x_expand: true,
      y_align: Clutter.ActorAlign.CENTER,
    }));

    const pasteBtn = new St.Button({
      label: 'Tempel Clipboard',
      style_class: 'sb-btn-link',
      y_align: Clutter.ActorAlign.CENTER,
    });

    const entry = new St.Entry({
      style_class: 'sb-entry',
      hint_text: 'Ketik pesan atau tempel tautan di sini...',
      can_focus: true,
      x_expand: true,
    });
    entry.clutter_text.single_line_mode = false;
    entry.clutter_text.line_wrap = true;
    entry.clutter_text.line_wrap_mode = Pango.WrapMode.WORD_CHAR;
    if (this._inputDraft) {
      entry.set_text(this._inputDraft);
    }
    this._activeEntry = entry;

    pasteBtn.connect('clicked', () => {
      St.Clipboard.get_default().get_text(St.ClipboardType.CLIPBOARD, (_cb, clipText) => {
        if (clipText) {
          entry.set_text(clipText);
          this._inputDraft = clipText;
        }
      });
    });

    const doSendText = () => {
      const rawText = entry.get_text();
      if (!rawText || !rawText.trim()) return;
      const isUrl = /^https?:\/\//i.test(rawText.trim());
      this._sendAction({
        action: 'sendText',
        text: rawText, // Byte-identical, no trimming!
        kind: isUrl ? 'link' : 'text',
        deviceId: activeDevice?.id,
      });
      this._inputDraft = '';
      entry.set_text('');
    };

    entry.clutter_text.connect('key-press-event', (_actor, event) => {
      const sym = event.get_key_symbol();
      const mods = event.get_state();
      if (
        (mods & Clutter.ModifierType.CONTROL_MASK) !== 0 &&
        (sym === Clutter.KEY_Return || sym === Clutter.KEY_KP_Enter)
      ) {
        doSendText();
        return Clutter.EVENT_STOP;
      }
      return Clutter.EVENT_PROPAGATE;
    });

    const bottomRow = new St.BoxLayout({ x_expand: true, style: 'padding-top: 4px;' });
    bottomRow.add_child(new St.Label({
      text: 'Tekan Ctrl+Enter untuk kirim',
      style_class: 'sb-label-muted',
      x_expand: true,
      y_align: Clutter.ActorAlign.CENTER,
    }));

    const sendBtn = new St.Button({
      label: 'Kirim',
      style_class: 'sb-btn-accent',
      y_align: Clutter.ActorAlign.CENTER,
    });
    sendBtn.connect('clicked', doSendText);
    bottomRow.add_child(sendBtn);

    topRow.add_child(pasteBtn);
    textCard.add_child(topRow);
    textCard.add_child(entry);
    textCard.add_child(bottomRow);

    // File Transfer Card
    const fileCard = new St.BoxLayout({
      style_class: 'sb-card',
      x_expand: true,
      y_align: Clutter.ActorAlign.CENTER,
    });

    const fileLeft = new St.BoxLayout({
      x_expand: true,
      y_align: Clutter.ActorAlign.CENTER,
      style: 'spacing: 12px;',
    });

    const fileTile = new St.Bin({ style_class: 'sb-row-tile', y_align: Clutter.ActorAlign.CENTER });
    fileTile.set_child(new St.Icon({ icon_name: 'document-send-symbolic', icon_size: 16, style_class: 'sb-tile-icon-accent' }));

    const fileLabels = new St.BoxLayout({ ...VERTICAL_BOX_PROPS, y_align: Clutter.ActorAlign.CENTER });
    fileLabels.add_child(new St.Label({ text: 'Kirim Berkas', style_class: 'sb-label-primary' }));
    fileLabels.add_child(new St.Label({ text: 'Pilih berkas dari komputer untuk dikirim', style_class: 'sb-label-muted' }));

    fileLeft.add_child(fileTile);
    fileLeft.add_child(fileLabels);

    const pickBtn = new St.Button({
      label: 'Pilih Berkas...',
      style_class: 'sb-btn-control',
      y_align: Clutter.ActorAlign.CENTER,
    });
    pickBtn.connect('clicked', () => {
      const targetId = activeDevice?.id;
      this._collapse();
      this._sendAction({ action: 'selectAndSendFiles', deviceId: targetId });
    });

    fileCard.add_child(fileLeft);
    fileCard.add_child(pickBtn);

    col.add_child(textCard);
    col.add_child(fileCard);
    return col;
  }

  _buildTabRiwayat() {
    const col = new St.BoxLayout({
      ...VERTICAL_BOX_PROPS,
      style: 'spacing: 10px;',
      x_expand: true,
      y_expand: true,
    });

    if (this._transfers.length === 0) {
      const empty = new St.Bin({ style_class: 'sb-empty-box', x_expand: true, y_expand: true });
      empty.set_child(new St.Label({
        text: 'Belum ada riwayat aktivitas.',
        style_class: 'sb-label-muted',
        x_align: Clutter.ActorAlign.CENTER,
        y_align: Clutter.ActorAlign.CENTER,
      }));
      col.add_child(empty);
    } else {
      const scroll = new St.ScrollView({
        style_class: 'sb-scroll',
        hscrollbar_policy: St.PolicyType.NEVER,
        vscrollbar_policy: St.PolicyType.AUTOMATIC,
        overlay_scrollbars: true,
        x_expand: true,
        y_expand: true,
      });

      const listBox = new St.BoxLayout({
        ...VERTICAL_BOX_PROPS,
        style: 'spacing: 8px;',
        x_expand: true,
      });

      for (const t of this._transfers.slice(0, 10)) {
        const isFile = t.kind === 'file' || t.kind === 'photo';
        const isLink = t.kind === 'link' || (!isFile && /^https?:\/\//i.test(t.textBody || ''));
        const row = new St.BoxLayout({
          style_class: 'sb-row-card',
          x_expand: true,
          y_align: Clutter.ActorAlign.CENTER,
        });

        const tile = new St.Bin({ style_class: 'sb-row-tile', y_align: Clutter.ActorAlign.CENTER });
        tile.set_child(new St.Icon({
          icon_name: isFile
            ? 'text-x-generic-symbolic'
            : isLink
              ? 'insert-link-symbolic'
              : 'mail-unread-symbolic',
          icon_size: 16,
          style_class: isLink ? 'sb-tile-icon-accent' : 'sb-tile-icon-secondary',
        }));

        const info = new St.BoxLayout({
          ...VERTICAL_BOX_PROPS,
          x_expand: true,
          y_align: Clutter.ActorAlign.CENTER,
        });
        const labelText = isFile ? (t.fileName || 'Berkas') : (t.textBody || '');
        const mainLbl = new St.Label({
          text: labelText,
          style_class: 'sb-label-primary',
          style: 'max-width: 225px;',
        });
        mainLbl.clutter_text.ellipsize = Pango.EllipsizeMode.END;

        const dirLabel = t.direction === 'incoming' ? 'Masuk' : 'Keluar';
        const timeStr = t.createdAt
          ? new Date(t.createdAt).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
          : '';
        const metaLbl = new St.Label({
          text: `${dirLabel} • ${timeStr}`,
          style_class: 'sb-label-muted',
        });

        info.add_child(mainLbl);
        info.add_child(metaLbl);

        const chipClass = t.status === 'Selesai'
          ? 'done'
          : (t.status === 'Gagal' || t.status === 'Dibatalkan')
            ? 'failed'
            : 'sending';
        const chip = new St.Label({
          text: t.status || 'Menunggu',
          style_class: `sb-chip ${chipClass}`,
          y_align: Clutter.ActorAlign.CENTER,
        });

        row.add_child(tile);
        row.add_child(info);
        row.add_child(chip);

        if (!isFile && t.textBody) {
          const copyBtn = new St.Button({
            style_class: 'sb-icon-btn',
            y_align: Clutter.ActorAlign.CENTER,
          });
          copyBtn.set_child(new St.Icon({ icon_name: 'edit-copy-symbolic', icon_size: 14 }));
          copyBtn.connect('clicked', () => {
            St.Clipboard.get_default().set_text(St.ClipboardType.CLIPBOARD, t.textBody);
            this._sendAction({ action: 'copyToClipboard', text: t.textBody });
          });
          row.add_child(copyBtn);
        } else if (isFile && t.savedPath) {
          const openBtn = new St.Button({
            style_class: 'sb-icon-btn',
            y_align: Clutter.ActorAlign.CENTER,
          });
          openBtn.set_child(new St.Icon({ icon_name: 'folder-open-symbolic', icon_size: 14 }));
          openBtn.connect('clicked', () => {
            this._sendAction({ action: 'openFolder', path: t.savedPath });
          });
          row.add_child(openBtn);
        }

        listBox.add_child(row);
      }

      scroll.set_child(listBox);
      col.add_child(scroll);
    }

    const openMainLink = new St.Button({
      label: 'Buka riwayat lengkap di jendela utama',
      style_class: 'sb-btn-link',
      x_align: Clutter.ActorAlign.CENTER,
    });
    openMainLink.connect('clicked', () => {
      this._collapse();
      this._sendAction({ action: 'openMainWindow' });
    });
    col.add_child(openMainLink);
    return col;
  }

  _buildTabPerangkat() {
    const col = new St.BoxLayout({
      ...VERTICAL_BOX_PROPS,
      style: 'spacing: 12px;',
      x_expand: true,
      y_expand: true,
    });

    const topRow = new St.BoxLayout({ x_expand: true, y_align: Clutter.ActorAlign.CENTER });
    topRow.add_child(new St.Label({
      text: `Perangkat Terpasang (${this._devices.length})`,
      style_class: 'sb-label-secondary',
      x_expand: true,
      y_align: Clutter.ActorAlign.CENTER,
    }));

    const pairBtn = new St.Button({
      label: '+ Pasang Baru',
      style_class: 'sb-btn-accent',
      y_align: Clutter.ActorAlign.CENTER,
    });
    pairBtn.connect('clicked', () => {
      this._collapse();
      this._sendAction({ action: 'openPairModal' });
    });
    topRow.add_child(pairBtn);
    col.add_child(topRow);

    if (this._devices.length === 0) {
      const empty = new St.Bin({ style_class: 'sb-empty-box', x_expand: true, y_expand: true });
      empty.set_child(new St.Label({
        text: 'Belum ada ponsel terpasang.',
        style_class: 'sb-label-muted',
        x_align: Clutter.ActorAlign.CENTER,
        y_align: Clutter.ActorAlign.CENTER,
      }));
      col.add_child(empty);
    } else {
      const scroll = new St.ScrollView({
        style_class: 'sb-scroll',
        hscrollbar_policy: St.PolicyType.NEVER,
        vscrollbar_policy: St.PolicyType.AUTOMATIC,
        overlay_scrollbars: true,
        x_expand: true,
        y_expand: true,
      });

      const listBox = new St.BoxLayout({
        ...VERTICAL_BOX_PROPS,
        style: 'spacing: 8px;',
        x_expand: true,
      });

      for (const dev of this._devices) {
        const isOnline = dev.status === 'connected';
        const row = new St.BoxLayout({
          style_class: 'sb-row-card',
          x_expand: true,
          y_align: Clutter.ActorAlign.CENTER,
        });

        const tile = new St.Bin({ style_class: 'sb-row-tile', y_align: Clutter.ActorAlign.CENTER });
        tile.set_child(new St.Icon({
          icon_name: 'phone-symbolic',
          icon_size: 16,
          style_class: 'sb-tile-icon-secondary',
        }));

        const info = new St.BoxLayout({
          ...VERTICAL_BOX_PROPS,
          x_expand: true,
          y_align: Clutter.ActorAlign.CENTER,
        });
        const nameLbl = new St.Label({ text: dev.name || 'Ponsel', style_class: 'sb-label-primary' });
        nameLbl.clutter_text.ellipsize = Pango.EllipsizeMode.END;

        const subRow = new St.BoxLayout({ style: 'spacing: 6px;', y_align: Clutter.ActorAlign.CENTER });
        subRow.add_child(new St.Widget({
          style_class: `sb-status-dot ${isOnline ? 'connected' : 'muted'}`,
          y_align: Clutter.ActorAlign.CENTER,
        }));
        subRow.add_child(new St.Label({
          text: isOnline ? 'Terhubung' : 'Terputus',
          style_class: 'sb-label-muted',
        }));

        info.add_child(nameLbl);
        info.add_child(subRow);

        row.add_child(tile);
        row.add_child(info);

        if (isOnline) {
          const discBtn = new St.Button({
            label: 'Putuskan',
            style_class: 'sb-btn-danger',
            y_align: Clutter.ActorAlign.CENTER,
          });
          discBtn.connect('clicked', () => {
            this._sendAction({ action: 'disconnectDevice', id: dev.id });
          });
          row.add_child(discBtn);
        }

        const rmBtn = new St.Button({
          style_class: 'sb-icon-btn',
          y_align: Clutter.ActorAlign.CENTER,
        });
        rmBtn.set_child(new St.Icon({ icon_name: 'user-trash-symbolic', icon_size: 14 }));
        rmBtn.connect('clicked', () => {
          this._sendAction({ action: 'removeDevice', id: dev.id });
        });
        row.add_child(rmBtn);

        listBox.add_child(row);
      }

      scroll.set_child(listBox);
      col.add_child(scroll);
    }

    return col;
  }

  _buildTabPengaturan() {
    const col = new St.BoxLayout({
      ...VERTICAL_BOX_PROPS,
      style: 'spacing: 14px;',
      x_expand: true,
    });

    const themeCard = new St.BoxLayout({
      style_class: 'sb-card',
      x_expand: true,
      y_align: Clutter.ActorAlign.CENTER,
    });

    const left = new St.BoxLayout({
      ...VERTICAL_BOX_PROPS,
      x_expand: true,
      y_align: Clutter.ActorAlign.CENTER,
    });
    left.add_child(new St.Label({ text: 'Tema Tampilan', style_class: 'sb-label-primary' }));
    left.add_child(new St.Label({
      text: 'Pilih mode gelap, terang, atau ikuti sistem',
      style_class: 'sb-label-muted',
    }));

    const track = new St.BoxLayout({
      style_class: 'sb-segmented-track',
      y_align: Clutter.ActorAlign.CENTER,
    });

    const modes = [
      { key: 'light', label: 'Terang' },
      { key: 'dark', label: 'Gelap' },
      { key: 'system', label: 'Sistem' },
    ];

    for (const m of modes) {
      const segBtn = new St.Button({
        label: m.label,
        style_class: `sb-segmented-btn ${this._theme === m.key ? 'selected' : ''}`,
      });
      segBtn.connect('clicked', () => {
        this._theme = m.key;
        if (m.key === 'dark') this._isDark = true;
        else if (m.key === 'light') this._isDark = false;
        this._applyThemeClass();
        this._sendAction({ action: 'saveSetting', key: 'theme', value: m.key });
        this._render(false);
      });
      track.add_child(segBtn);
    }

    themeCard.add_child(left);
    themeCard.add_child(track);

    const openAppBtn = new St.Button({
      label: 'Buka Jendela Utama Lengkap',
      style_class: 'sb-btn-control',
      x_expand: true,
    });
    openAppBtn.connect('clicked', () => {
      this._collapse();
      this._sendAction({ action: 'openMainWindow' });
    });

    col.add_child(themeCard);
    col.add_child(openAppBtn);
    return col;
  }
}
