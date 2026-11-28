import AppKit
import SwiftUI

// Alias avoids the SDK 27 State macro when building with Command Line Tools.
typealias ViewState<Value> = SwiftUI.State<Value>

private let accent = Color(red: 0.20, green: 0.50, blue: 0.93)

struct Panel<Content: View>: View {
    var title: String
    var icon: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: icon).font(.headline)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(.background, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.06)))
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    var pages: [(String, String, String)] { [("overview", localized("Overview"), "slider.horizontal.3"),
                 ("rules", localized("Rules"), "line.3.horizontal.decrease.circle"),
                 ("ai", localized("AI filter"), "sparkles"),
                 ("connection", localized("Connection"), "link"),
                 ("guide", localized("Setup guide"), "questionmark.circle")] }
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "paperplane.fill").font(.system(size: 23)).foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Telegram").font(.system(size: 15, weight: .bold))
                        Text("FOCUS").font(.system(size: 11, weight: .semibold, design: .rounded)).tracking(3).foregroundStyle(.secondary)
                    }
                }.padding(.bottom, 30).padding(.leading, 8)
                ForEach(pages, id: \.0) { page in
                    Button {
                        model.selectedPage = page.0
                    } label: {
                        Label(page.1, systemImage: page.2)
                            .font(.system(size: 13, weight: model.selectedPage == page.0 ? .semibold : .regular))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 12)
                            .foregroundStyle(model.selectedPage == page.0 ? accent : .primary)
                            .background(model.selectedPage == page.0 ? accent.opacity(0.11) : .clear,
                                        in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                }
                Spacer()
                Picker(localized("Language"), selection: Binding(get: { model.language }, set: model.setLanguage)) {
                    Text(verbatim: "English").tag(AppLanguage.english)
                    Text(verbatim: "Русский").tag(AppLanguage.russian)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Circle().fill(model.statusColor).frame(width: 7, height: 7)
                        Text(model.connected ? (model.accountName.isEmpty ? localized("Telegram connected") : model.accountName) : localized("Not connected"))
                            .font(.system(size: 11, weight: .medium)).lineLimit(1)
                    }
                    Text(model.config.aiEnabled ? localized("AI filter uses an external provider") : localized("Rules run on this Mac"))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(localized("Version {0} · Apple Silicon", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"))
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }.padding(10)
            }
            .padding(.horizontal, 16).padding(.top, 34).padding(.bottom, 14)
            .frame(width: 200)
            .background(.regularMaterial)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if !model.errorText.isEmpty {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(model.errorText.text).font(.callout).textSelection(.enabled)
                            Spacer()
                            Button { model.errorText = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                        }.padding(14).background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    }
                    switch model.selectedPage {
                    case "rules": RulesView()
                    case "ai": AISettingsView()
                    case "connection": ConnectionView()
                    case "guide": GuideView()
                    default: OverviewView()
                    }
                }.padding(30).frame(maxWidth: 1000, alignment: .leading).frame(maxWidth: .infinity)
            }.background(Color(nsColor: .windowBackgroundColor).opacity(0.65))
        }
        .frame(minWidth: 960, minHeight: 680)
        .environment(\.locale, Locale(identifier: model.language.rawValue))
        .tint(accent)
        .onChange(of: model.selectedPage) { model.simulationAllowed = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshNotificationStatus() }
        }
        .confirmationDialog(localized("Sign out of Telegram Focus?"), isPresented: $model.showLogoutConfirmation, titleVisibility: .visible) {
            Button(localized("Sign out and revoke session"), role: .destructive) { model.logout() }
            Button(localized("Cancel"), role: .cancel) {}
        } message: {
            Text(localized("Your regular Telegram app will keep working. You’ll need to sign in to TGFocus again."))
        }
    }
}

