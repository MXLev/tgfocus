"""Retranslate a Qt form in place, without rebuilding it or touching input values."""
from functools import partial

from PySide6.QtCore import QSignalBlocker
from PySide6.QtWidgets import QAbstractButton, QComboBox, QGroupBox, QLabel, QLineEdit, QPlainTextEdit, QTabWidget

from ui_language import russian_strings, tr


class StaticTexts:
    def __init__(self, form):
        # Capture authored labels exactly once, before the form receives any
        # account data. Never inspect input contents, list items or later text.
        self.bindings = []
        self.add(form, form.setWindowTitle, form.windowTitle())
        for kind, getter, setter in [
            (QLabel, "text", "setText"), (QAbstractButton, "text", "setText"),
            (QGroupBox, "title", "setTitle"), (QLineEdit, "placeholderText", "setPlaceholderText"),
            (QPlainTextEdit, "placeholderText", "setPlaceholderText"),
        ]:
            for widget in form.findChildren(kind):
                self.add(widget, getattr(widget, setter), getattr(widget, getter)())
        for tabs in form.findChildren(QTabWidget):
            for index in range(tabs.count()):
                self.add(tabs, partial(tabs.setTabText, index), tabs.tabText(index))
        for combo in form.findChildren(QComboBox):
            for index in range(combo.count()):
                self.add(combo, partial(combo.setItemText, index), combo.itemText(index))

    def add(self, widget, setter, key):
        if key in russian_strings():
            self.bindings.append((widget, setter, key))

    def apply(self):
        for widget, setter, key in self.bindings:
            with QSignalBlocker(widget):
                setter(tr(key))
