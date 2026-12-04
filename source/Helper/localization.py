"""Translate only application-authored copy. Message text and names are literal arguments."""
import json
from functools import lru_cache
from pathlib import Path


@lru_cache(maxsize=1)
def russian_strings():
    return json.loads(Path(__file__).with_name("ru.json").read_text(encoding="utf-8"))


class Message(str):
    """English text is also the plain-string fallback in the worker protocol."""
    __slots__ = ("russian",)

    def __new__(cls, english, russian):
        value = super().__new__(cls, english)
        value.russian = russian
        return value

    def __getnewargs__(self):
        return str(self), self.russian


def msg(template, *args):
    translated = russian_strings().get(template, template)
    if args:
        return Message(template.format(*args), translated.format(*(render(arg, "ru") for arg in args)))
    return Message(template, translated)


def render(value, language):
    return value.russian if language == "ru" and isinstance(value, Message) else str(value)


def localized_fields(fields):
    """Only marked, app-generated fields have translations in an IPC event."""
    return {key: value.russian for key, value in fields.items() if isinstance(value, Message)}


def restore_fields(event):
    localized = event.get("localizations")
    if not isinstance(localized, dict) or not isinstance(localized.get("ru"), dict):
        return event
    result = event.copy()
    for key, translation in localized["ru"].items():
        if isinstance(event.get(key), str) and isinstance(translation, str):
            result[key] = Message(event[key], translation)
    return result