struct PageTitle: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 29, weight: .bold, design: .rounded))
            Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct OverviewView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        PageTitle(title: localized("Your notification filter"), subtitle: localized("Choose which Telegram messages reach you."))
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 15) {
                Label(model.filterTitle.uppercased(),
                      systemImage: model.effectiveFilterEnabled ? "checkmark.shield.fill" : "pause.circle.fill")
                    .font(.system(size: 11, weight: .bold)).tracking(1.2)
                Text(model.effectiveFilterEnabled ? localized("Listening for priority messages") : localized("Notifications paused"))
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                Text(model.effectiveFilterEnabled ? localized("Messages that match your rules can reach you.") : localized("Telegram Focus is currently quiet."))
                    .font(.system(size: 13)).opacity(0.85)
                if !model.connected {
                    Button(localized("Connect Telegram →")) { model.selectedPage = "connection" }
                        .buttonStyle(.bordered).tint(.white)
                } else {
                    HStack(spacing: 7) {
                        Circle().fill(.white).frame(width: 6, height: 6)
                        Text(model.statusText.text).font(.caption)
                    }
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                Toggle(localized("Enable the filter"), isOn: model.filterBinding).labelsHidden().toggleStyle(.switch)
                    .controlSize(.large).tint(.white.opacity(0.4))
                Text(model.config.enabled ? localized("Main filter on") : localized("Main filter off")).font(.caption)
            }
        }
        .padding(25).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: model.effectiveFilterEnabled ? [accent, Color(red: 0.27, green: 0.34, blue: 0.75)] : [.gray, .gray.opacity(0.8)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20))

        HStack(spacing: 14) {
            StatTile(number: "\(model.passed)", label: localized("Allowed"), icon: "bell.badge", color: .green)
            StatTile(number: "\(model.suppressed)", label: localized("Suppressed"), icon: "bell.slash", color: .secondary)
            StatTile(number: "\(model.config.people.count)", label: localized("Priority contacts added"), icon: "person.crop.circle.badge.checkmark", color: accent)
        }
        if !model.startupNotice.isEmpty {
            Panel(title: localized("After the update"), icon: "info.circle") {
                Text(model.startupNotice.text).font(.callout)
                Button(localized("Got it")) { model.startupNotice = "" }
            }
        }
        AutomationSettingsView()
        if !model.notificationsAllowed {
            Panel(title: localized("Enable notifications"), icon: "bell") {
                HStack {
                    Text(localized("Allow Telegram Focus to show banners in macOS.")).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(localized("Allow")) { model.requestNotifications() }.buttonStyle(.borderedProminent)
                }
            }
        }
        Panel(title: localized("Recent decisions"), icon: "clock.arrow.circlepath") {
            if model.activities.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray").font(.system(size: 28)).foregroundStyle(.tertiary)
                    Text(localized("Decisions about new messages will appear here"))
                        .font(.callout).foregroundStyle(.secondary)
                    Text(localized("Message text is excluded. The log clears when you quit."))
                        .font(.caption).foregroundStyle(.tertiary)
                }.frame(maxWidth: .infinity).padding(.vertical, 20)
            } else {
                ForEach(model.activities.prefix(12)) { item in
                    HStack(spacing: 12) {
                        Image(systemName: item.allowed ? "bell.fill" : "bell.slash")
                            .foregroundStyle(item.allowed ? Color.green : .secondary).frame(width: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title.text).font(.system(size: 13, weight: .medium))
                            Text(item.reason.text).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(item.date, style: .time).font(.caption).foregroundStyle(.tertiary)
                        Button { model.openTelegram(item.url) } label: { Image(systemName: "arrow.up.right") }
                            .buttonStyle(.borderless).help(localized("Open in Telegram"))
                    }
                    if item.id != model.activities.prefix(12).last?.id { Divider() }
                }
                Button(localized("Clear log")) { model.activities = []; model.passed = 0; model.suppressed = 0 }
                    .buttonStyle(.link).font(.caption)
            }
        }
        Text(localized("Filtering runs while TGFocus is open and your Mac is awake. Control it manually or enable automation with Shortcuts. See Setup guide for notification permissions."))
            .font(.caption).foregroundStyle(.secondary)
    }
}

