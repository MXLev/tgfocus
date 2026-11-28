# Optional AI priority filter

[Русский](AI.ru.md)

TGFocus uses local rules by default. To let a model assess priority, use the **AI filter** tab on Windows or macOS. AI and automatic delivery are independent settings.

1. Add sensitive conversations to **Never send to AI** first. You can choose people, groups and channels from your last 500 Telegram chats. Exclusions still follow your local rules.
2. Choose OpenRouter or DeepSeek, enter your own API key and select **Save key**. Each provider has a separate key. Windows uses the current user’s DPAPI and macOS uses Keychain.
3. Choose a model and check pricing. OpenRouter’s `openrouter/free` selects an available free model. A paid model uses your balance. Direct DeepSeek uses `deepseek-chat` by default and has its own API pricing.
4. Choose a minimum priority and hourly limit. The defaults are **High and urgent** and 30 requests per hour. You can supply up to 2,000 characters describing what you consider important.
5. Enable sending eligible messages to AI. The AI test sends a fictional message about a server outage and counts toward your limit. The sample tester in **Rules** always runs locally.

## Which messages go to the provider?

TGFocus checks the first 4,000 characters of an eligible message or caption. It sends that text and your priority instructions to OpenRouter and its model provider, or directly to DeepSeek. The message may contain personal information. TGFocus does not add sender names, chat IDs, attachments or history. An already sent request cannot be recalled. OpenRouter is asked to use routes with `data_collection: deny`. Review the provider’s own retention policy. [Privacy policy and provider links](PRIVACY.md)

Telegram mute settings take precedence. If a chat or topic is muted, or its settings cannot be checked, the message stays quiet. Priority contacts, allowed direct messages, allowed mentions and replies, and chats set to allow all messages are handled locally. AI replaces the keyword check for the remaining eligible direct messages and explicitly selected chats.

## Limits and failures

TGFocus accepts four priorities from the provider, from low to urgent. At most two requests run at a time and there is no queue of messages. When a slot or key is unavailable, a limit is reached, or the reply is unsupported, local keyword rules apply. A timeout or provider failure also triggers a silent **AI connection unavailable** notification. Opening it takes you to AI settings. TGFocus waits at least 30 seconds before another attempt and limits repeated outage warnings.

A message already being classified will not produce a stale banner after a relevant rule change or pause. The decision log omits message text. The operating system may keep delivered previews in Notification Center. For people whose messages must pass regardless of an AI decision, use **Priority contacts**.
