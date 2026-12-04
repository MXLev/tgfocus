"""Tray-client state. Credentials cross only DPAPI and the worker's stdin pipe."""
import ui_language
from ui_language import msg, shown, restore_fields
import copy
import re
import sys
from collections import deque
from datetime import datetime

from PySide6.QtCore import QAbstractNativeEventFilter, QCoreApplication, QObject, Qt, Signal, Slot

from bridge import WorkerBridge
from platform_services import NotificationService
from dnd import WnfDndMonitor, is_resume_message
from protocol import AIFailureGate
from storage import ConfigStore, CredentialVault, DEFAULT_CONFIG, normalize_config
from startup import StartupService


class _ResumeFilter(QAbstractNativeEventFilter):
    def __init__(self, wake):
        super().__init__()
        self.wake = wake

    def nativeEventFilter(self, event_type, message):
        if bytes(event_type) in (b"windows_generic_MSG", b"windows_dispatcher_MSG") and is_resume_message(message):
            self.wake()
        return False, 0


class Controller(QObject):
    changed = Signal()
    activity_changed = Signal()
    language_changed = Signal()
    qr_changed = Signal(str)
    simulation_received = Signal(bool, object)
    settings_requested = Signal(str)
    startup_offer_requested = Signal()
    _dnd_dirty = Signal()
    _notification_error = Signal(int, object)

    def __init__(self, directory, *, smoke=False, startup_launch=False, parent=None):
        super().__init__(parent)
        ui_language.current = ui_language.read_language(directory)
        self.config_store = ConfigStore(directory)
        self.vault = CredentialVault(directory)
        self.config = copy.deepcopy(DEFAULT_CONFIG)
        self._secrets = {}
        self.state, self.status_text = "disconnected", msg("No account connected yet")
        self.account_name = self.error_text = self.qr_url = ""
        self.ai_status = msg("AI is off")
        self.dialogs = []
        self.activities = deque(maxlen=50)
        self.passed = self.suppressed = 0
        self.helper_ready = False
        self.focus_state = None
        self.focus_status = msg("Manual filter control")
        self.can_resend = False
        self.resend_at = 0
        self.qr_expires_at = 0
        self.delivery_method = ""
        self._smoke = smoke
        self._startup_launch = startup_launch
        self._closing = False
        self._ai_failure = AIFailureGate()
        self.notifications = None if smoke else NotificationService()
        self.startup = None if smoke else StartupService()
        self._notification_error.connect(self._notification_failed, Qt.ConnectionType.QueuedConnection)
        if self.notifications:
            self.notifications.on_failure = self._notification_error.emit
        if not smoke:
            try:
                self.config = self.config_store.load()
            except Exception:
                self.error_text = msg(
                    "Could not read your settings. The filter is off and the original file is protected. Restore "
                    "rules.json, or back it up and move it out of the data folder, then restart TGFocus.")
            try:
                self._secrets = self.vault.load()
            except Exception:
                self.error_text = msg("Could not read your protected credentials. Sign in again. The previous file was preserved.")
        self._dnd_dirty.connect(self._dnd_changed, Qt.ConnectionType.QueuedConnection)
        self.dnd = WnfDndMonitor(self._dnd_dirty.emit)
        self._resume_filter = _ResumeFilter(self._dnd_dirty.emit)
        if sys.platform == "win32" and not smoke:
            QCoreApplication.instance().installNativeEventFilter(self._resume_filter)
        self.bridge = WorkerBridge(self)
        self.bridge.event.connect(self.receive)
        self.bridge.error.connect(self._worker_error)
        self.bridge.stopped.connect(self._worker_stopped)
        self._configure_focus()

    @property
    def effective_filter_enabled(self):
        return self.config.get("enabled", False) and (
            not self.config.get("windowsFocusAutomation", False) or self.focus_state is True)

    @property
    def filter_title(self):
        return msg("Filter on") if self.effective_filter_enabled else msg("Filter off")

    @property
    def connected(self):
        return self.state == "connected"

    def start(self):
        self.bridge.start()

    def refresh_startup(self):
        if self.startup:
            self.startup.refresh()
        self.changed.emit()

    def set_startup_enabled(self, enabled):
        previous = self.startup.status_text if self.startup else ""
        if not self.startup or not self.startup.set_enabled(bool(enabled)):
            self._worker_error(self.startup.status_text if self.startup else msg("Startup is unavailable in test mode."))
            return False
        if self.error_text == previous:
            self.error_text = ""
        self._mark_startup_offer_shown()
        return True

    def _mark_startup_offer_shown(self):
        self.config = dict(self.config, startupOfferShown=True)
        if not self._smoke and not self.config_store.load_failed:
            try:
                self.config_store.save(self.config)
            except Exception:
                self.error_text = msg("Could not save the startup prompt preference.")
        self.changed.emit()

    def _offer_startup(self):
        if (self._smoke or self._startup_launch or self._closing or not self.startup or
                not self.startup.available or self.config.get("startupOfferShown")):
            return
        # Persist before showing the dialog; declining must not trigger a prompt
        # on every reconnect. This preference is never sent to the worker.
        self._mark_startup_offer_shown()
        if not self.startup.registered:
            self.startup_offer_requested.emit()

    @Slot(object)
    def _worker_error(self, message):
        self.error_text = message
        self.changed.emit()

    @Slot()
    def _worker_stopped(self):
        self.helper_ready = False
        self.state = "disconnected"
        self.status_text = msg("The Telegram worker stopped. Restart the app.")
        self.changed.emit()

    def clear_error(self):
        self.error_text = ""
        self.changed.emit()

    def update_config(self, changes):
        try:
            updated = normalize_config(dict(self.config, **changes))
        except Exception:
            self.error_text = msg("Could not apply the settings. Check the field values.")
            self.changed.emit()
            return False
        self.config = updated
        if not self.config.get("aiEnabled"):
            self._ai_failure.reset()
        if not self._smoke:
            try:
                self.config_store.save(self.config)
            except Exception:
                self.error_text = (msg(
                    "The original settings are protected after a read error. Changes apply until restart. Restore "
                    "rules.json, or back it up and move it out of the data folder.")
                                   if self.config_store.load_failed else msg("Settings apply until restart but could not be saved to disk."))
        self._configure_focus()
        self._sync_config()  # Privacy changes apply even when writing preferences failed.
        self.changed.emit()
        return True

    def set_language(self, language):
        if language not in ("en", "ru") or language == ui_language.current:
            return
        try:
            self.config_store.save_language(language)
        except OSError:
            self._worker_error(msg("Could not save the language preference."))
            return
        ui_language.current = language
        self.language_changed.emit()
        self.changed.emit()

    def set_filter_enabled(self, enabled):
        self.update_config({"enabled": bool(enabled)})

    def _configure_focus(self):
        if self.config.get("enabled") and self.config.get("windowsFocusAutomation"):
            if not self._smoke:
                self.dnd.start()
            self.focus_state, self.focus_status = self._read_focus()
        else:
            self.dnd.close()
            self.focus_state = None
            self.focus_status = (msg("Automatic mode: main filter off") if self.config.get("windowsFocusAutomation")
                                 else msg("Manual filter control"))

    @Slot()
    def _dnd_changed(self):
        if not self._closing and self.config.get("enabled") and self.config.get("windowsFocusAutomation"):
            self._refresh_focus()

    def _read_focus(self):
        if self._smoke:
            return None, msg("Test mode does not access the user’s current state")
        return self.dnd.read()

    def _refresh_focus(self):
        state, status = self._read_focus()
        if (state, status) == (self.focus_state, self.focus_status):
            return
        state_changed = state != self.focus_state
        self.focus_state, self.focus_status = state, status
        if state_changed:
            self._sync_config()
        self.changed.emit()

    def _sync_config(self):
        if not self.helper_ready or self._closing:
            return
        config = self.config.copy()
        config.pop("startupOfferShown", None)
        config["processingEnabled"] = self.effective_filter_enabled
        config["aiApiKey"] = self._secrets.get("aiKeys", {}).get(config.get("aiProvider"), "") if config.get("aiEnabled") else ""
        self.bridge.send({"command": "config", "config": config})

    def _save_secrets(self):
        if self._smoke:
            self.error_text = msg("Sign-in and key storage are disabled in test mode.")
            self.changed.emit()
            return False
        try:
            self.vault.save(self._secrets)
            return True
        except Exception:
            self.error_text = msg("Could not save credentials to Windows protected storage.")
            self.changed.emit()
            return False

    def connect_telegram(self, api_id, api_hash):
        api_id, api_hash = str(api_id).strip(), str(api_hash).strip()
        saved_id = str(self._secrets.get("apiId", "")).strip()
        reuse_saved = not api_hash and (not api_id or api_id == saved_id)
        if reuse_saved:
            api_id, api_hash = saved_id, self._secrets.get("apiHash", "")
        if not re.fullmatch(r"[0-9]{1,10}", api_id) or not 0 < int(api_id) < 2**31 or not re.fullmatch(r"[a-fA-F0-9]{32}", api_hash):
            self._worker_error(msg("Enter the numeric API ID and the 32-digit hexadecimal API Hash from my.telegram.org."))
            return
        if not self.helper_ready:
            self._worker_error(msg("Wait for the Telegram worker to start."))
            return
        if reuse_saved and not self._smoke:
            self.error_text = ""
            self._connect_saved()
            return
        previous = copy.deepcopy(self._secrets)
        self._secrets.update(apiId=api_id, apiHash=api_hash)
        if not self._save_secrets():
            self._secrets = previous
            return
        self.error_text = ""
        self._connect_saved()

    def _connect_saved(self):
        self.bridge.send({"command": "connect", "apiId": self._secrets.get("apiId", ""),
            "apiHash": self._secrets.get("apiHash", ""), "session": self._secrets.get("session", "")})

    def auth(self, command, value=None):
        if self._smoke:
            return
        if command not in {"phone", "code", "password", "qr", "resend", "cancelAuth"}:
            return
        request = {"command": command}
        if command in {"phone", "code", "password"}:
            if not isinstance(value, str) or not value or len(value) > 4096:
                return
            request[command] = value
        self.error_text = ""
        self.bridge.send(request)
        self.changed.emit()

    def load_dialogs(self):
        if not self.connected:
            self._worker_error(msg("Connect Telegram under Connection first."))
            return
        self.bridge.send({"command": "dialogs"})

    def simulate(self, message):
        if self.helper_ready:
            self.bridge.send({"command": "simulate", "message": message})

    def has_ai_key(self, provider=None):
        return bool(self._secrets.get("aiKeys", {}).get(provider or self.config.get("aiProvider")))

    def save_ai_key(self, key):
        key = key.strip()
        if len(key) > 4096 or "\n" in key or "\r" in key:
            self._worker_error(msg("The API key must fit on one line and be at most 4,096 characters long."))
            return
        previous = copy.deepcopy(self._secrets)
        keys = self._secrets.setdefault("aiKeys", {})
        if key:
            keys[self.config["aiProvider"]] = key
        else:
            keys.pop(self.config["aiProvider"], None)
        if not self._save_secrets():
            self._secrets = previous
            return
        self.ai_status = msg("Key saved") if key else msg("Key deleted")
        self._sync_config()
        self.changed.emit()

    def test_ai(self):
        if not self.config.get("aiEnabled"):
            self._worker_error(msg("Enable AI processing first."))
            return
        self.ai_status = msg("Checking with a sample message…")
        self.bridge.send({"command": "testAI"})
        self.changed.emit()

    def logout(self):
        self.set_filter_enabled(False)
        self.bridge.send({"command": "logout"})

    def test_notification(self):
        previous_error = self.notifications.error if self.notifications else ""
        if not self._notify("TGFocus", msg("Test notification. To receive banners during Do not disturb, add TGFocus to Windows priority notifications.")):
            self._worker_error(self.notifications.error if self.notifications else msg("System notifications are unavailable."))
        else:
            if previous_error and self.error_text == previous_error:
                self.error_text = ""
            self.changed.emit()

    @Slot(int, object)
    def _notification_failed(self, generation, message):
        if not self._closing and self.notifications and generation == self.notifications.generation:
            self._worker_error(message)

    @property
    def notification_status(self):
        return self.notifications.status_text if self.notifications else msg("System notifications are disabled in test mode.")

    def repair_notifications(self):
        if self.notifications:
            previous_error = self.notifications.error
            if not self.notifications.repair():
                self._worker_error(self.notifications.error)
            elif previous_error and self.error_text == previous_error:
                self.error_text = ""
        self.changed.emit()

    def _notify(self, title, body, *, subtitle="", silent=False, url="", on_activate=None):
        return self.notifications is not None and self.notifications.show(shown(title), shown(body), subtitle=shown(subtitle),
            silent=silent, url=url, on_activate=on_activate)

    @Slot(object)
    def receive(self, event):
        event = restore_fields(event)
        kind = event.get("type")
        if kind == "ready":
            self.helper_ready = True
            self._sync_config()
            if self._secrets.get("session") and not self._smoke:
                self._connect_saved()
        elif kind == "state":
            self.state = event.get("state", "disconnected")
            self.status_text = event.get("message", "")
            if event.get("name"):
                self.account_name = event["name"]
            if self.state != "qr":
                self.qr_url = ""
                self.qr_changed.emit("")
            if self.state == "connected":
                self._offer_startup()
        elif kind == "qr":
            url = event.get("url", "")
            self.qr_url = url if re.fullmatch(r"tg://login\?token=[A-Za-z0-9_-]{1,2048}", url) else ""
            self.qr_expires_at = event.get("expiresAt", 0)
            self.qr_changed.emit(self.qr_url)
        elif kind == "delivery":
            self.can_resend = bool(event.get("canResend"))
            self.resend_at = event.get("resendAt", 0)
            self.delivery_method = event.get("method", "")
        elif kind == "session":
            self._secrets["session"] = event.get("session", "")
            self._save_secrets()
        elif kind == "error":
            self.error_text = event.get("message", msg("Telegram worker error"))
            if not event.get("recoverable"):
                self.state = "disconnected"
        elif kind == "invalidSession":
            self._secrets["session"] = ""
            self._save_secrets()
            self.state, self.status_text = "disconnected", msg("Session revoked. Sign in again.")
        elif kind == "loggedOut":
            for key in ("apiId", "apiHash", "session"):
                self._secrets.pop(key, None)
            self._save_secrets()
            self.dialogs, self.account_name = [], ""
            self.state, self.status_text = "disconnected", msg("Signed out. The Telegram session was revoked.")
        elif kind == "dialogs":
            self.dialogs = event.get("items", [])[:500]
        elif kind == "simulation":
            self.simulation_received.emit(bool(event.get("allowed")), event.get("reason", ""))
        elif kind == "aiStatus" and self.config.get("aiEnabled"):
            self.ai_status = event.get("message", "")
            if self._ai_failure.should_notify(event.get("connection")):
                self._notify(msg("AI connection unavailable"),
                    msg("The AI filter is temporarily unavailable. Local rules are in use. Check your AI settings."),
                    silent=True, on_activate=lambda: self.settings_requested.emit("ai"))
        elif kind == "message":
            if self.effective_filter_enabled:
                self._message(event)
            return
        self.changed.emit()

    def _message(self, event):
        allowed = bool(event.get("allowed"))
        if allowed and self.config.get("windowsFocusAutomation"):
            # Recheck the current native state even if a queued WNF signal is
            # delayed; an old AI/worker result must not deliver after DND ends.
            self._refresh_focus()
            if not self.effective_filter_enabled:
                return
        self.passed += int(allowed)
        self.suppressed += int(not allowed)
        self.activities.appendleft({"time": datetime.now().time().isoformat(timespec="seconds"), "title": event.get("title", "Telegram"),
            "reason": event.get("reason", ""), "allowed": allowed, "url": event.get("url", "tg://")})
        if allowed:
            if self.config.get("showPreview"):
                body = event["text"] if "text" in event else msg("New message")
            else:
                body = msg("New priority message in Telegram")
            if not self._notify(event.get("title", "Telegram"), body,
                subtitle=event.get("sender", "") if event.get("kind") != "private" else "",
                silent=not self.config.get("playSound"), url=event.get("url", "tg://")):
                error = self.notifications.error if self.notifications else msg("System notifications are unavailable.")
                if error != self.error_text:
                    self._worker_error(error)
        self.activity_changed.emit()

    def shutdown(self):
        if self._closing:
            return
        self._closing = True
        self.dnd.close()
        if sys.platform == "win32" and not self._smoke:
            QCoreApplication.instance().removeNativeEventFilter(self._resume_filter)
        self.bridge.stop()
        if self.notifications:
            self.notifications.close()
