# Install Telegram Focus on a Mac

[Русский](INSTALL.ru.md)

Use an Apple Silicon Mac (M1 or newer) running macOS 14 or later. The DMG includes Python and the Telegram worker.

1. If TGFocus is running, quit it from the menu bar before updating.
2. Open TGFocus-unsigned-arm64.dmg. Drag **Telegram Focus** to **Applications**. Eject the disk image and launch the app from Applications.
3. This build has an ad-hoc signature and no Apple notarization. If macOS blocks a build you intentionally downloaded from MXLev/tgfocus, open System Settings → Privacy & Security → Open Anyway to allow that app.
4. Select the paper plane in the menu bar → **Open settings…**. Builds with language selection start in English. To switch to Russian, choose **Language → Русский** in the sidebar.
5. In **Connection**, enter your own API ID and API Hash from [my.telegram.org/apps](https://my.telegram.org/apps). Choose QR sign-in or phone sign-in. Add your contacts and keywords under **Rules**.
6. In System Settings → Notifications → Telegram Focus, allow notifications. In System Settings → Focus → your Focus → Apps, allow Telegram Focus and keep the regular Telegram app muted. Turn on the main filter in **Overview** and send a test notification.

Manual control is the default. Turn the filter off before leaving Focus to avoid duplicates. For automatic switching, follow **Setup guide → Set up the shortcut once** inside the app. The shortcut returns ON or OFF. TGFocus pauses delivery when it cannot read the status. Chats and topics muted in Telegram stay quiet.

AI is optional and off by default. Exclude private chats before enabling a provider in **AI filter**. The app’s **Setup guide** explains both options in the selected language.

Updating the app preserves your rules in `~/Library/Application Support/TelegramFocus` and your credentials in Keychain. [Downloads and release notes](https://github.com/MXLev/tgfocus/releases)
