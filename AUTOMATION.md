# Follow macOS Focus with Shortcuts

[Русский](AUTOMATION.ru.md)

TGFocus can deliver notifications while a macOS Focus is active using one shortcut you create on your Mac. Manual control is the default. The shortcut works with the ad-hoc build and uses Apple’s Shortcuts app. Windows has a separate [Do not disturb option](WINDOWS.md).

## Create the shortcut

1. In Shortcuts, create a shortcut named **TGFocus State**.
2. Add **Get Current Focus**. Add **If**, choose Current Focus, and select the condition **has any value**.
3. In the If branch, add **Text** with the value `ON`. In Otherwise, add **Text** with the value `OFF`. Use uppercase English letters without quotation marks, regardless of your interface language.
4. After **End If**, add **Stop and Output**. Choose **If Result** as the output.
5. Run the shortcut manually and grant any requested permission. Verify that its output follows Focus through `OFF → ON → OFF`.

## Connect it to TGFocus

In **Overview**, select **Follow Focus using Shortcuts** and enable the main filter. If you used a different shortcut name, enter its exact name. Select **Check now**. In System Settings → Focus → your Focus → Apps, allow notifications from **Telegram Focus** and keep regular Telegram muted. Send a test notification with Focus on.

The default check interval is 30 seconds, with 15 and 60 seconds also available. Changes take effect at the next check. Until then, leaving Focus can produce duplicate banners. Turning off the main filter immediately pauses both delivery and polling. An empty result, an error or a shortcut taking longer than 10 seconds pauses delivery. After sleep, TGFocus checks again.

Any active Focus can enable delivery. Configure the allowed apps in each Focus where you want TGFocus banners. To return to manual control, turn off **Follow Focus using Shortcuts**.
