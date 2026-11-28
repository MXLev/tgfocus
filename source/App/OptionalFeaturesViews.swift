import AppKit
import SwiftUI

struct AutomationSettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Panel(title: localized("Filter control"), icon: "hand.tap") {
            Toggle(localized("Follow Focus using Shortcuts"), isOn: $model.config.shortcutAutomation)
                .onChange(of: model.config.shortcutAutomation) { model.saveConfig() }
            Text(model.automationStatus).font(.callout)
            if model.config.shortcutAutomation {
                TextField(localized("Shortcut name"), text: $model.config.shortcutName)
                    .textFieldStyle(.roundedBorder).onSubmit { model.saveConfig() }
                Picker(localized("Check every"), selection: $model.config.shortcutInterval) {
                    Text(localized("15 seconds")).tag(15)
                    Text(localized("30 seconds")).tag(30)
                    Text(localized("60 seconds")).tag(60)
                }.onChange(of: model.config.shortcutInterval) { model.saveConfig() }
                HStack {
                    Button(localized("Check now")) { model.saveConfig(); model.checkShortcut() }
                        .disabled(!model.config.enabled)
                    if let date = model.shortcutLastCheck {
                        Text(localized("Last checked: {0}", date.formatted(date: .omitted, time: .standard)))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(localized("Create the shortcut once using the instructions below, then enable the main filter. Focus now controls delivery. An unknown state or a shortcut error pauses delivery. The shortcut runs only while the main filter is enabled."))
                    .font(.caption).foregroundStyle(.secondary)
                Text(localized("Changes take effect at the next check. After you leave Focus, Telegram may show duplicate banners until then. A shortcut run can take up to 10 seconds."))
                    .font(.caption).foregroundStyle(.orange)
                ShortcutGuideContent()
            } else {
                Text(localized("Switch the filter on or off above or from the menu bar. Turn it off before leaving Focus to avoid duplicate Telegram notifications."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button(localized("Open setup guide →")) { model.selectedPage = "guide" }.buttonStyle(.link)
        }.onDisappear { model.saveConfig() }
    }
}

struct ShortcutGuideContent: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(localized("Set up the shortcut once")).font(.headline)
            Text(localized("1. Open Apple’s Shortcuts app and create a shortcut named TGFocus State. If you choose another name, enter that exact name in TGFocus."))
            Text(localized("2. Add Get Current Focus. Add an If action and set the condition to “has any value” for Current Focus."))
            Text(localized("3. In the If branch, add a Text action containing ON. In Otherwise, add a Text action containing OFF. Use uppercase English letters without quotation marks."))
            Text(localized("4. After End If, add Stop and Output. Set its output to the If Result variable."))
            Text(localized("5. Run the shortcut and grant the requested access. Check that it returns ON with Focus on and OFF with Focus off. The shortcut only reads Focus. Leave out any Set Focus action."))
            Text(localized("6. In TGFocus, select Follow Focus using Shortcuts and enable the main filter. Select Check now. Test both states, including launching TGFocus with Focus already on."))
            Button(localized("Open Shortcuts")) {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
            }
            Text(localized("This shortcut works without Apple Developer membership, Xcode or Full Disk Access. Allow Telegram Focus in the selected Focus’s list of apps to receive its notifications."))
        }.font(.caption).foregroundStyle(.secondary)
    }
}

