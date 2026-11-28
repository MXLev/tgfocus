"""Pure local rule engine. No Telegram/network/storage dependencies."""
from localization import msg
import re
import unicodedata
from dataclasses import dataclass


def normalize(value):
    return unicodedata.normalize("NFKC", str(value)).casefold().replace("ё", "е")


def keyword_match(text, keywords):
    text = normalize(text)
    for keyword in keywords:
        keyword = normalize(keyword).strip()
        if not keyword:
            continue
        # Match complete words/phrases, not 'срочно' inside 'несрочно'.
        pattern = r"(?<!\w)" + r"\s+".join(re.escape(p) for p in keyword.split()) + r"(?!\w)"
        if re.search(pattern, text):
            return keyword
    return None


@dataclass(frozen=True)
class Decision:
    allowed: bool
    reason: str


def decide(message, config):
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
    chat_id, sender_id = str(message.get("chatId", "")), str(message.get("senderId", ""))
    match = keyword_match(message.get("text", ""), config.get("keywords", []))
    if kind == "private":
        if sender_id in {str(x["id"]) for x in config.get("people", [])}:
            return Decision(True, msg("Priority contact"))
        if config.get("allPrivate", False):
            return Decision(True, msg("Direct messages allowed"))
        if match:
            return Decision(True, msg("Keyword: {0}", match))
        return Decision(False, msg("Direct message without a matching keyword"))
    if kind == "group" and config.get("allowMentions", True) and message.get("mentioned", False):
        return Decision(True, msg("You were mentioned"))
    if kind == "group" and config.get("allowReplies", config.get("allowMentions", True)) and message.get("replyToMe", False):
        return Decision(True, msg("Reply to your message"))
    for chat in config.get("chats", []):
        if str(chat["id"]) == chat_id:
            if not chat.get("keywordsOnly", True):
                return Decision(True, msg("Chat on the exceptions list"))
            if match:
                return Decision(True, msg("Chat exception and keyword: {0}", match))
            return Decision(False, msg("This chat requires a matching keyword"))
    return Decision(False, msg("Group or channel outside your TGFocus rules"))
