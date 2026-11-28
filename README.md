# TGFocus

**English** · [Русский](README.ru.md)

TGFocus runs in the Windows system tray or the macOS menu bar and shows notifications for the Telegram messages you choose. Allow priority contacts, keywords, mentions or replies while keeping the regular Telegram app quiet. Rules run locally by default.

**Interface language.** Builds from the current source open in English. Select **Language → Русский** at the top of the Windows settings window or in the sidebar on Mac. You can switch back to English in the same place. The choice takes effect immediately and is saved for the next launch. Your keywords, chat names and message text keep their original language.

## Downloads

| Platform | Download | Installation |
| --- | --- | --- |
| Windows 11 x64 | [Windows v0.1.1 ZIP](https://github.com/MXLev/tgfocus/releases/download/windows-v0.1.1/TGFocus-Windows-v0.1.1-x64.zip) · [Release and SHA-256](https://github.com/MXLev/tgfocus/releases/tag/windows-v0.1.1) | Extract the entire folder and run TGFocus.exe. Keep it together with the _internal and helper folders. |
| macOS 14+ on Apple Silicon | [macOS v1.5.0 DMG](https://github.com/MXLev/tgfocus/releases/download/v1.5.0/TGFocus-unsigned-arm64.dmg) · [Release and SHA-256](https://github.com/MXLev/tgfocus/releases/tag/v1.5.0) | Drag Telegram Focus to Applications, eject the DMG and open the installed app. |

These prereleases have a Russian interface. The language picker is available in builds made after these tags. The linked packages passed automated checks. Manual desktop testing of those packages is still pending. The previous [Windows v0.1.0](https://github.com/MXLev/tgfocus/releases/tag/windows-v0.1.0) and [macOS v1.4.0](https://github.com/MXLev/tgfocus/releases/tag/v1.4.0) downloads are also available.

The packages include Python. Windows builds currently have no trusted publisher signature. macOS builds are ad-hoc signed and have no Apple notarization. See the release pages for checksums and the [code signing policy](CODE_SIGNING_POLICY.md) for details.

## First launch

1. Open settings from the tray or menu bar. Get your own **API ID** and **API Hash** from [Telegram](https://my.telegram.org/apps) and enter them under **Connection**. To sign in with QR, open Telegram on your phone → Settings → Devices → Link Desktop Device. Phone sign-in and two-step verification are also supported.
2. Under **Rules**, add priority contacts, keywords and any group or channel exceptions. Mentions and replies have independent switches. You can try a sample in the local rule tester without signing in. Chats and forum topics muted in Telegram always stay quiet.
3. Allow notifications from TGFocus and send a test. Enable the main filter in **Overview** when you are ready. Closing settings leaves it running. The recent decisions log shows why a message passed or was suppressed without retaining its text.

**Windows.** In Settings → System → Notifications, allow notifications and banners for TGFocus. For delivery during Do not disturb, add TGFocus under Set priority notifications → Add apps and leave regular Telegram muted. If TGFocus is missing, select **Repair TGFocus registration** in Overview, send a test with Do not disturb off, and reopen Windows settings. Automatic mode can follow Do not disturb through WNF, an undocumented Windows interface. **Start with Windows** is optional. [Detailed Windows guide in Russian](WINDOWS.ru.md)

**macOS.** Under System Settings → Focus → your Focus → Apps, allow notifications from Telegram Focus and mute regular Telegram. Turn the main filter on when entering Focus and off before leaving it to avoid duplicate banners. For automatic control, the app’s **Setup guide** walks through creating a shortcut that returns ON or OFF. Choose a check interval of 15, 30 or 60 seconds. Delivery pauses when the shortcut cannot read Focus. [Installation guide](INSTALL.md) · [Shortcut guide in Russian](AUTOMATION.ru.md)

## Optional AI and privacy

Local filtering works without a provider account. If you opt in to AI, choose OpenRouter or DeepSeek, supply your own key, choose a model and set your priority threshold and request limit. Add sensitive chats to **Never send to AI** before enabling it.

For an eligible message the provider receives up to 4,000 characters of text and the importance criteria you supplied. The text may itself identify someone. TGFocus does not add chat names, IDs, history or attachments. Excluded and muted chats do not go to AI. On a provider failure, TGFocus falls back to local rules and shows a silent warning. Prices and limits depend on the provider. [Privacy policy](PRIVACY.md) · [AI guide in Russian](AI.ru.md)

TGFocus has no service for storing your messages and collects no telemetry. It does not send messages, mark chats as read or download attachments. Login credentials and session data are protected by the current user’s Windows DPAPI or macOS Keychain. Login codes and two-step verification passwords are not saved.

The computer must be awake, TGFocus running and Telegram reachable to filter new messages. Calls, secret chats and voice transcription are unsupported.

## Updates and removal

Quit TGFocus before replacing it. On Windows, extract the new version into a separate folder. If startup is enabled, open Overview and update the path to the new copy. Settings and user data are stored in `%LOCALAPPDATA%\TGFocus`. The Windows guide lists its Start menu shortcut, notification registration and optional startup entry. [Windows removal guide in Russian](WINDOWS-UNINSTALL.ru.md)

On Mac, replace the app in Applications. Rules and the language preference are kept in `~/Library/Application Support/TelegramFocus`. Secrets are in Keychain.

If the app reports unreadable rules, quit and back up `rules.json` in the data folder. Restore valid JSON or move the damaged file aside, then restart. With no rules file, the filter starts off with default rules. Credentials are stored separately. Download updates from [GitHub Releases](https://github.com/MXLev/tgfocus/releases).

## Build and contribute

On Windows x64 run `py -3.13 source/Windows/build.py`. On an Apple Silicon Mac with Python 3.13 and Xcode Command Line Tools run `python3.13 source/build.py`. Building a DMG also requires GNU coreutils. See [Contributing](CONTRIBUTING.md) for tests, build instructions and release checks.

TGFocus uses Telethon, PySide6 on Windows, SwiftUI on macOS and PyInstaller for packaging. Third-party license notices are bundled. MXLev maintains the project with assistance from OpenAI Codex. TGFocus is independent of Telegram. [MIT license](LICENSE) · [Report a bug](https://github.com/MXLev/tgfocus/issues) · [Security policy](SECURITY.md)