struct AISettingsView: View {
    @EnvironmentObject var model: AppModel
    @ViewState<String> private var key = ""
    @ViewState<Bool> private var showExclusions = false
    var body: some View {
        PageTitle(title: localized("AI filter"), subtitle: localized("Optionally use AI to assess priority in place of keywords. Off by default."))
        Panel(title: localized("Sending messages to a provider"), icon: "sparkles") {
            Text(localized("When enabled, eligible text goes to OpenRouter and its selected model provider, or directly to DeepSeek. Each service sets its own retention policy. Add any sensitive chats to the exclusion list before enabling AI."))
                .font(.callout).foregroundStyle(.secondary)
            Toggle(localized("Send messages to AI to assess priority"), isOn: $model.config.aiEnabled)
                .onChange(of: model.config.aiEnabled) {
                    model.aiStatus = model.config.aiEnabled ? AppText("Waiting for a test or eligible message") : AppText("AI is off")
                    model.saveConfig()
                }
            Text(localized("Only the first 4,000 characters of the message or caption are sent. Names, chat IDs, history and attachments are not added. The text itself can contain personal information. You cannot recall an already sent request."))
                .font(.caption).foregroundStyle(.secondary)
        }
        Panel(title: localized("Provider and API key"), icon: "key") {
            Picker(localized("Provider"), selection: $model.config.aiProvider) {
                Text("OpenRouter").tag("openrouter")
                Text("DeepSeek").tag("deepseek")
            }.onChange(of: model.config.aiProvider) {
                key = ""
                model.config.aiModel = model.config.aiProvider == "openrouter" ? "openrouter/free" : "deepseek-chat"
                model.aiStatus = AppText("Provider changed")
                model.saveConfig()
            }
            TextField(localized("Model ID"), text: $model.config.aiModel).textFieldStyle(.roundedBorder)
                .onSubmit { model.saveConfig() }
            Text(model.config.aiProvider == "openrouter" ?
                 localized("openrouter/free picks an available free model. Availability, limits and account requirements are set by OpenRouter. Other model IDs are supported. Paid models use your balance. TGFocus requests routing without data collection and falls back to local rules if no provider is available.") :
                 localized("deepseek-chat uses the DeepSeek API. Check pricing and your balance. API charges are separate from the free web chat."))
                .font(.caption).foregroundStyle(.secondary)
            Link(localized("Get API key"), destination: URL(string: model.config.aiProvider == "openrouter" ?
                "https://openrouter.ai/keys" : "https://platform.deepseek.com/api_keys")!)
            SecureField(localized("New API key"), text: $key).textFieldStyle(.roundedBorder)
            HStack {
                Button(localized("Save key")) { model.saveAIKey(key); key = "" }
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Text(model.aiKeyProviders.contains(model.config.aiProvider) ? localized("Key saved in Keychain") : localized("No key saved"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(localized("Delete key"), role: .destructive) { model.saveAIKey(""); key = "" }
                    .disabled(!model.aiKeyProviders.contains(model.config.aiProvider))
            }
            Button(localized("Test with a sample message")) {
                model.saveConfig()
                model.aiStatus = AppText("Checking with a sample message…")
                model.send(["command": "testAI"])
            }.disabled(!model.helperReady || !model.config.aiEnabled || !model.aiKeyProviders.contains(model.config.aiProvider))
            Text(model.aiStatus.text).font(.caption).foregroundStyle(.secondary)
        }
        Panel(title: localized("Priority settings"), icon: "slider.horizontal.3") {
            Picker(localized("Notify me about"), selection: $model.config.aiMinimumPriority) {
                Text(localized("Normal, high and urgent priorities")).tag("normal")
                Text(localized("High and urgent priorities")).tag("high")
                Text(localized("Urgent priority only")).tag("urgent")
            }.onChange(of: model.config.aiMinimumPriority) { model.saveConfig() }
            Text(localized("Additional context about what matters to you (up to 2,000 characters)")).font(.caption)
            TextEditor(text: $model.config.aiInstruction).frame(height: 80)
                .onChange(of: model.config.aiInstruction) {
                    model.config.aiInstruction = String(model.config.aiInstruction.prefix(2000))
                    model.saveConfig()
                }
            Stepper(localized("Up to {0} requests per hour", model.config.aiHourlyLimit), value: $model.config.aiHourlyLimit, in: 1...300)
                .onChange(of: model.config.aiHourlyLimit) { model.saveConfig() }
            Text(localized("AI replaces keywords in ordinary direct messages and in group or channel exceptions that require a priority check. Priority contacts, all allowed direct messages, and enabled mentions and replies pass locally. Other groups and channels never go to AI."))
                .font(.caption).foregroundStyle(.secondary)
            Text(localized("When an error or limit occurs, the key is missing or a response is unsupported, TGFocus uses local keywords. Up to two requests run at once without a queue. AI can make mistakes and delay notifications. Add priority contacts for emergency communication."))
                .font(.caption).foregroundStyle(.secondary)
        }
        Panel(title: localized("Never send to AI"), icon: "hand.raised") {
            Text(localized("Messages from these chats use only local rules, including when a priority check is enabled. Chats and topics muted in Telegram are also excluded from AI."))
                .font(.callout).foregroundStyle(.secondary)
            Button(localized("Add a chat or contact"), systemImage: "plus") {
                showExclusions = true
                model.loadDialogs()
            }
            ForEach(model.config.aiExcludedChats) { chat in
                HStack {
                    Text(chat.name)
                    Spacer()
                    Button {
                        model.config.aiExcludedChats.removeAll { $0.id == chat.id }
                        model.saveConfig()
                    } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
        }
        .sheet(isPresented: $showExclusions) { DialogPicker(mode: "aiExcluded") }
        .onDisappear { key = ""; model.saveConfig() }
    }
}
