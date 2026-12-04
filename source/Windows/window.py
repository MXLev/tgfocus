"""Small Windows settings window. Telegram and network work stay in the controller."""
from __future__ import annotations

import ui_language
from ui_language import shown, tr
from static_texts import StaticTexts

import re
from version import VERSION

from PySide6.QtCore import Qt, QSignalBlocker, QTimer, QUrl
from PySide6.QtGui import QColor, QDesktopServices, QImage, QPainter, QPixmap
from PySide6.QtWidgets import (
    QAbstractItemView, QCheckBox, QComboBox, QDialog, QDialogButtonBox,
    QFormLayout, QGroupBox, QHBoxLayout, QLabel, QLineEdit, QListWidget,
    QListWidgetItem, QMainWindow, QMessageBox, QPlainTextEdit, QPushButton,
    QScrollArea, QSpinBox, QTabWidget, QVBoxLayout, QWidget,
)


def paragraph(text: str) -> QLabel:
    label = QLabel(text)
    label.setWordWrap(True)
    label.setTextFormat(Qt.TextFormat.PlainText)
    label.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
    return label


def secret_field(placeholder: str) -> QLineEdit:
    field = QLineEdit()
    field.setPlaceholderText(placeholder)
    field.setEchoMode(QLineEdit.EchoMode.Password)
    return field


class DialogPicker(QDialog):
    """Pick recent dialogs without exposing chat contents or account credentials."""
    def __init__(self, controller, mode: str, parent=None):
        super().__init__(parent)
        self.controller, self.mode = controller, mode
        self.setAttribute(Qt.WidgetAttribute.WA_DeleteOnClose, True)
        self.setWindowTitle({"people": "Priority contacts", "chats": "Groups and channels",
                             "aiExcludedChats": "Never send to AI"}[mode])
        self.resize(540, 440)
        layout = QVBoxLayout(self)
        layout.addWidget(paragraph("Choose from your last 500 chats, then select Add."))
        self.search = QLineEdit()
        self.search.setPlaceholderText("Search by name")
        self.search.textChanged.connect(self.refresh)
        layout.addWidget(self.search)
        self.list = QListWidget()
        self.list.setSelectionMode(QAbstractItemView.SelectionMode.ExtendedSelection)
        layout.addWidget(self.list)
        self.status = paragraph("")
        layout.addWidget(self.status)
        row = QHBoxLayout()
        refresh_button = QPushButton("Refresh chats")
        refresh_button.clicked.connect(lambda: controller.load_dialogs())
        row.addWidget(refresh_button)
        row.addStretch()
        buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Ok | QDialogButtonBox.StandardButton.Cancel)
        buttons.button(QDialogButtonBox.StandardButton.Ok).setText("Add")
        buttons.button(QDialogButtonBox.StandardButton.Cancel).setText("Cancel")
        buttons.accepted.connect(self.add_selected)
        buttons.rejected.connect(self.reject)
        row.addWidget(buttons)
        layout.addLayout(row)
        self._labels = StaticTexts(self)
        self._labels.apply()
        controller.language_changed.connect(self.retranslate)
        controller.changed.connect(self.refresh)
        self.finished.connect(lambda _result: self._disconnect())
        self.refresh()

    def retranslate(self):
        self._labels.apply()

    def _disconnect(self):
        try:
            self.controller.changed.disconnect(self.refresh)
        except (RuntimeError, TypeError):
            pass

    def refresh(self, *_):
        selected = {item.data(Qt.ItemDataRole.UserRole)["id"] for item in self.list.selectedItems()}
        existing = {str(item["id"]) for item in self.controller.config.get(self.mode, [])}
        search = self.search.text().casefold()
        self.list.clear()
        for dialog in self.controller.dialogs:
            if self.mode == "people" and dialog.get("kind") != "private":
                continue
            if self.mode == "chats" and dialog.get("kind") == "private":
                continue
            if search not in dialog.get("name", "").casefold():
                continue
            identifier = str(dialog["id"])
            suffix = tr(" — added") if identifier in existing else ""
            item = QListWidgetItem(dialog.get("name", tr("Unnamed chat")) + suffix)
            item.setData(Qt.ItemDataRole.UserRole, dict(dialog, id=identifier))
            if identifier in existing:
                item.setFlags(item.flags() & ~Qt.ItemFlag.ItemIsSelectable & ~Qt.ItemFlag.ItemIsEnabled)
            self.list.addItem(item)
            item.setSelected(identifier in selected and identifier not in existing)
        self.status.setText(tr("Connect Telegram first.") if self.controller.state != "connected" else
                            tr("If a chat is missing, open it in Telegram and refresh this list."))

    def add_selected(self):
        values = list(self.controller.config.get(self.mode, []))
        existing = {str(item["id"]) for item in values}
        for item in self.list.selectedItems():
            dialog = item.data(Qt.ItemDataRole.UserRole)
            if dialog["id"] not in existing:
                value = {"id": dialog["id"], "name": dialog.get("name") or dialog["id"]}
                if self.mode == "chats":
                    value["keywordsOnly"] = True
                values.append(value)
                existing.add(dialog["id"])
        self.controller.update_config({self.mode: values})
        self.accept()


