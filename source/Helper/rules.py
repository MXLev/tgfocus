"""Pure local rule engine. No Telegram/network/storage dependencies."""
from dataclasses import dataclass
from functools import cached_property
from itertools import chain
import re
import unicodedata

from localization import msg


def normalize(value):
    return unicodedata.normalize("NFKC", str(value)).casefold().replace("ё", "е")


_WORD = re.compile(r"\w+")


class KeywordMatcher:
    """Only test phrases whose required word occurs in the message."""
    def __init__(self, keywords):
        self.by_word = {}
        self.symbols = []
        for rank, value in enumerate(keywords):
            keyword = normalize(value).strip()
            if not keyword:
                continue
            words = _WORD.findall(keyword)
            anchor = max(words, key=len) if words else None
            pattern = None
            if keyword != anchor:
                literal = r"\s+".join(re.escape(part) for part in keyword.split())
                pattern = re.compile(r"(?<!\w)" + literal + r"(?!\w)")
            bucket = self.symbols if anchor is None else self.by_word.setdefault(anchor, [])
            bucket.append((rank, keyword, pattern))

    def match(self, value):
        if not (self.by_word or self.symbols):
            return None
        text = normalize(value)
        # Within a matching literal, each run of word characters is necessarily
        # a whole word under the same Unicode boundaries as the original regex.
        # Punctuation-only rules have no word to index and are always considered.
        anchors = self.by_word.keys() & (word[0] for word in _WORD.finditer(text)) if self.by_word else ()
        if not anchors and not self.symbols:
            return None
        best = None
        for bucket in chain((self.symbols,), (self.by_word[word] for word in anchors)):
            for entry in bucket:
                rank, keyword, pattern = entry
                if best is not None and rank >= best[0]:
                    break  # Each bucket is already in configuration order.
                if pattern is None or pattern.search(text):
                    if rank == 0:
                        return keyword
                    best = entry
                    break
        return best[1] if best is not None else None


def keyword_match(text, keywords):
    return KeywordMatcher(keywords).match(text)


@dataclass(frozen=True, slots=True)
class Decision:
    allowed: bool
    reason: str


class Rules:
    """Indexes are built on first use and belong to one configuration snapshot."""
    def __init__(self, config):
        self.config = config

    @cached_property
    def people(self):
        return {str(person["id"]) for person in self.config.get("people", [])}

    @cached_property
    def chats(self):
        first = {}
        for chat in self.config.get("chats", []):
            first.setdefault(str(chat["id"]), chat)
        return first

    @cached_property
    def ai_chats(self):
        return {str(chat["id"]) for chat in self.config.get("chats", []) if chat.get("keywordsOnly", True)}

    @cached_property
    def ai_exclusions(self):
        return {str(chat["id"]) for chat in self.config.get("aiExcludedChats", [])}

    @cached_property
    def keywords(self):
        return KeywordMatcher(self.config.get("keywords", []))

    def decide(self, message):
        config = self.config
        if not config.get("enabled", True):
            return Decision(False, msg("Filter paused"))
        if message.get("outgoing", False):
            return Decision(False, msg("Outgoing message"))
        if message.get("service", False):
            return Decision(False, msg("Service message"))
        if message.get("stale", False):
            return Decision(False, msg("Old message received after reconnecting"))
        if message.get("muteUnknown", False):
            return Decision(False, msg("Could not check this chat’s Telegram notification settings"))
        if message.get("muted", False):
            return Decision(False, msg("Notifications are muted in Telegram"))
        kind = message.get("kind", "private")
        if kind == "private":
            if str(message.get("senderId", "")) in self.people:
                return Decision(True, msg("Priority contact"))
            if config.get("allPrivate", False):
                return Decision(True, msg("Direct messages allowed"))
            match = self.keywords.match(message.get("text", ""))
            if match:
                return Decision(True, msg("Keyword: {0}", match))
            return Decision(False, msg("Direct message without a matching keyword"))
        if kind == "group" and config.get("allowMentions", True) and message.get("mentioned", False):
            return Decision(True, msg("You were mentioned"))
        if kind == "group" and config.get("allowReplies", config.get("allowMentions", True)) and message.get("replyToMe", False):
            return Decision(True, msg("Reply to your message"))
        chat = self.chats.get(str(message.get("chatId", "")))
        if chat is None:
            return Decision(False, msg("Group or channel outside your TGFocus rules"))
        if not chat.get("keywordsOnly", True):
            return Decision(True, msg("Chat on the exceptions list"))
        match = self.keywords.match(message.get("text", ""))
        if match:
            return Decision(True, msg("Chat exception and keyword: {0}", match))
        return Decision(False, msg("This chat requires a matching keyword"))


def decide(message, config):
    return Rules(config).decide(message)
