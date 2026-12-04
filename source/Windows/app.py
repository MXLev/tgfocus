"""Experimental personal Windows client: a tray icon, settings, bundled worker."""
import ui_language
from ui_language import shown, tr
import json
import os
from pathlib import Path
import sys
import tempfile
import time
import traceback

from PySide6.QtCore import QLockFile, QPointF, QSignalBlocker, QTimer
from PySide6.QtGui import QAction, QColor, QIcon, QPainter, QPainterPath, QPixmap
from PySide6.QtWidgets import QApplication, QMenu, QMessageBox, QSystemTrayIcon

from controller import Controller
from platform_services import APP_ID, NotificationService, _ensure_winrt, _is_unpackaged, _launcher, _register_app_id
from dnd import WnfApi, WnfDndMonitor
from storage import CredentialVault
from window import SettingsWindow
from icons import application_icon, asset_path, verify_executable_icon
from version import VERSION


def tray_icon(enabled):
    pixmap = QPixmap(32, 32)
    pixmap.fill(QColor(0, 0, 0, 0))
    painter = QPainter(pixmap)
    painter.setRenderHint(QPainter.RenderHint.Antialiasing)
    painter.setPen(QColor("#2779e8" if enabled else "#777777"))
    painter.setBrush(QColor("#2779e8" if enabled else "#777777"))
    painter.drawEllipse(1, 1, 30, 30)
    path = QPainterPath(QPointF(7, 14))
    path.lineTo(25, 7)
    path.lineTo(19, 25)
    path.lineTo(14, 18)
    path.closeSubpath()
    painter.setPen(QColor("white"))
    painter.setBrush(QColor("white"))
    painter.drawPath(path)
    painter.end()
    return QIcon(pixmap)


def data_directory():
    override = os.environ.get("TELEGRAM_FOCUS_DATA_DIR")
    if override:
        return Path(override)
    root = os.environ.get("LOCALAPPDATA")
    if not root:
        raise RuntimeError("Windows LocalAppData is unavailable")
    return Path(root) / "TGFocus"


def smoke_native(directory):
    if sys.platform != "win32":
        return {"platform": "non-Windows UI/IPC test", "native": "not tested"}
    # Import explicitly: unavailable server features are different from missing
    # frozen Python bindings, which must fail the packaging check.
    import winrt.windows.ui.notifications
    import windows_toasts
    _ensure_winrt()  # Core runtime initialization must work even on a CI server.
    from notification_smoke import run_notification_construction_smoke
    construction = run_notification_construction_smoke()
    if not _is_unpackaged():
        raise RuntimeError("Portable EXE did not report unpackaged identity")
    embedded_icon = False
    if getattr(sys, "frozen", False):
        icon_mode = os.environ.get("TELEGRAM_FOCUS_SMOKE_EXE_ICONS", "custom")
        if icon_mode not in {"custom", "none"}:
            raise RuntimeError("Invalid smoke EXE icon expectation")
        embedded_icon = icon_mode == "custom"
        verify_executable_icon(Path(sys.executable), expected=embedded_icon)
        verify_executable_icon(Path(sys.executable).parent / "helper/focus-worker.exe", expected=embedded_icon)
        from PySide6.QtGui import QImage
        if application_icon().isNull() or QImage(str(asset_path("app.png"))).isNull():
            raise RuntimeError("Bundled app/notification icon did not load")
    vault = CredentialVault(directory / "native-smoke")
    fake = {"apiId": "1", "apiHash": "TEST_HASH", "session": "TEST_SESSION",
            "aiKeys": {"openrouter": "TEST_KEY_NOT_REAL"}}
    vault.save(fake)
    if vault.load() != fake:
        raise RuntimeError("DPAPI round trip failed")
    ciphertext = vault.path.read_bytes()
    if b"TEST_SESSION" in ciphertext or b"TEST_KEY_NOT_REAL" in ciphertext:
        raise RuntimeError("Plaintext credentials in DPAPI vault")
    import winreg
    from shell_identity import get_programs_directory, read_shortcut
    programs = get_programs_directory()
    if not programs.is_absolute():
        raise RuntimeError("Current-user Programs directory is not absolute")
    smoke_id = APP_ID + ".Smoke"
    try:
        shortcut = _register_app_id(shortcut_directory=directory / "identity-smoke", app_id=smoke_id)
        executable, arguments = _launcher()
        if read_shortcut(shortcut) != dict(executable=str(executable), arguments=arguments, app_id=smoke_id):
            raise RuntimeError("Native shortcut identity round trip failed")
    finally:
        try:
            winreg.DeleteKey(winreg.HKEY_CURRENT_USER, "Software\\Classes\\AppUserModelId\\" + smoke_id)
        except FileNotFoundError:
            pass
    from shell_identity import get_startup_directory
    from startup import StartupService
    if not get_startup_directory().is_absolute():
        raise RuntimeError("Current-user Startup directory is not absolute")
    startup = StartupService(directory=directory / "startup-smoke")
    if startup.registered or not startup.set_enabled(True) or not startup.current:
        raise RuntimeError("Isolated startup shortcut registration failed")
    startup_path = directory / "startup-smoke/TGFocus.lnk"
    before = startup_path.stat().st_mtime_ns
    startup.refresh()
    if not startup.set_enabled(True) or startup_path.stat().st_mtime_ns != before:
        raise RuntimeError("Startup registration was unnecessarily rewritten")
    if not startup.set_enabled(False) or startup_path.exists():
        raise RuntimeError("Isolated startup shortcut removal failed")
    WnfApi()  # Frozen ctypes exports must bind even if Server has no DND shell.
    observer = WnfDndMonitor(lambda: None)
    try:
        subscribed = observer.start()
        active, focus_status = observer.read()
    finally:
        if not observer.close():
            raise RuntimeError("WNF subscription cleanup failed")
    # No real Start Menu shortcut or production AUMID is installed by smoke.
    notifications = NotificationService(register_identity=False)
    available = notifications.available
    notifications.close()  # No actual notifications or account/network requests.
    return {"platform": "Windows", "dpapi": "OK", "focus": active,
            "version": VERSION,
            "embedded_icon": embedded_icon, **construction,
            "startup_identity": "OK",
            "focus_status": focus_status, "wnf_subscribed": subscribed, "shortcut_identity": "OK",
            "native_notifications_available": available}


