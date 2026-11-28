# TGFocus on Windows

[Русский](WINDOWS.ru.md)

TGFocus is a portable tray app for Windows 11 x64. Closing settings hides the window. Use the icon near the clock, sometimes under the **^** arrow, to reopen it or select **Quit TGFocus**.

## Install and connect

1. Get the x64 ZIP and its SHA-256 checksum from the [release page](https://github.com/MXLev/tgfocus/releases/tag/windows-v0.1.1). Extract the entire folder to a permanent location such as `%LOCALAPPDATA%\Programs\TGFocus`. Start `TGFocus.exe` with its `_internal` and `helper` folders beside it. The package includes Python and Qt. The published v0.1.1 has a Russian interface. In builds with the language picker, use **Language** at the top of settings to switch between English and Русский.
2. Enter your API ID and API Hash from my.telegram.org/apps under **Connection**. To scan a QR code, open Telegram on your phone → Settings → Devices → Link Desktop Device. Alternatively, sign in by phone. Leave the API fields blank to reconnect with saved credentials.
3. Choose contacts, keywords, groups and channels under **Rules**. Try the local rule tester. Enable the main filter when ready. Telegram’s chat and topic mute settings take priority. A suppressed entry in the decision log does not produce a banner.

## Notifications and Do not disturb

TGFocus registers its own Start menu shortcut so Windows recognizes it as a notification sender. Portable apps do not have an installer entry in Installed apps.

1. Turn off Do not disturb. In **Overview → Windows notifications**, select **Test Windows notification**.
2. Reopen Windows Settings → System → Notifications. Find TGFocus and enable notifications and banners. If it is missing, select **Repair TGFocus registration** in Overview, send another test and reopen Windows settings.
3. Under **Set priority notifications → Add apps**, add TGFocus. Leave regular Telegram muted during Do not disturb. Turn Do not disturb on and repeat the test. The in-app status distinguishes a disabled permission from a registration or delivery error.
4. To automate delivery, select **Follow Windows Do not disturb (WNF)** and enable the main filter. TGFocus listens for changes and checks the state before showing a priority banner. Delivery pauses when the state is unknown. WNF is undocumented and can change with Windows updates. In manual mode, switch TGFocus off when leaving Do not disturb to avoid duplicates.

AI and startup are both optional. Choose **Start with Windows** to start in the tray at sign-in. The initial offer is unchecked. Windows can independently disable startup under Settings → Apps → Startup. If you move the app, select **Update the path to this copy of TGFocus**. For provider setup, see the [AI guide](AI.md).

## Updates, local files and removal

Quit from the tray and extract the new version into a separate folder. Rules, the language choice, DPAPI-protected credentials and the runtime lock are in `%LOCALAPPDATA%\TGFocus`. If the app reports damaged rules, quit, back up `rules.json`, and restore a valid copy or move the damaged file aside. Restart to load your restored rules or start with defaults.

To remove TGFocus, sign out or revoke the session in Telegram → Settings → Devices if you no longer want it connected. Revoke AI keys with their providers if appropriate. Turn off startup in Overview, quit from the tray, and delete the portable app folder. To remove your local rules and credentials as well, delete the app’s own data folder.

TGFocus uses its own shortcut in the current user’s Start menu (`shell:Programs`) and, when enabled, the user’s Startup folder (`shell:startup`). Check the target before removing a leftover TGFocus.lnk. Its notification sender is `MXLev.TGFocus.Windows`, registered under `HKCU\Software\Classes\AppUserModelId\MXLev.TGFocus.Windows`. Windows also maintains its own notification and startup settings. [Detailed removal steps in Russian](WINDOWS-UNINSTALL.ru.md)

Windows builds currently have no trusted publisher signature. See the release’s checksum, Defender report and provenance for the downloaded package. SmartScreen and browser download checks make their own assessments. [Code signing policy](CODE_SIGNING_POLICY.md)