class SettingsWindow(QMainWindow):
    def __init__(self, controller):
        super().__init__()
        self.controller = controller
        self._config_snapshot = None
        self._activity_total = None
        self._displayed_qr = None
        self._pickers = []
        self._simulation = None
        self._sample_edited = False
        self.resize(860, 760)
        central = QWidget()
        layout = QVBoxLayout(central)
        heading = QLabel("Telegram Focus")
        heading.setStyleSheet("font-size: 24px; font-weight: 600;")
        layout.addWidget(heading)
        self.version_label = paragraph("")
        layout.addWidget(self.version_label)
        form = QFormLayout()
        self.language = QComboBox()
        self.language.addItem("English", "en")
        self.language.addItem("Русский", "ru")
        form.addRow("Language", self.language)
        layout.addLayout(form)
        self.language.currentIndexChanged.connect(lambda: controller.set_language(self.language.currentData()))
        layout.addWidget(paragraph("TGFocus runs in the system tray by the clock. You can close this window and keep filtering."))
        self.error_row = QWidget()
        error_layout = QHBoxLayout(self.error_row)
        error_layout.setContentsMargins(8, 8, 8, 8)
        self.error_label = paragraph("")
        error_layout.addWidget(self.error_label, 1)
        clear_error = QPushButton("Hide")
        clear_error.clicked.connect(lambda: controller.clear_error())
        error_layout.addWidget(clear_error)
        self.error_row.setStyleSheet("background-color: #783e18; color: white; border-radius: 4px;")
        layout.addWidget(self.error_row)
        self.tabs = QTabWidget()
        self.pages = {}
        layout.addWidget(self.tabs, 1)
        self._overview()
        self._connection()
        self._rules()
        self._ai()
        self._guide()
        self.setCentralWidget(central)
        self._labels = StaticTexts(self)
        controller.language_changed.connect(self.retranslate)
        self.retranslate()
        controller.changed.connect(self.refresh)
        controller.activity_changed.connect(self.refresh_activity)
        controller.qr_changed.connect(self.render_qr)
        controller.simulation_received.connect(self.show_simulation)
        controller.startup_offer_requested.connect(lambda: QTimer.singleShot(0, self.offer_startup))
        self.refresh()

    def retranslate(self):
        self._labels.apply()
        self._activity_total = None
        self.setWindowTitle(tr("Telegram Focus — Windows v{0} (prerelease)", VERSION))
        self.version_label.setText(tr("Windows v{0} · prerelease", VERSION))
        if not self._sample_edited:
            with QSignalBlocker(self.test_text):
                self.test_text.setPlainText(tr("Can you call me? It’s urgent."))
        if self._simulation is not None:
            self.show_simulation(*self._simulation)
        if self.controller.qr_url:
            self._displayed_qr = None
            self.render_qr(self.controller.qr_url)

    def _page(self, key: str, title: str):
        content = QWidget()
        layout = QVBoxLayout(content)
        layout.setSpacing(14)
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setWidget(content)
        self.tabs.addTab(scroll, title)
        self.pages[key] = scroll
        return layout

    @staticmethod
    def _group(title, layout):
        group = QGroupBox(title)
        inner = QVBoxLayout(group)
        inner.setSpacing(8)
        layout.addWidget(group)
        return inner

    def _toggle(self, label, key, layout):
        checkbox = QCheckBox(label)
        checkbox.toggled.connect(lambda checked: self.controller.update_config({key: checked}))
        layout.addWidget(checkbox)
        return checkbox

    def _overview(self):
        layout = self._page("overview", "Overview")
        self.filter_status = paragraph("")
        self.filter_status.setStyleSheet("font-size: 20px; font-weight: 600;")
        layout.addWidget(self.filter_status)
        self.master = QCheckBox("Enable the filter")
        self.master.toggled.connect(self.controller.set_filter_enabled)
        layout.addWidget(self.master)
        self.connection_status = paragraph("")
        layout.addWidget(self.connection_status)
        startup = self._group("Start with Windows", layout)
        self.startup_checkbox = QCheckBox("Launch TGFocus when I sign in to Windows")
        self.startup_checkbox.toggled.connect(self.controller.set_startup_enabled)
        startup.addWidget(self.startup_checkbox)
        self.startup_status = paragraph("")
        startup.addWidget(self.startup_status)
        startup.addWidget(paragraph(
            "Off by default. At sign-in, TGFocus starts in the tray with your saved settings. Windows also "
            "has its own startup switch."))
        self.startup_settings = QPushButton("Open Windows startup settings")
        self.startup_settings.clicked.connect(lambda: QDesktopServices.openUrl(QUrl("ms-settings:startupapps")))
        startup.addWidget(self.startup_settings)
        self.startup_repair = QPushButton("Update the path to this copy of TGFocus")
        self.startup_repair.clicked.connect(lambda: self.controller.set_startup_enabled(True))
        startup.addWidget(self.startup_repair)
        startup_refresh = QPushButton("Refresh startup status")
        startup_refresh.clicked.connect(self.controller.refresh_startup)
        startup.addWidget(startup_refresh)
        auto = self._group("Automation (experimental)", layout)
        self.auto_focus = self._toggle("Follow Windows Do not disturb (WNF)",
                                       "windowsFocusAutomation", auto)
        self.focus_status = paragraph("")
        auto.addWidget(self.focus_status)
        auto.addWidget(paragraph(
            "With the main filter enabled, automatic mode delivers notifications only while Do not disturb "
            "is on. TGFocus reads the initial state, listens for Windows changes through WNF, and checks "
            "again before showing a priority notification."))
        auto.addWidget(paragraph(
            "WNF is an undocumented Windows interface and can change after a system update. Delivery pauses "
            "if its state is unknown. Windows Focus sessions are separate from Do not disturb. You can "
            "always switch to manual mode."))
        auto.addWidget(paragraph(
            "If Telegram also shows notifications, you may see duplicates. Allow TGFocus in Windows "
            "priority notifications and mute Telegram during Do not disturb. In manual mode, turn TGFocus "
            "off when leaving Do not disturb."))
        notifications = self._group("Windows notifications", layout)
        self.notification_status = paragraph("")
        notifications.addWidget(self.notification_status)
        settings = QPushButton("Open Windows notification settings")
        settings.clicked.connect(lambda: QDesktopServices.openUrl(QUrl("ms-settings:notifications")))
        notifications.addWidget(settings)
        repair = QPushButton("Repair TGFocus registration")
        repair.clicked.connect(self.controller.repair_notifications)
        notifications.addWidget(repair)
        test = QPushButton("Test Windows notification")
        test.clicked.connect(self.controller.test_notification)
        notifications.addWidget(test)
        notifications.addWidget(paragraph(
            "At launch, TGFocus creates its own Start menu shortcut. Turn off Do not disturb and send a "
            "test. Reopen Windows notification settings and allow banners for TGFocus. Under Set priority "
            "notifications → Add apps, add TGFocus and leave Telegram out. Turn Do not disturb back on and "
            "repeat the test."))
        history = self._group("Recent decisions (message text is private)", layout)
        history.addWidget(paragraph(
            "The log includes allowed and suppressed messages without storing their text. Muted chats do "
            "not produce banners or go to AI."))
        self.counters = paragraph("")
        history.addWidget(self.counters)
        self.activities = QListWidget()
        self.activities.setMinimumHeight(180)
        history.addWidget(self.activities)
        layout.addStretch()

    def _connection(self):
        layout = self._page("connection", "Connection")
        layout.addWidget(paragraph(
            "Get your own API ID and API Hash at my.telegram.org/apps. TGFocus uses a separate Telegram "
            "session. Windows protects your keys and session. Login codes and passwords are not saved. "
            "Leave both fields empty to reconnect with saved keys, or enter both to replace them."))
        form = QFormLayout()
        self.api_id = QLineEdit()
        self.api_id.setPlaceholderText("Numeric API ID")
        self.api_hash = secret_field("API Hash (32 characters)")
        form.addRow("API ID", self.api_id)
        form.addRow("API Hash", self.api_hash)
        layout.addLayout(form)
        row = QHBoxLayout()
        self.connect_button = QPushButton("Connect / reconnect")
        self.connect_button.clicked.connect(self.connect_telegram)
        row.addWidget(self.connect_button)
        get_keys = QPushButton("Get API ID and Hash")
        get_keys.clicked.connect(lambda: QDesktopServices.openUrl(QUrl("https://my.telegram.org/apps")))
        row.addWidget(get_keys)
        row.addStretch()
        layout.addLayout(row)
        self.auth_group = QGroupBox("Sign in")
        auth = QVBoxLayout(self.auth_group)
        self.auth_hint = paragraph("")
        auth.addWidget(self.auth_hint)
        qr_row = QHBoxLayout()
        self.qr_button = QPushButton("Sign in with QR / refresh QR")
        self.qr_button.clicked.connect(lambda: self.controller.auth("qr"))
        qr_row.addWidget(self.qr_button)
        self.cancel_auth = QPushButton("Use another sign-in method")
        self.cancel_auth.clicked.connect(lambda: self.controller.auth("cancelAuth"))
        qr_row.addWidget(self.cancel_auth)
        qr_row.addStretch()
        auth.addLayout(qr_row)
        self.qr_label = QLabel()
        self.qr_label.setAlignment(Qt.AlignmentFlag.AlignCenter)
        auth.addWidget(self.qr_label)
        self.phone_row = QWidget()
        phone_layout = QHBoxLayout(self.phone_row)
        phone_layout.setContentsMargins(0, 0, 0, 0)
        self.phone = QLineEdit()
        self.phone.setPlaceholderText("Phone number with country code, e.g. +1…")
        phone_layout.addWidget(self.phone)
        send_phone = QPushButton("Get code")
        send_phone.clicked.connect(lambda: self.controller.auth("phone", self.phone.text()))
        phone_layout.addWidget(send_phone)
        auth.addWidget(self.phone_row)
        self.code_row = QWidget()
        code_layout = QHBoxLayout(self.code_row)
        code_layout.setContentsMargins(0, 0, 0, 0)
        self.code = secret_field("Code from the delivery method Telegram selected")
        self.code.returnPressed.connect(lambda: self.send_auth_secret("code", self.code))
        code_layout.addWidget(self.code)
        send_code = QPushButton("Confirm code")
        send_code.clicked.connect(lambda: self.send_auth_secret("code", self.code))
        code_layout.addWidget(send_code)
        resend = QPushButton("Request another code")
        resend.clicked.connect(lambda: self.controller.auth("resend"))
        code_layout.addWidget(resend)
        auth.addWidget(self.code_row)
        self.password_row = QWidget()
        password_layout = QHBoxLayout(self.password_row)
        password_layout.setContentsMargins(0, 0, 0, 0)
        self.password = secret_field("Two-step verification password")
        self.password.returnPressed.connect(lambda: self.send_auth_secret("password", self.password))
        password_layout.addWidget(self.password)
        send_password = QPushButton("Sign in to Telegram")
        send_password.clicked.connect(lambda: self.send_auth_secret("password", self.password))
        password_layout.addWidget(send_password)
        auth.addWidget(self.password_row)
        layout.addWidget(self.auth_group)
        self.logged_in = paragraph("")
        layout.addWidget(self.logged_in)
        logout = QPushButton("Sign out and revoke session")
        logout.clicked.connect(self.confirm_logout)
        layout.addWidget(logout)
        if hasattr(self.controller, "test_notification"):
            test = QPushButton("Test Windows notification")
            test.clicked.connect(lambda: self.controller.test_notification())
            layout.addWidget(test)
        layout.addStretch()

    def _rules(self):
        layout = self._page("rules", "Rules")
        self.all_private = self._toggle("Allow all direct messages", "allPrivate", layout)
        self.allow_mentions = self._toggle("Notify me when I am mentioned in a group", "allowMentions", layout)
        self.allow_replies = self._toggle("Notify me about replies to my messages", "allowReplies", layout)
        layout.addWidget(paragraph(
            "Muted chats and topics always stay quiet. Telegram’s mute settings take precedence over "
            "priority contacts, mentions, exceptions and AI."))
        self.preview = self._toggle("Show message text in notifications", "showPreview", layout)
        self.sound = self._toggle("Play a sound for message notifications", "playSound", layout)
        keywords = self._group("Keywords used when AI is unavailable", layout)
        keywords.addWidget(paragraph(
            "Enter one word or phrase per line. Matches ignore case and treat Russian ё and е alike. "
            "“Urgent” does not match “nonurgent”. Add word forms separately."))
        self.keywords = QPlainTextEdit()
        self.keywords.setMaximumHeight(110)
        keywords.addWidget(self.keywords)
        save_words = QPushButton("Save keywords")
        save_words.clicked.connect(lambda: self.controller.update_config({"keywords": list(dict.fromkeys(
            word.strip() for word in self.keywords.toPlainText().splitlines() if word.strip()))}))
        keywords.addWidget(save_words)
        self.people = self._rules_list("Priority contacts whose direct messages always pass locally", "people", layout)
        self.chats = self._rules_list("Group and channel exceptions", "chats", layout)
        layout.addWidget(paragraph(
            "Select a chat’s checkbox to check message priority with keywords or AI. Clear it to allow all "
            "messages from that chat. Telegram’s chat and topic mute settings take precedence."))
        simulation = self._group("Test local rules", layout)
        row = QHBoxLayout()
        self.test_kind = QComboBox()
        for title, kind in [("Direct message", "private"), ("Group", "group"), ("Channel", "channel")]:
            self.test_kind.addItem(title, kind)
        row.addWidget(self.test_kind)
        self.test_chat = QLineEdit()
        self.test_chat.setPlaceholderText("Chat ID (optional)")
        row.addWidget(self.test_chat)
        self.test_sender = QLineEdit()
        self.test_sender.setPlaceholderText("Sender ID (optional)")
        row.addWidget(self.test_sender)
        simulation.addLayout(row)
        self.test_text = QPlainTextEdit()
        self.test_text.textChanged.connect(self._edited_sample)
        self.test_text.setMaximumHeight(80)
        simulation.addWidget(self.test_text)
        self.test_mentioned = QCheckBox("Mention of me")
        self.test_replied = QCheckBox("Reply to my message")
        row = QHBoxLayout()
        row.addWidget(self.test_mentioned)
        row.addWidget(self.test_replied)
        row.addStretch()
        simulation.addLayout(row)
        test = QPushButton("Test local rules on this message")
        test.clicked.connect(self.simulate)
        simulation.addWidget(test)
        self.simulation_result = paragraph("")
        simulation.addWidget(self.simulation_result)
        layout.addStretch()

    def _rules_list(self, title, key, parent_layout):
        group = self._group(title, parent_layout)
        widget = QListWidget()
        widget.setMaximumHeight(130)
        if key == "chats":
            widget.itemChanged.connect(self.chat_priority_changed)
        group.addWidget(widget)
        row = QHBoxLayout()
        add = QPushButton("Add from Telegram")
        add.clicked.connect(lambda: self.pick_dialog(key))
        row.addWidget(add)
        remove = QPushButton("Remove selected")
        remove.clicked.connect(lambda: self.remove_rule(key, widget))
        row.addWidget(remove)
        row.addStretch()
        group.addLayout(row)
        return widget

    def _ai(self):
        layout = self._page("ai", "AI filter")
        layout.addWidget(paragraph(
            "AI is off by default. When enabled, the first 4,000 characters of an eligible message are sent "
            "to OpenRouter and its model provider, or directly to DeepSeek. The text can contain personal "
            "information. History, attachments, names and IDs are not added. Exclude sensitive chats below "
            "first."))
        privacy = QPushButton("Privacy and provider policies")
        privacy.clicked.connect(lambda: QDesktopServices.openUrl(QUrl(
            f"https://github.com/MXLev/tgfocus/blob/windows-v{VERSION}/PRIVACY.md")))
        layout.addWidget(privacy)
        self.ai_enabled = self._toggle("Send eligible messages to AI", "aiEnabled", layout)
        form = QFormLayout()
        self.ai_provider = QComboBox()
        self.ai_provider.addItem("OpenRouter", "openrouter")
        self.ai_provider.addItem("DeepSeek", "deepseek")
        self.ai_provider.currentIndexChanged.connect(self.provider_changed)
        form.addRow("Provider", self.ai_provider)
        self.ai_model = QLineEdit()
        self.ai_model.editingFinished.connect(lambda: self.controller.update_config({"aiModel": self.ai_model.text().strip()}))
        form.addRow("Model ID", self.ai_model)
        self.ai_threshold = QComboBox()
        for title, value in [("Normal and above", "normal"), ("High and urgent", "high"), ("Urgent only", "urgent")]:
            self.ai_threshold.addItem(title, value)
        self.ai_threshold.currentIndexChanged.connect(lambda: self.controller.update_config(
            {"aiMinimumPriority": self.ai_threshold.currentData()}))
        form.addRow("Minimum priority", self.ai_threshold)
        self.ai_limit = QSpinBox()
        self.ai_limit.setRange(1, 300)
        self.ai_limit.editingFinished.connect(lambda: self.controller.update_config({"aiHourlyLimit": self.ai_limit.value()}))
        form.addRow("Requests per hour", self.ai_limit)
        layout.addLayout(form)
        layout.addWidget(paragraph(
            "openrouter/free picks an available free model. Rates and limits depend on the service. Paid "
            "models use your balance. DeepSeek may charge for API use even when its web chat is free."))
        self.ai_key = secret_field("API key for this provider")
        layout.addWidget(self.ai_key)
        row = QHBoxLayout()
        save_key = QPushButton("Save key")
        save_key.clicked.connect(self.save_ai_key)
        row.addWidget(save_key)
        remove_key = QPushButton("Delete key")
        remove_key.clicked.connect(lambda: self.controller.save_ai_key(""))
        row.addWidget(remove_key)
        get_key = QPushButton("Get a key")
        get_key.clicked.connect(self.open_key_page)
        row.addWidget(get_key)
        row.addStretch()
        layout.addLayout(row)
        self.ai_key_status = paragraph("")
        layout.addWidget(self.ai_key_status)
        layout.addWidget(paragraph("What counts as important to you? (Up to 2,000 characters)"))
        self.ai_instruction = QPlainTextEdit()
        self.ai_instruction.setMaximumHeight(90)
        layout.addWidget(self.ai_instruction)
        context_save = QPushButton("Save context")
        context_save.clicked.connect(lambda: self.controller.update_config(
            {"aiInstruction": self.ai_instruction.toPlainText()[:2000]}))
        layout.addWidget(context_save)
        self.ai_test = QPushButton("Test AI with a sample message")
        self.ai_test.clicked.connect(lambda: self.controller.test_ai())
        layout.addWidget(self.ai_test)
        self.ai_status = paragraph("")
        layout.addWidget(self.ai_status)
        self.ai_exclusions = self._rules_list("Never send to AI", "aiExcludedChats", layout)
        layout.addWidget(paragraph(
            "Excluded chats use local rules. Muted chats and topics never go to AI. Priority contacts and "
            "allowed mentions or replies pass locally. If AI fails or reaches its limit, TGFocus uses "
            "keywords and sends a silent notification when the connection fails. A request already sent "
            "cannot be recalled. Add priority contacts for emergency messages."))
        layout.addStretch()

    def _guide(self):
        layout = self._page("guide", "Setup guide")
        steps = [
            ("1. Start the app",
                "Extract the entire ZIP to a permanent folder and run TGFocus.exe. Keep the other files beside "
                "it. Python is included. Look for the tray icon near the clock or under the ^ arrow. Closing "
                "settings hides the window. Select Quit TGFocus in the tray to exit."),
            ("2. Connect Telegram",
                "Get your API ID and API Hash at my.telegram.org/apps and enter them under Connection. For QR "
                "sign-in, open Telegram on your phone → Settings → Devices → Link Desktop Device. Scan the "
                "code, confirm and enter your two-step verification password if requested. TGFocus does not "
                "save the code or password. Keep your keys and session private."),
            ("3. Set up your rules",
                "Add priority contacts, keywords and group or channel exceptions. Mentions and replies have "
                "separate switches. Telegram mute settings override exceptions. The rule test runs locally "
                "without AI and does not check Windows permissions."),
            ("4. Allow Windows notifications",
                "Open Windows Settings → System → Notifications. TGFocus creates its Start menu shortcut at "
                "launch. Turn off Do not disturb and select Test Windows notification in Overview. Reopen "
                "Windows settings and allow notifications and banners for TGFocus. Under Set priority "
                "notifications → Add apps, add TGFocus and leave Telegram out. Turn Do not disturb on and test "
                "again. If TGFocus is missing, select Repair TGFocus registration in Overview and reopen "
                "Windows settings. Administrator access is not required. Telegram manages its own notifications "
                "independently."),
            ("5. Choose how to control delivery",
                "By default, switch the filter on or off in the tray or Overview. For automatic mode, select "
                "Follow Windows Do not disturb (WNF) and enable the main filter. TGFocus reads the initial "
                "state, listens for Windows events and checks again before showing a banner. Delivery pauses if "
                "the state is unknown. WNF is an internal Windows interface and may change after an update. "
                "Reading it requires no administrator access or paid certificate. Test switching, schedules, "
                "wake from sleep and startup with Do not disturb already on. Check for duplicate banners. "
                "Windows Focus sessions have a separate status."),
            ("6. Set up AI (optional)",
                "Exclude sensitive chats first. Choose a provider, model and plan, save your key, enable AI and "
                "test with a sample message. Messages are sent to the external provider under its terms. Local "
                "rules take over if AI fails. AI and automation can be used independently."),
            ("7. Test with real messages",
                "The main filter is off on a new installation. Turn it on and ask someone to send a matching "
                "message. Check that a banner appears and opens Telegram. Try an ordinary message, a muted chat "
                "and the filter switched off. TGFocus cannot process new messages while offline, asleep or "
                "after quitting. This Windows build is a prerelease."),
            ("8. Set up automatic startup (optional)",
                "After the first connection, TGFocus offers to start when you sign in. The checkbox is clear by "
                "default. You can change this later under Overview → Start with Windows. Open Windows startup "
                "settings to check Windows’ own switch. At sign-in the app runs in the tray. If you move the "
                "folder, select Update the path to this copy of TGFocus. Clear the startup checkbox before "
                "deleting the app folder to remove its startup entry."),
        ]
        for title, text in steps:
            group = self._group(title, layout)
            group.addWidget(paragraph(text))
        layout.addStretch()

    def show_page(self, page: str):
        self.controller.refresh_startup()
        self.tabs.setCurrentWidget(self.pages.get(page, self.pages["overview"]))
        self.show()
        self.raise_()
        self.activateWindow()

    def offer_startup(self):
        controller = self.controller
        if controller._closing or not controller.startup or not controller.startup.available:
            return
        controller.refresh_startup()
        if controller.startup.registered:
            return
        dialog = QDialog(self)
        dialog.setWindowTitle(tr("Start TGFocus with Windows"))
        layout = QVBoxLayout(dialog)
        layout.addWidget(paragraph(tr("Start TGFocus in the tray with your saved settings when you sign in to Windows? You can change this later in Overview.")))
        checkbox = QCheckBox(tr("Start TGFocus at Windows sign-in"))
        checkbox.setChecked(False)
        layout.addWidget(checkbox)
        buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Ok | QDialogButtonBox.StandardButton.Cancel)
        buttons.button(QDialogButtonBox.StandardButton.Ok).setText(tr("Done"))
        buttons.button(QDialogButtonBox.StandardButton.Cancel).setText(tr("Not now"))
        buttons.accepted.connect(dialog.accept)
        buttons.rejected.connect(dialog.reject)
        layout.addWidget(buttons)
        if dialog.exec() == QDialog.DialogCode.Accepted and checkbox.isChecked():
            controller.set_startup_enabled(True)

    def closeEvent(self, event):
        event.ignore()
        self.hide()
        self.api_hash.clear()
        self.code.clear()
        self.password.clear()
        self.ai_key.clear()

    def showEvent(self, event):
        super().showEvent(event)
        self.refresh_activity()

    def connect_telegram(self):
        self.controller.connect_telegram(self.api_id.text().strip(), self.api_hash.text().strip())
        self.api_hash.clear()

    def send_auth_secret(self, command, field):
        value = field.text()
        field.clear()
        if value.strip():
            self.controller.auth(command, value)

    def confirm_logout(self):
        dialog = QMessageBox(QMessageBox.Icon.Question, tr("Sign out of Telegram Focus?"),
            tr("This will revoke this app’s session. Your regular Telegram app will keep working."),
            QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No,
            self)
        dialog.button(QMessageBox.StandardButton.Yes).setText(tr("Yes"))
        dialog.button(QMessageBox.StandardButton.No).setText(tr("No"))
        dialog.setDefaultButton(QMessageBox.StandardButton.No)
        if dialog.exec() == QMessageBox.StandardButton.Yes:
            self.controller.logout()

    def save_ai_key(self):
        value = self.ai_key.text().strip()
        self.ai_key.clear()
        if value:
            self.controller.save_ai_key(value)

    def provider_changed(self):
        provider = self.ai_provider.currentData()
        if not provider:
            return
        self.ai_key.clear()
        self.controller.update_config({"aiProvider": provider,
            "aiModel": "openrouter/free" if provider == "openrouter" else "deepseek-chat"})

    def open_key_page(self):
        url = "https://openrouter.ai/keys" if self.ai_provider.currentData() == "openrouter" else "https://platform.deepseek.com/api_keys"
        QDesktopServices.openUrl(QUrl(url))

    def pick_dialog(self, mode):
        picker = DialogPicker(self.controller, mode, self)
        self._pickers.append(picker)
        picker.finished.connect(lambda _result: self._pickers.remove(picker) if picker in self._pickers else None)
        picker.open()
        self.controller.load_dialogs()

    def remove_rule(self, key, widget):
        identifiers = {item.data(Qt.ItemDataRole.UserRole) for item in widget.selectedItems()}
        if identifiers:
            self.controller.update_config({key: [dict(item) for item in self.controller.config.get(key, [])
                                                 if str(item["id"]) not in identifiers]})

    def chat_priority_changed(self, item):
        identifier = item.data(Qt.ItemDataRole.UserRole)
        if identifier is None:
            return
        values = [dict(chat) for chat in self.controller.config.get("chats", [])]
        for chat in values:
            if str(chat["id"]) == identifier:
                chat["keywordsOnly"] = item.checkState() == Qt.CheckState.Checked
        self.controller.update_config({"chats": values})

    def simulate(self):
        self.controller.simulate({"kind": self.test_kind.currentData(), "text": self.test_text.toPlainText(),
            "chatId": self.test_chat.text().strip(), "senderId": self.test_sender.text().strip(),
            "mentioned": self.test_kind.currentData() == "group" and self.test_mentioned.isChecked(),
            "replyToMe": self.test_kind.currentData() == "group" and self.test_replied.isChecked()})

    def _edited_sample(self):
        self._sample_edited = True

    def show_simulation(self, allowed, reason):
        self._simulation = (allowed, reason)
        self.simulation_result.setText(tr("Allowed: {0}" if allowed else "Suppressed: {0}", reason))

    def render_qr(self, url):
        if url == self._displayed_qr:
            return
        self._displayed_qr = url
        self.qr_label.clear()
        if not url:
            return
        if not re.fullmatch(r"tg://login\?token=[A-Za-z0-9_-]{1,1024}", url):
            self.qr_label.setText(tr("Could not display the QR code. Refresh it and try again."))
            return
        try:
            import qrcode
            code = qrcode.QRCode(error_correction=qrcode.constants.ERROR_CORRECT_M, border=4)
            code.add_data(url)
            code.make(fit=True)
            matrix = code.get_matrix()
            scale, size = 5, len(matrix)
            image = QImage(size * scale, size * scale, QImage.Format.Format_RGB32)
            image.fill(QColor("white"))
            painter = QPainter(image)
            for y, line in enumerate(matrix):
                for x, filled in enumerate(line):
                    if filled:
                        painter.fillRect(x * scale, y * scale, scale, scale, QColor("black"))
            painter.end()
            self.qr_label.setPixmap(QPixmap.fromImage(image))
        except Exception:
            self.qr_label.setText(tr("Could not display the QR code. Sign in by phone or refresh the QR code."))

    def refresh(self, *_):
        controller = self.controller
        self.error_label.setText(shown(controller.error_text))
        with QSignalBlocker(self.language):
            self.language.setCurrentIndex(self.language.findData(ui_language.current))
        self.error_row.setVisible(bool(controller.error_text))
        self.filter_status.setText(shown(controller.filter_title))
        self.connection_status.setText(shown(controller.status_text) + (" · " + controller.account_name if controller.account_name else ""))
        self.focus_status.setText(shown(controller.focus_status))
        self.notification_status.setText(shown(controller.notification_status))
        startup = controller.startup
        with QSignalBlocker(self.startup_checkbox):
            self.startup_checkbox.setChecked(bool(startup and startup.registered))
        self.startup_checkbox.setEnabled(bool(startup and startup.available))
        self.startup_settings.setEnabled(bool(startup and startup.available))
        self.startup_status.setText(shown(startup.status_text) if startup else tr("Startup is disabled in test mode."))
        self.startup_repair.setVisible(bool(startup and startup.registered and not startup.current))
        self.ai_status.setText(shown(controller.ai_status))
        self.ai_key_status.setText(tr("Key saved for this provider") if controller.has_ai_key() else tr("No key saved"))
        self.ai_test.setEnabled(bool(controller.config.get("aiEnabled")) and controller.has_ai_key())
        self.auth_hint.setText(shown(controller.status_text))
        self.logged_in.setText(tr("Telegram connected: ") + controller.account_name if controller.state == "connected" else "")
        auth_states = {"phone", "code", "password", "qr", "qrExpired", "authUnsupported"}
        self.auth_group.setVisible(controller.state in auth_states)
        self.phone_row.setVisible(controller.state in {"phone", "authUnsupported"})
        self.code_row.setVisible(controller.state == "code")
        self.password_row.setVisible(controller.state == "password")
        self.qr_label.setVisible(controller.state == "qr")
        self.qr_button.setEnabled(controller.state != "password")
        self.connect_button.setEnabled(controller.state != "connecting")
        if controller.state != "qr":
            self.render_qr("")
        elif controller.qr_url:
            self.render_qr(controller.qr_url)
        if controller.state == "connected":
            self.password.clear()
            self.code.clear()
        config = controller.config
        if config is not self._config_snapshot:
            previous = self._config_snapshot or {}
            self._config_snapshot = config
            for checkbox, key in [(self.master, "enabled"), (self.auto_focus, "windowsFocusAutomation"),
                (self.all_private, "allPrivate"), (self.allow_mentions, "allowMentions"),
                (self.allow_replies, "allowReplies"), (self.preview, "showPreview"),
                (self.sound, "playSound"), (self.ai_enabled, "aiEnabled")]:
                with QSignalBlocker(checkbox):
                    checkbox.setChecked(bool(config.get(key, False)))
            # Keep unsaved edits when unrelated settings or connection state change.
            if previous.get("keywords") != config.get("keywords"):
                self.keywords.setPlainText("\n".join(config.get("keywords", [])))
            if previous.get("aiModel") != config.get("aiModel"):
                self.ai_model.setText(config.get("aiModel", "openrouter/free"))
            if previous.get("aiInstruction") != config.get("aiInstruction"):
                self.ai_instruction.setPlainText(config.get("aiInstruction", ""))
            with QSignalBlocker(self.ai_provider):
                self.ai_provider.setCurrentIndex(max(0, self.ai_provider.findData(config.get("aiProvider", "openrouter"))))
            with QSignalBlocker(self.ai_threshold):
                self.ai_threshold.setCurrentIndex(max(0, self.ai_threshold.findData(config.get("aiMinimumPriority", "high"))))
            with QSignalBlocker(self.ai_limit):
                self.ai_limit.setValue(int(config.get("aiHourlyLimit", 30)))
            for widget, key in [(self.people, "people"), (self.chats, "chats"), (self.ai_exclusions, "aiExcludedChats")]:
                selected = {item.data(Qt.ItemDataRole.UserRole) for item in widget.selectedItems()}
                with QSignalBlocker(widget):
                    widget.clear()
                    for value in config.get(key, []):
                        item = QListWidgetItem(value.get("name", tr("Unnamed chat")) + " · " + str(value["id"]))
                        item.setData(Qt.ItemDataRole.UserRole, str(value["id"]))
                        if key == "chats":
                            item.setFlags(item.flags() | Qt.ItemFlag.ItemIsUserCheckable)
                            item.setCheckState(Qt.CheckState.Checked if value.get("keywordsOnly", True) else Qt.CheckState.Unchecked)
                        widget.addItem(item)
                        item.setSelected(str(value["id"]) in selected)
        self.refresh_activity()

    def refresh_activity(self):
        if not self.isVisible():
            return
        controller = self.controller
        total = controller.passed + controller.suppressed
        if total == self._activity_total:
            return
        self.counters.setText(tr("Allowed by rules: {0} · Suppressed: {1}", controller.passed, controller.suppressed))
        if self._activity_total == total - 1 and controller.activities:
            self.activities.insertItem(0, self.activity_text(controller.activities[0]))
            if self.activities.count() > len(controller.activities):
                self.activities.takeItem(self.activities.count() - 1)
        else:
            self.activities.clear()
            for item in controller.activities:
                self.activities.addItem(self.activity_text(item))
        self._activity_total = total

    @staticmethod
    def activity_text(item):
        return ("✓ " if item["allowed"] else "— ") + shown(item["title"]) + " · " + shown(item["reason"])