def write_receipt(value):
    destination = os.environ.get("TELEGRAM_FOCUS_SMOKE_RESULT")
    if destination:
        Path(destination).write_text(json.dumps(value, ensure_ascii=False), encoding="utf-8")
    if sys.stdout is not None:
        print("Windows app startup smoke test: " + ("OK" if value.get("ok") else "FAILED"), flush=True)


def main():
    smoke = "--startup-smoke-test" in sys.argv
    if sys.platform != "win32" and not smoke:
        if sys.stderr is not None:
            print("This tray client is for Windows. Use the native macOS app on a Mac.", file=sys.stderr)
        return 2
    temporary = None
    if smoke and not os.environ.get("TELEGRAM_FOCUS_DATA_DIR"):
        temporary = tempfile.TemporaryDirectory(prefix="tgfocus-ui-smoke-")
        os.environ["TELEGRAM_FOCUS_DATA_DIR"] = temporary.name
    application = QApplication(sys.argv)
    application.setApplicationName("TGFocus")
    application.setApplicationVersion(VERSION)
    application.setOrganizationName("MXLev")
    application.setQuitOnLastWindowClosed(False)
    application.setWindowIcon(application_icon())
    directory = data_directory()
    directory.mkdir(parents=True, exist_ok=True)
    lock = QLockFile(str(directory / "runtime.lock"))
    lock.setStaleLockTime(0)
    if not lock.tryLock(0):
        if not smoke and "--autostart" not in sys.argv:
            ui_language.current = ui_language.read_language(directory)
            QMessageBox.information(None, tr("TGFocus is already running"), tr(
                "Open the TGFocus icon near the clock or under the ^ arrow. To launch another version, quit the "
                "current copy from its tray menu first."))
        return 0 if not smoke and "--autostart" in sys.argv else 1
    controller = Controller(directory, smoke=smoke, startup_launch="--autostart" in sys.argv)
    window = SettingsWindow(controller)
    controller.settings_requested.connect(window.show_page)
    application.aboutToQuit.connect(controller.shutdown)

    if smoke:
        deadline = time.monotonic() + 20
        timer = QTimer()
        timer.setInterval(50)

        def check():
            if not controller.helper_ready:
                if time.monotonic() >= deadline:
                    timer.stop()
                    write_receipt({"ok": False, "error": "WorkerStartupTimeout"})
                    application.exit(1)
                return
            timer.stop()
            try:
                window.show_page("overview")
                if window.language.currentData() != "en" or window.tabs.tabText(0) != "Overview":
                    raise RuntimeError("English did not load on a fresh launch")
                window.language.setCurrentIndex(window.language.findData("ru"))
                if window.tabs.tabText(0) != "Обзор" or window.filter_status.text() != "Фильтр выключен":
                    raise RuntimeError("Bundled Russian translations did not load")
                window.language.setCurrentIndex(window.language.findData("en"))
                if not window.isVisible():
                    raise RuntimeError("Settings did not open")
                window.close()
                if window.isVisible():
                    raise RuntimeError("Settings did not hide")
                window.show_page("ai")
                if not window.isVisible():
                    raise RuntimeError("Settings did not reopen")
                window.hide()
                result = smoke_native(directory)
                write_receipt({"ok": True, "checks": result})
                application.exit(0)
            except Exception as error:
                # Smoke uses isolated, synthetic state and no account secrets.
                write_receipt({"ok": False, "error": traceback.format_exc()})
                application.exit(1)
        timer.timeout.connect(check)
        timer.start()
    else:
        # At sign-in Explorer's tray may not exist yet. Qt keeps a visible tray
        # icon pending and adds it when the system tray becomes available.
        if not QSystemTrayIcon.isSystemTrayAvailable() and "--autostart" not in sys.argv:
            QMessageBox.critical(None, tr("System tray unavailable"), tr("TGFocus needs the Windows system tray by the clock. Start it in a regular desktop session."))
            return 1
        tray = QSystemTrayIcon(tray_icon(False), application)
        menu = QMenu()
        status = QAction(controller.filter_title, menu)
        status.setEnabled(False)
        menu.addAction(status)
        master = QAction(tr("Enable the filter"), menu)
        master.setCheckable(True)
        master.toggled.connect(controller.set_filter_enabled)
        menu.addAction(master)
        connection = QAction(controller.status_text, menu)
        connection.setEnabled(False)
        menu.addAction(connection)
        menu.addSeparator()
        settings = menu.addAction(tr("Open settings…"))
        settings.triggered.connect(lambda: window.show_page("overview"))
        test = menu.addAction(tr("Test notification"))
        test.triggered.connect(controller.test_notification)
        menu.addSeparator()
        quit_action = menu.addAction(tr("Quit TGFocus"), application.quit)
        tray.setContextMenu(menu)

        icon_enabled = False  # The tray is constructed with the disabled icon.

        def refresh():
            nonlocal icon_enabled
            status.setText(shown(controller.filter_title))
            connection.setText(shown(controller.status_text))
            blocker = QSignalBlocker(master)
            master.setChecked(controller.config.get("enabled", False))
            del blocker
            enabled = controller.effective_filter_enabled
            if enabled != icon_enabled:
                tray.setIcon(tray_icon(enabled))
                icon_enabled = enabled
            tray.setToolTip("TGFocus — " + shown(controller.filter_title) + "\n" + shown(controller.status_text))

        def retranslate():
            master.setText(tr("Enable the filter"))
            settings.setText(tr("Open settings…"))
            test.setText(tr("Test notification"))
            quit_action.setText(tr("Quit TGFocus"))

        controller.language_changed.connect(retranslate)
        controller.changed.connect(refresh)
        tray.activated.connect(lambda reason: window.show_page("overview") if reason in (
            QSystemTrayIcon.ActivationReason.Trigger, QSystemTrayIcon.ActivationReason.DoubleClick) else None)
        application.aboutToQuit.connect(tray.hide)
        tray.show()
        refresh()
        if not controller._secrets.get("session") and "--autostart" not in sys.argv:
            window.show_page("connection")
    QTimer.singleShot(0, controller.start)
    result = application.exec()
    controller.shutdown()
    lock.unlock()
    if temporary:
        temporary.cleanup()
    return result


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        if "--startup-smoke-test" in sys.argv:
            write_receipt({"ok": False, "error": traceback.format_exc()})
        elif sys.stderr is not None:
            print(tr("TGFocus could not start: ") + type(error).__name__, file=sys.stderr)
        sys.exit(1)