struct StatTile: View {
    let number: String
    let label: String
    let icon: String
    let color: Color
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 20)).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 3) {
                Text(number).font(.system(size: 24, weight: .semibold, design: .rounded))
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.padding(18).frame(maxWidth: .infinity)
            .background(.background, in: RoundedRectangle(cornerRadius: 15))
    }
}

struct RulesView: View {
    @EnvironmentObject var model: AppModel
    @ViewState<String> private var newKeyword = ""
    @ViewState<String?> private var picker: String?
    @ViewState<String?> private var sampleDraft = nil
    private var testText: String { sampleDraft ?? localized("Can you call me? It’s urgent.") }
    @ViewState<String> private var testKind = "private"
    @ViewState<String> private var testChat = ""
    @ViewState<String> private var testPerson = ""
    @ViewState<Bool> private var testMentioned = false
    @ViewState<Bool> private var testReplied = false
    var body: some View {
        PageTitle(title: localized("Your rules"), subtitle: localized("Changes save automatically and apply to Telegram Focus notifications."))
        Panel(title: localized("Direct messages"), icon: "bubble.left.and.bubble.right") {
            Toggle(localized("Allow all direct messages"), isOn: $model.config.allPrivate)
                .onChange(of: model.config.allPrivate) { model.saveConfig() }
            Text(model.config.allPrivate ? localized("All direct messages are allowed. Groups and channels still follow your rules.") : localized("Direct messages pass if they come from a priority contact or contain a keyword."))
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack {
                Text(localized("Priority contacts")).font(.system(size: 13, weight: .medium))
                Spacer()
                Button(localized("Add from Telegram"), systemImage: "plus") { picker = "people"; model.loadDialogs() }
            }
            if model.config.people.isEmpty {
                Text(localized("No contacts yet. All direct messages from people added here pass, including photos, voice messages and stickers."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(model.config.people) { person in
                HStack {
                    Label(person.name, systemImage: "person.crop.circle")
                    Spacer()
                    Text(localized("Always allow direct messages")).font(.caption).foregroundStyle(.secondary)
                    Button { model.config.people.removeAll { $0.id == person.id }; model.saveConfig() } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
            }
        }
        Panel(title: localized("Keywords"), icon: "text.magnifyingglass") {
            Text(localized("One match is enough. Matching ignores case and treats Russian ё and е alike. “Urgent” does not match “nonurgent”. Add other word forms separately."))
                .font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(model.config.keywords, id: \.self) { word in
                    HStack(spacing: 6) {
                        Text(word).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        Button { model.config.keywords.removeAll { $0 == word }; model.saveConfig() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                    }.padding(.horizontal, 10).padding(.vertical, 8).background(accent.opacity(0.09), in: Capsule())
                }
            }
            HStack {
                TextField(localized("New word or phrase"), text: $newKeyword).textFieldStyle(.roundedBorder).onSubmit(addKeyword)
                Button(localized("Add"), action: addKeyword).disabled(newKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        Panel(title: localized("Groups and channels"), icon: "person.3") {
            HStack {
                Text(localized("Messages from groups and channels are muted by default. Add an exception to allow a chat.")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(localized("Exception"), systemImage: "plus") { picker = "chats"; model.loadDialogs() }
            }
            Toggle(localized("Notify me when I am mentioned in a group"), isOn: $model.config.allowMentions)
                .onChange(of: model.config.allowMentions) { model.saveConfig() }
            Toggle(localized("Notify me about replies to my messages in groups"), isOn: $model.config.allowReplies)
                .onChange(of: model.config.allowReplies) { model.saveConfig() }
            Text(localized("Enabled mentions and replies pass without keywords. When disabled, the message can still match other rules for its chat."))
                .font(.caption).foregroundStyle(.secondary)
            ForEach($model.config.chats) { $chat in
                VStack(spacing: 8) {
                    HStack {
                        Text(chat.name).font(.system(size: 13, weight: .medium))
                        Spacer()
                        Button { model.config.chats.removeAll { $0.id == chat.id }; model.saveConfig() } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                    Toggle(model.config.aiEnabled ? localized("Check priority using AI or local keywords") : localized("Require keywords"), isOn: $chat.keywordsOnly)
                        .font(.caption).onChange(of: chat.keywordsOnly) { model.saveConfig() }
                    Divider()
                }
            }
        }
        Panel(title: localized("Try a rule"), icon: "play.circle") {
            Text(localized("This test runs your local rules. It does not use AI, Focus or the actual chat’s mute settings."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Picker(localized("Chat type"), selection: $testKind) {
                    Text(localized("Direct message")).tag("private")
                    Text(localized("Group")).tag("group")
                    Text(localized("Channel")).tag("channel")
                }.frame(width: 210)
                if testKind == "private" {
                    Picker(localized("From"), selection: $testPerson) {
                        Text(localized("Other contact")).tag("")
                        ForEach(model.config.people) { Text($0.name).tag($0.id) }
                    }
                } else {
                    Picker(localized("Chat"), selection: $testChat) {
                        Text(localized("Other chat")).tag("")
                        ForEach(model.config.chats) { Text($0.name).tag($0.id) }
                    }
                }
            }
            TextField(localized("Message text"), text: Binding(get: { testText }, set: { sampleDraft = $0 }), axis: .vertical).lineLimit(2...4).textFieldStyle(.roundedBorder)
            if testKind == "group" {
                Toggle(localized("Mention of me"), isOn: $testMentioned).font(.caption)
                Toggle(localized("Reply to my message"), isOn: $testReplied).font(.caption)
            }
            HStack {
                Button(localized("Test")) { model.simulate(text: testText, kind: testKind, chatId: testChat, senderId: testPerson, mentioned: testKind == "group" && testMentioned, replyToMe: testKind == "group" && testReplied) }
                    .buttonStyle(.borderedProminent).disabled(!model.helperReady)
                if let allowed = model.simulationAllowed {
                    Label(allowed ? localized("Would allow") : localized("Would suppress"), systemImage: allowed ? "checkmark.circle.fill" : "bell.slash.fill")
                        .foregroundStyle(allowed ? Color.green : .secondary)
                    Text(model.simulationReason.text).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: testText) { model.simulationAllowed = nil }
        .onChange(of: testKind) { model.simulationAllowed = nil }
        .onChange(of: testChat) { model.simulationAllowed = nil }
        .onChange(of: testPerson) { model.simulationAllowed = nil }
        .onChange(of: testMentioned) { model.simulationAllowed = nil }
        .onChange(of: testReplied) { model.simulationAllowed = nil }
        Panel(title: localized("Notification appearance"), icon: "bell.badge") {
            Toggle(localized("Show message text"), isOn: $model.config.showPreview)
                .onChange(of: model.config.showPreview) { model.saveConfig() }
            Toggle(localized("Notification sound"), isOn: $model.config.playSound)
                .onChange(of: model.config.playSound) { model.saveConfig() }
        }
        .sheet(item: Binding(get: { picker.map { PickerMode(id: $0) } }, set: { picker = $0?.id })) { mode in
            DialogPicker(mode: mode.id)
        }
    }
    func addKeyword() {
        let word = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !word.isEmpty else { return }
        if !model.config.keywords.contains(word) { model.config.keywords.append(word); model.saveConfig() }
        newKeyword = ""
    }
}

struct PickerMode: Identifiable { var id: String }

struct DialogPicker: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    let mode: String
    @ViewState<String> private var search = ""
    var choices: [Dialog] {
        model.dialogs.filter { (mode == "aiExcluded" || (mode == "people" ? $0.kind == "private" : $0.kind != "private")) &&
            (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(mode == "aiExcluded" ? localized("Exclude from AI") : mode == "people" ? localized("Priority contact") : localized("Chat exception")).font(.title2.bold())
                Spacer()
                Button(localized("Done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField(localized("Search your last 500 chats"), text: $search).textFieldStyle(.roundedBorder)
            if model.loadingDialogs {
                ProgressView(localized("Loading chats…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !model.connected {
                Text(localized("Connect Telegram under Connection first."))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(choices) { dialog in
                    let added = mode == "aiExcluded" ? model.config.aiExcludedChats.contains { $0.id == dialog.id } : mode == "people" ? model.config.people.contains { $0.id == dialog.id } : model.config.chats.contains { $0.id == dialog.id }
                    HStack {
                        Image(systemName: dialog.kind == "private" ? "person.crop.circle" : dialog.kind == "group" ? "person.3" : "megaphone")
                            .foregroundStyle(accent).frame(width: 28)
                        Text(dialog.name)
                        Spacer()
                        Button(added ? localized("Added") : localized("Add")) {
                            if mode == "aiExcluded" { model.config.aiExcludedChats.append(Person(id: dialog.id, name: dialog.name)) }
                            else if mode == "people" { model.config.people.append(Person(id: dialog.id, name: dialog.name)) }
                            else { model.config.chats.append(ChatRule(id: dialog.id, name: dialog.name)) }
                            model.saveConfig()
                        }.disabled(added)
                    }.padding(.vertical, 4)
                }.listStyle(.inset)
                if choices.isEmpty { Text(localized("No matching chats.")).foregroundStyle(.secondary) }
            }
            if model.connected { Button(localized("Refresh list")) { model.loadDialogs() }.disabled(model.loadingDialogs) }
        }.padding(24).frame(width: 560, height: 450)
    }
}

struct ConnectionView: View {
    @EnvironmentObject var model: AppModel
    @ViewState<String> private var phone = ""
    @ViewState<String> private var code = ""
    @ViewState<String> private var password = ""
    var body: some View {
        PageTitle(title: localized("Connection"), subtitle: localized("TGFocus uses a separate Telegram session to check new messages against your rules."))
        Panel(title: localized("Telegram account"), icon: "paperplane") {
            HStack {
                Circle().fill(model.statusColor).frame(width: 8, height: 8)
                Text(model.statusText.text).font(.callout)
                if model.busy { ProgressView().controlSize(.small) }
                Spacer()
            }
            if model.connected {
                Text(model.accountName).font(.title3.bold())
                Text(localized("Your sign-in is saved in Keychain. TGFocus will reconnect the next time it starts."))
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(localized("Refresh chats")) { model.loadDialogs() }.disabled(model.loadingDialogs)
                    Spacer()
                    Button(localized("Sign out"), role: .destructive) { model.showLogoutConfirmation = true }.disabled(model.busy)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(localized("1. Get your application credentials")).font(.system(size: 14, weight: .semibold))
                    Text(localized("Open my.telegram.org → API development tools. Create a Desktop app with a name such as Personal Focus and a unique short name in Latin letters. Leave “Telegram” out of the app name. Copy the API ID and API Hash here."))
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    Link(localized("Open my.telegram.org ↗"), destination: URL(string: "https://my.telegram.org/apps")!)
                }
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("API ID").font(.caption).foregroundStyle(.secondary)
                        TextField(localized("e.g. 12345678"), text: $model.credentials.apiId).textFieldStyle(.roundedBorder)
                    }.frame(width: 190)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("API Hash").font(.caption).foregroundStyle(.secondary)
                        SecureField(localized("32 characters"), text: $model.credentials.apiHash).textFieldStyle(.roundedBorder)
                    }
                }.disabled(model.busy || model.authStep)
                if model.authStep {
                    Divider()
                    Text(localized("2. Sign in to Telegram")).font(.system(size: 14, weight: .semibold))
                    switch model.state {
                    case "phone":
                        Button { model.authAction("qr") } label: {
                            Label(localized("Sign in with a QR code"), systemImage: "qrcode")
                        }.buttonStyle(.borderedProminent).disabled(model.busy)
                        Text(localized("Or use your phone number")).font(.caption).foregroundStyle(.secondary)
                        HStack {
                            TextField(localized("Phone number, e.g. +1…"), text: $phone).textFieldStyle(.roundedBorder)
                                .onSubmit { model.auth(command: "phone", value: phone) }
                            Button(localized("Get code")) { model.auth(command: "phone", value: phone) }
                                .buttonStyle(.borderedProminent).disabled(model.busy || phone.isEmpty)
                        }
                    case "code":
                        Label(localized("Delivery method: {0}", model.deliveryMethod), systemImage: "envelope")
                            .font(.callout).foregroundStyle(.secondary)
                        HStack {
                            SecureField(localized("Login code"), text: $code).textFieldStyle(.roundedBorder)
                                .onSubmit { model.auth(command: "code", value: code); code = "" }
                            Button(localized("Sign in to Telegram")) { model.auth(command: "code", value: code); code = "" }
                                .buttonStyle(.borderedProminent).disabled(model.busy || code.isEmpty)
                        }
                        HStack {
                            Button(localized("No code? Sign in with QR")) { code = ""; model.authAction("qr") }
                                .disabled(model.busy)
                            if model.canResend {
                                TimelineView(.periodic(from: .now, by: 1)) { context in
                                    let remaining = max(0, Int(ceil(model.resendAt.timeIntervalSince(context.date))))
                                    Button(remaining > 0 ? localized("Retry in {0} seconds", remaining) : localized("Resend code")) { model.authAction("resend") }
                                        .disabled(model.busy || remaining > 0)
                                }
                            }
                        }
                    case "qr":
                        HStack(alignment: .center, spacing: 24) {
                            if let image = model.qrImage {
                                Image(nsImage: image).interpolation(.none).resizable().scaledToFit()
                                    .frame(width: 200, height: 200).padding(18).background(.white, in: RoundedRectangle(cornerRadius: 14))
                                    .accessibilityLabel(localized("QR code to sign in to Telegram Focus"))
                            } else {
                                ProgressView(localized("Preparing QR code…")).frame(width: 236, height: 236)
                            }
                            VStack(alignment: .leading, spacing: 12) {
                                Text(localized("Open Telegram on your phone")).font(.headline)
                                Text(localized("Go to Settings → Devices → Link Desktop Device. Point the camera at this QR code and confirm."))
                                    .font(.callout).foregroundStyle(.secondary)
                                TimelineView(.periodic(from: .now, by: 1)) { context in
                                    Text(localized("QR code expires in {0} seconds", max(0, Int(ceil(model.qrExpiresAt.timeIntervalSince(context.date))))))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    case "qrExpired":
                        Button(localized("Refresh QR"), systemImage: "arrow.clockwise") { model.authAction("qr") }
                            .buttonStyle(.borderedProminent).disabled(model.busy)
                    case "authUnsupported":
                        Button(localized("Sign in with QR"), systemImage: "qrcode") { model.authAction("qr") }
                            .buttonStyle(.borderedProminent).disabled(model.busy)
                    case "password":
                        HStack {
                            SecureField(localized("Two-step verification password"), text: $password).textFieldStyle(.roundedBorder)
                                .onSubmit { model.auth(command: "password", value: password); password = "" }
                            Button(localized("Continue")) { model.auth(command: "password", value: password); password = "" }
                                .buttonStyle(.borderedProminent).disabled(model.busy || password.isEmpty)
                        }
                    default: EmptyView()
                    }
                    Button(localized("Choose another sign-in method")) { code = ""; password = ""; model.authAction("cancelAuth") }
                        .buttonStyle(.link).disabled(model.busy)
                } else {
                    Button(model.credentials.session.isEmpty ? localized("Connect") : localized("Reconnect")) { model.connect() }
                        .buttonStyle(.borderedProminent).disabled(model.busy || !model.helperReady)
                }
            }
            Text(localized("Your login code and password are not saved. Your API credentials and session are stored in this Mac’s Keychain."))
                .font(.caption).foregroundStyle(.secondary)
        }
        Panel(title: localized("macOS notifications"), icon: "bell") {
            HStack {
                Label(model.notificationStatus.text, systemImage: model.notificationsAllowed ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(model.notificationsAllowed ? Color.green : .orange)
                Spacer()
                Button(localized("Test notification")) { model.requestNotifications(test: true) }
            }
            Button(localized("Open notification settings")) { model.openSettings("com.apple.Notifications-Settings.extension") }.buttonStyle(.link)
        }
        Panel(title: localized("Telegram worker"), icon: "network") {
            HStack {
                Label(model.helperReady ? localized("Running") : localized("Stopped"), systemImage: model.helperReady ? "checkmark.circle" : "xmark.circle")
                Spacer()
                if !model.helperReady {
                    Button(localized("Restart worker")) { model.startHelper() }
                }
            }
            Text(localized("TGFocus connects directly to Telegram. Rules run locally by default. When AI is enabled, eligible text goes to the selected provider. You can exclude chats from AI. TGFocus does not send chat messages or mark them as read."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct GuideView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        PageTitle(title: localized("First-time setup"), subtitle: localized("Follow these steps to get started. Python is bundled. Shortcuts and AI are optional."))
        Panel(title: localized("1. Install and open the app"), icon: "square.and.arrow.down") {
            Text(localized("Open the downloaded DMG, drag Telegram Focus to Applications, eject the disk image and launch the app from Applications."))
                .font(.callout).foregroundStyle(.secondary)
            Text(localized("If macOS blocks the first launch, go to System Settings → Privacy & Security → Open Anyway. Do this only for a build you chose to download from MXLev/tgfocus. Leave macOS security enabled."))
                .font(.callout).foregroundStyle(.secondary)
            Text(localized("In the menu bar, select the paper plane → Open settings. TGFocus runs in the menu bar without a Dock icon."))
                .font(.callout).foregroundStyle(.secondary)
        }
        Panel(title: localized("2. Connect your Telegram account"), icon: "link") {
            Text(localized("Sign in at my.telegram.org/apps and get your API ID and API Hash under API development tools. You can reuse existing credentials. For a new app, choose Desktop, a name such as Personal Focus and a unique short name in Latin letters."))
                .font(.callout).foregroundStyle(.secondary)
            Link(localized("Get API ID and API Hash"), destination: URL(string: "https://my.telegram.org/apps")!)
            Text(localized("Enter both values under Connection and select Connect, then Sign in with QR. On your phone, open Telegram → Settings → Devices → Link Desktop Device. Scan and confirm. Enter your two-step verification password if requested. You can also sign in using a phone number and a code."))
                .font(.callout).foregroundStyle(.secondary)
            Text(localized("Keep your keys, login code, password and session private. Once connected, your account status appears in the app."))
                .font(.caption).foregroundStyle(.secondary)
            Button(localized("Go to Connection →")) { model.selectedPage = "connection" }.buttonStyle(.link)
        }
        Panel(title: localized("3. Choose what matters to you"), icon: "line.3.horizontal.decrease.circle") {
            Text(localized("Under Rules, add priority contacts and keywords. All direct messages from priority contacts pass. Other direct messages need a keyword unless you allow all direct messages."))
                .font(.callout).foregroundStyle(.secondary)
            Text(localized("Add exceptions for the groups and channels you want to hear from. Mentions and replies have separate switches. Chats and forum topics muted in Telegram stay quiet even when a keyword matches."))
                .font(.callout).foregroundStyle(.secondary)
            Text(localized("Select Test to try a sample message locally. This checks the rules without checking system permissions or changing a real chat."))
                .font(.caption).foregroundStyle(.secondary)
            Button(localized("Go to Rules →")) { model.selectedPage = "rules" }.buttonStyle(.link)
        }
        Panel(title: localized("4. Allow notifications"), icon: "bell.badge") {
            Text(localized("Select Allow notifications and confirm the macOS prompt. In System Settings → Notifications → Telegram Focus, allow notifications and banners."))
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button(localized("Allow notifications")) { model.requestNotifications() }.buttonStyle(.borderedProminent)
                Button(localized("Open macOS notifications")) { model.openSettings("com.apple.Notifications-Settings.extension") }
            }
            Text(localized("When you want filtered notifications, enable the main filter in Overview. It starts off on a new installation, with manual control."))
                .font(.callout).foregroundStyle(.secondary)
            Button(localized("Go to Overview →")) { model.selectedPage = "overview" }.buttonStyle(.link)
        }
        Panel(title: localized("5. Configure macOS Focus"), icon: "moon") {
            Text(localized("Open System Settings → Focus → Do Not Disturb, or create a Focus. Under Apps, choose Allow Notifications From and add Telegram Focus. Leave the regular Telegram app off the allowed list."))
                .font(.callout).foregroundStyle(.secondary)
            Text(localized("In the regular Telegram app’s notification settings, turn off Time Sensitive notifications if available so they do not bypass Focus."))
                .font(.callout).foregroundStyle(.secondary)
            Text(localized("In manual mode, turn TGFocus on when you enter Focus. Switch TGFocus off before leaving Focus to avoid duplicate banners from Telegram."))
                .font(.caption).foregroundStyle(.secondary)
            Button(localized("Open Focus settings")) { model.openSettings("com.apple.Focus-Settings.extension") }.buttonStyle(.borderedProminent)
        }
        Panel(title: localized("6. Test your setup"), icon: "checkmark.shield") {
            Text(localized("Turn on your configured Focus in Control Center → Focus. Enable the filter in Overview and select Test notification. A TGFocus banner should appear."))
                .font(.callout).foregroundStyle(.secondary)
            Button(localized("Test notification")) { model.requestNotifications(test: true) }
            Text(localized("Ask someone to send a matching keyword in an unmuted direct chat and check that a banner appears. Messages outside your rules and messages from muted chats should stay quiet."))
                .font(.callout).foregroundStyle(.secondary)
            Text(localized("Turn off the TGFocus filter, then turn off macOS Focus. Ask for another message. TGFocus should stay quiet while regular Telegram can notify you. Turn Focus and the filter back on to resume TGFocus delivery."))
                .font(.callout).foregroundStyle(.secondary)
            Text(localized("If no banner appears, check your Telegram connection, macOS notification permissions, the Focus app list and the chat’s mute setting."))
                .font(.caption).foregroundStyle(.secondary)
        }
        Panel(title: localized("Everyday use"), icon: "sun.max") {
            Text(localized("Switch the filter on and off from the menu or settings. The main switch always stops delivery when off. Leaving TGFocus on outside Focus can cause duplicate banners from Telegram."))
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            Text(localized("Closing settings leaves the filter running. To quit, select the paper plane → Quit Telegram Focus. Messages cannot be processed while the Mac is asleep, powered off or offline."))
                .font(.caption).foregroundStyle(.secondary)
            Text(localized("Keywords match message text and media captions. Voice transcription, calls and secret chats are not supported."))
                .font(.caption).foregroundStyle(.secondary)
        }
        Panel(title: localized("Optional: automate with Shortcuts"), icon: "arrow.triangle.2.circlepath") {
            ShortcutGuideContent().id(model.language)
            Text(localized("Choose the check interval in Overview. After you leave Focus, duplicate notifications are possible until the next check. A shortcut error pauses delivery. Turning off the main filter stops both delivery and checks."))
                .font(.caption).foregroundStyle(.secondary)
        }
        Panel(title: localized("Optional: use AI to assess priority"), icon: "sparkles") {
            Text(localized("Open AI filter. First add sensitive chats under Never send to AI. Choose OpenRouter or DeepSeek, save your API key and check the model ID and pricing. Set a minimum priority and hourly limit, then enable AI and test it with a sample."))
                .font(.callout).foregroundStyle(.secondary)
            Text(localized("During filtering, eligible messages go to the provider only when AI and delivery are enabled. TGFocus sends the first 4,000 characters without history or attachments. Excluded and muted chats are skipped. Local rules take over on errors or limits. The Rules tab’s test always runs locally."))
                .font(.caption).foregroundStyle(.secondary)
            Button(localized("Go to AI filter →")) { model.selectedPage = "ai" }.buttonStyle(.link)
        }
    }
}
