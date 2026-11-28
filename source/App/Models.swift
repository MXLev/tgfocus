import AppKit
import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Security
import SwiftUI
import UserNotifications
import Darwin

// Keep the descriptor open for the entire app lifetime. Never unlink a lock file:
// another copy could otherwise lock a different inode and run concurrently.
final class RuntimeLock {
    private let handle: FileHandle
    init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let path = directory.appendingPathComponent("runtime.lock").path
        let descriptor = Darwin.open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            try? handle.close()
            throw error
        }
    }
}

@MainActor
enum StartupGuard {
    private static var runtimeLock: RuntimeLock?

    static func dataDirectory() throws -> URL {
        if let override = ProcessInfo.processInfo.environment["TELEGRAM_FOCUS_DATA_DIR"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("TelegramFocus")
    }

    static func allowLaunch() -> Bool {
        do {
            if try Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly == true {
                show(localized("Install the app first"), localized("Drag Telegram Focus from the disk image into Applications, eject the image, then open the app from Applications."))
                return false
            }
            let identifier = Bundle.main.bundleIdentifier ?? CredentialStore.service
            if let other = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
                show(localized("Telegram Focus is already running"), localized("To start this version, first quit the other copy using the paper plane → Quit Telegram Focus. Closing settings leaves the app running."))
                other.activate(options: [.activateIgnoringOtherApps])
                return false
            }
            runtimeLock = try RuntimeLock(directory: dataDirectory())
            return true
        } catch let error as POSIXError where error.code.rawValue == EWOULDBLOCK {
            show(localized("Telegram Focus is busy"), localized("Another copy is running or an update is in progress. Quit the other copy or wait for the build to finish, then try again."))
            return false
        } catch {
            show(localized("Could not start Telegram Focus safely"), error.localizedDescription)
            return false
        }
    }

    private static func show(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: localized("Got it"))
        alert.runModal()
    }
}

struct Person: Codable, Identifiable, Equatable {
    var id: String
    var name: String
}

struct ChatRule: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var keywordsOnly = true
}

struct FilterConfig: Codable {
    var enabled = false
    var allPrivate = false
    var keywords = ["urgent", "call me", "call back", "need help", "emergency"]
    var people: [Person] = []
    var chats: [ChatRule] = []
    var showPreview = true
    var playSound = true
    var allowMentions = true
    var allowReplies = true
    var shortcutAutomation = false
    var shortcutName = "TGFocus State"
    var shortcutInterval = 30
    var aiEnabled = false
    var aiProvider = "openrouter"
    var aiModel = "openrouter/free"
    var aiMinimumPriority = "high"
    var aiInstruction = ""
    var aiHourlyLimit = 30
    var aiExcludedChats: [Person] = []
    // Retained only to migrate experimental preferences; the release is manual.
    private(set) var onlyDuringFocus = false
    private(set) var migratedFromAutomaticMode = false

    init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, allPrivate, keywords, people, chats, showPreview, playSound, allowMentions, allowReplies, onlyDuringFocus
        case shortcutAutomation, shortcutName, shortcutInterval, aiEnabled, aiProvider, aiModel
        case aiMinimumPriority, aiInstruction, aiHourlyLimit, aiExcludedChats
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        allPrivate = try values.decodeIfPresent(Bool.self, forKey: .allPrivate) ?? false
        keywords = try values.decodeIfPresent([String].self, forKey: .keywords) ?? ["срочно", "позвони", "перезвони", "нужна помощь", "экстренно"]
        people = try values.decodeIfPresent([Person].self, forKey: .people) ?? []
        chats = try values.decodeIfPresent([ChatRule].self, forKey: .chats) ?? []
        showPreview = try values.decodeIfPresent(Bool.self, forKey: .showPreview) ?? true
        playSound = try values.decodeIfPresent(Bool.self, forKey: .playSound) ?? true
        allowMentions = try values.decodeIfPresent(Bool.self, forKey: .allowMentions) ?? true
        // The old switch controlled both; preserve its value when migrating.
        allowReplies = try values.decodeIfPresent(Bool.self, forKey: .allowReplies) ?? allowMentions
        shortcutAutomation = try values.decodeIfPresent(Bool.self, forKey: .shortcutAutomation) ?? false
        shortcutName = try values.decodeIfPresent(String.self, forKey: .shortcutName) ?? shortcutName
        shortcutInterval = try values.decodeIfPresent(Int.self, forKey: .shortcutInterval) ?? 30
        if ![15, 30, 60].contains(shortcutInterval) { shortcutInterval = 30 }
        aiEnabled = try values.decodeIfPresent(Bool.self, forKey: .aiEnabled) ?? false
        aiProvider = try values.decodeIfPresent(String.self, forKey: .aiProvider) ?? aiProvider
        if !["openrouter", "deepseek"].contains(aiProvider) { aiProvider = "openrouter" }
        aiModel = try values.decodeIfPresent(String.self, forKey: .aiModel) ?? aiModel
        aiMinimumPriority = try values.decodeIfPresent(String.self, forKey: .aiMinimumPriority) ?? "high"
        if !["normal", "high", "urgent"].contains(aiMinimumPriority) { aiMinimumPriority = "high" }
        aiInstruction = String((try values.decodeIfPresent(String.self, forKey: .aiInstruction) ?? "").prefix(2000))
        aiHourlyLimit = max(1, min(300, try values.decodeIfPresent(Int.self, forKey: .aiHourlyLimit) ?? 30))
        aiExcludedChats = try values.decodeIfPresent([Person].self, forKey: .aiExcludedChats) ?? []
        migratedFromAutomaticMode = try values.decodeIfPresent(Bool.self, forKey: .onlyDuringFocus) ?? false
        if migratedFromAutomaticMode { enabled = false }
    }
}

struct Credentials: Codable {
    var apiId = ""
    var apiHash = ""
    var session = ""
}

final class ConfigFileStore {
    let url: URL
    private(set) var loadFailed = false

    init(url: URL) { self.url = url }

    func load() throws -> FilterConfig {
        do {
            guard FileManager.default.fileExists(atPath: url.path) else {
                loadFailed = false
                return FilterConfig()
            }
            let config = try JSONDecoder().decode(FilterConfig.self, from: Data(contentsOf: url))
            loadFailed = false
            return config
        } catch {
            loadFailed = true
            throw error
        }
    }

    func save(_ config: FilterConfig) throws {
        guard !loadFailed else {
            throw NSError(domain: "TGFocus.Config", code: 1, userInfo: [NSLocalizedDescriptionKey:
                localized("The original settings file is protected after a read error. Restore rules.json or back it up and move it out of the data folder, then restart TGFocus.")])
        }
        try JSONEncoder().encode(config).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

enum QRRenderer {
    static func image(for url: String) -> NSImage? {
        guard url.hasPrefix("tg://login?token=") else { return nil }
        let token = url.dropFirst("tg://login?token=".count)
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        guard !token.isEmpty, token.allSatisfy({ allowed.contains($0) }) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let image = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

enum CredentialStore {
    static let service = "local.mxlev.TelegramFocus"
    static func loadAIKey(provider: String) throws -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "ai-" + provider,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let key = String(data: data, encoding: .utf8) else { throw KeychainError(status: status) }
        return key
    }
    static func saveAIKey(_ key: String, provider: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "ai-" + provider]
        if key.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            return
        }
        let attributes: [String: Any] = [kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { _, value in value } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
    static func load() throws -> Credentials? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "telegram",
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainError(status: status) }
        return try JSONDecoder().decode(Credentials.self, from: data)
    }
    static func save(_ credentials: Credentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "telegram"]
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
    static func delete() throws {
        let status = SecItemDelete([kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "telegram"] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
    struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { localized("Keychain: {0}", SecCopyErrorMessageString(status, nil) as String? ?? String(status)) }
    }
}

struct Dialog: Identifiable {
    var id: String
    var name: String
    var kind: String
}

struct Activity: Identifiable {
    let id = UUID()
    let date = Date()
    var title: AppText
    var reason: AppText
    var allowed: Bool
    var url: String
}

struct AIFailureNotice {
    private var outage = false
    private var lastNotice: TimeInterval?

    mutating func resetOutage() { outage = false }

    mutating func shouldNotify(connection: String, now: TimeInterval) -> Bool {
        if connection == "ready" { outage = false; return false }
        guard connection == "failed", !outage else { return false }
        outage = true
        // One notice per outage, with a five-minute floor for a flapping connection.
        guard lastNotice.map({ now - $0 >= 300 }) ?? true else { return false }
        lastNotice = now
        return true
    }

    static func content() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = localized("AI connection unavailable")
        content.body = localized("The AI filter is temporarily unavailable. Local rules are in use. Check your key, model and connection in the AI filter tab.")
        content.sound = nil // Always silent, even when Telegram message sounds are enabled.
        content.interruptionLevel = .active
        content.userInfo = ["settingsPage": "ai"]
        return content
    }
}

final class LineDecoder: @unchecked Sendable {
    private var pending = Data()
    private var discarding = false
    private let maximumFrameBytes = 1_048_576
    private let lock = NSLock()
    func consume(_ data: Data) -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        var objects: [[String: Any]] = []
        var cursor = data.startIndex
        while cursor < data.endIndex {
            let newline = data[cursor...].firstIndex(of: 10)
            let end = newline ?? data.endIndex
            let fragment = data[cursor..<end]
            if !discarding {
                if pending.count + fragment.count <= maximumFrameBytes {
                    pending.append(contentsOf: fragment)
                } else {
                    pending.removeAll(keepingCapacity: true)
                    discarding = true
                }
            }
            guard let newline else { break }
            if !discarding,
               let object = try? JSONSerialization.jsonObject(with: pending) as? [String: Any] {
                objects.append(object)
            }
            pending.removeAll(keepingCapacity: true)
            discarding = false
            cursor = data.index(after: newline)
        }
        return objects
    }
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    nonisolated static var isStartupSmokeTest: Bool {
        ProcessInfo.processInfo.arguments.contains("--startup-smoke-test")
    }
    @Published var config = FilterConfig()
    @Published var credentials = Credentials()
    @Published var state = "disconnected"
    @Published var statusText = AppText("No account connected yet")
    @Published var accountName = ""
    @Published var errorText: AppText = ""
    @Published var helperReady = false
    @Published var busy = false
    @Published var notificationStatus = AppText("Not checked")
    @Published var notificationsAllowed = false
    @Published var dialogs: [Dialog] = []
    @Published var loadingDialogs = false
    @Published var activities: [Activity] = []
    @Published var passed = 0
    @Published var suppressed = 0
    @Published var simulationAllowed: Bool?
    @Published var simulationReason: AppText = ""
    @Published var selectedPage = "overview"
    @Published var showLogoutConfirmation = false
    @Published var startupNotice: AppText = ""
    @Published var shortcutState = ShortcutFocusState.unknown
    @Published var shortcutLastCheck: Date?
    @Published var aiStatus = AppText("AI is off")
    @Published var aiKeyProviders: Set<String> = []
    @Published var qrImage: NSImage?
    @Published var qrExpiresAt = Date.distantPast
    @Published var deliveryMethod: AppText = ""
    @Published var canResend = false
    @Published var resendAt = Date.distantPast
    var process: Process?
    private var input: FileHandle?
    private var outputPipe: Pipe?
    private var shouldReconnect = false
    private var configFile: ConfigFileStore?
    private var configPersistenceError: AppText = ""
    private let shortcutMonitor = ShortcutFocusMonitor()
    private var shortcutSettings = ""
    private var workspaceObservers: [NSObjectProtocol] = []
    private var aiKeys: [String: String] = [:]
    private var aiFailureNotice = AIFailureNotice()
    private var sleeping = false
    private let startRuntime: Bool
    private(set) var startupAllowed = false

    var connected: Bool { state == "connected" }
    var effectiveFilterEnabled: Bool {
        config.enabled && (!config.shortcutAutomation || (!sleeping && shortcutState == .on))
    }
    var filterTitle: String { FilterPresentation.title(enabled: effectiveFilterEnabled) }
    var automationStatus: String {
        guard config.shortcutAutomation else { return localized("Manual filter control") }
        guard config.enabled else { return localized("Automatic mode: main filter off") }
        switch shortcutState {
        case .on: return localized("Automatic mode: Focus on")
        case .off: return localized("Automatic mode: Focus off, delivery paused")
        case .unknown: return localized("Automatic mode: state unknown, delivery paused")
        }
    }
    var filterBinding: Binding<Bool> {
        Binding(get: { self.config.enabled }, set: { self.setFilterEnabled($0) })
    }
    func setFilterEnabled(_ enabled: Bool) {
        config.enabled = enabled
        saveConfig()
    }
    var authStep: Bool { ["phone", "code", "password", "qr", "qrExpired", "authUnsupported"].contains(state) }
    var statusColor: Color { connected ? .green : state == "connecting" || state == "reconnecting" ? .orange : .secondary }

    @Published private(set) var language: AppLanguage
    private let languageFile: URL?

    func setLanguage(_ selected: AppLanguage) {
        guard selected != language else { return }
        do {
            if let languageFile {
                try Data(selected.rawValue.utf8).write(to: languageFile, options: .atomic)
            }
        } catch {
            errorText = AppText("Could not save the language preference.")
            return
        }
        AppLanguage.current = selected
        language = selected
        SettingsWindowController.shared.updateTitle()
    }

    init(startRuntime: Bool = true, languageDirectory: URL? = nil) {
        let directory = languageDirectory ?? (startRuntime ? try? StartupGuard.dataDirectory() : nil)
        languageFile = directory?.appendingPathComponent("language")
        let savedLanguage = AppLanguage.read(from: directory?.appendingPathComponent("language"))
        language = savedLanguage
        AppLanguage.current = savedLanguage
        self.startRuntime = startRuntime
        guard startRuntime else { return }
        guard StartupGuard.allowLaunch() else {
            DispatchQueue.main.async { NSApp.terminate(nil) }
            return
        }
        startupAllowed = true
        if Self.isStartupSmokeTest {
            // Exercise the actual app and worker without opening a user's
            // Keychain, connecting an account, or prompting for OS permissions.
            startHelper()
            return
        }
        do {
            let root = try StartupGuard.dataDirectory()
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            loadConfig(from: root.appendingPathComponent("rules.json"))
        } catch { errorText = AppText("Could not read settings: {0}", error.localizedDescription) }
        do {
            if let saved = try CredentialStore.load() {
                credentials = saved
                shouldReconnect = !saved.session.isEmpty
            }
        } catch { errorText = AppText(verbatim: error.localizedDescription) }
        for provider in ["openrouter", "deepseek"] {
            do {
                if let key = try CredentialStore.loadAIKey(provider: provider) {
                    aiKeys[provider] = key
                    aiKeyProviders.insert(provider)
                }
            } catch { errorText = AppText("Could not read the AI key from Keychain.") }
        }
        shortcutMonitor.onResult = { [weak self] state in
            guard let self else { return }
            self.shortcutState = state
            self.shortcutLastCheck = Date()
            self.syncWorkerConfig()
        }
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sleeping = true
                self?.updateShortcutMonitoring()
            }
        })
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sleeping = false
                self?.updateShortcutMonitoring()
            }
        })
        startHelper()
        updateShortcutMonitoring()
        Task { await refreshNotificationStatus() }
    }

    func startHelper() {
        guard process?.isRunning != true else { return }
        helperReady = false
        guard let resource = Bundle.main.resourceURL else { return }
        let executable = resource.appendingPathComponent("helper/focus-worker")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            errorText = AppText("The Telegram worker is missing from this build. Follow the build instructions to rebuild the app.")
            return
        }
        let worker = Process()
        worker.executableURL = executable
        let stdinPipe = Pipe(), stdoutPipe = Pipe()
        worker.standardInput = stdinPipe
        worker.standardOutput = stdoutPipe
        worker.standardError = FileHandle.nullDevice
        input = stdinPipe.fileHandleForWriting
        outputPipe = stdoutPipe
        let decoder = LineDecoder()
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            for object in decoder.consume(data) {
                DispatchQueue.main.async { self?.receive(object) }
            }
        }
        worker.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.helperReady = false
                self.busy = false
                self.loadingDialogs = false
                self.state = "disconnected"
                self.statusText = AppText("Telegram worker stopped")
            }
        }
        do { try worker.run(); process = worker }
        catch { errorText = AppText("Could not start the Telegram worker: {0}", error.localizedDescription) }
    }

    func send(_ object: [String: Any]) {
        guard process?.isRunning == true, let input else {
            errorText = AppText("The Telegram worker is not running. Select Restart worker under Connection.")
            busy = false
            return
        }
        do {
            var data = try JSONSerialization.data(withJSONObject: object)
            data.append(10)
            try input.write(contentsOf: data)
        } catch { errorText = AppText("Could not send the command to the Telegram worker."); busy = false }
    }

    func saveConfig() {
        if !config.aiEnabled { aiFailureNotice.resetOutage() }
        do {
            try configFile?.save(config)
            if errorText == configPersistenceError { errorText = "" }
            configPersistenceError = ""
        } catch {
            configPersistenceError = AppText("Could not save the rules: {0}. Changes apply until restart.", error.localizedDescription)
            errorText = configPersistenceError
        }
        // Apply privacy/pause changes even if persistence fails (for example, disk full).
        updateShortcutMonitoring()
        syncWorkerConfig()
        simulationAllowed = nil
        simulationReason = ""
    }

    func loadConfig(from url: URL) {
        let file = ConfigFileStore(url: url)
        configFile = file
        do {
            config = try file.load()
            configPersistenceError = ""
            if config.migratedFromAutomaticMode {
                startupNotice = AppText("Settings updated. The filter is off. Turn it on when you need it.")
            }
        } catch {
            config = FilterConfig()
            configPersistenceError = AppText("Could not read settings. The filter is off and the original rules.json is protected. Restore the file or back it up and move it out of the data folder, then restart TGFocus.")
            startupNotice = configPersistenceError
            errorText = configPersistenceError
        }
    }

    private func syncWorkerConfig() {
        guard helperReady else { return }
        do {
            let data = try JSONEncoder().encode(config)
            var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            // Runtime processing state is separate from saved rules and simulation.
            object["processingEnabled"] = effectiveFilterEnabled
            // The key exists only in Keychain and stdin IPC, never rules.json or argv.
            object["aiApiKey"] = config.aiEnabled ? (aiKeys[config.aiProvider] ?? "") : ""
            send(["command": "config", "config": object])
        } catch { errorText = AppText("Could not send the filter settings.") }
    }

    private func updateShortcutMonitoring() {
        guard startRuntime && !Self.isStartupSmokeTest else { return }
        let active = config.shortcutAutomation && config.enabled && !sleeping
        let settings = active ? "\(config.shortcutName)|\(config.shortcutInterval)" : ""
        guard settings != shortcutSettings else { return }
        shortcutSettings = settings
        if active {
            shortcutMonitor.start(name: config.shortcutName, interval: Double(config.shortcutInterval))
        } else {
            shortcutMonitor.stop()
        }
    }

    func checkShortcut() { shortcutMonitor.check() }

    func saveAIKey(_ value: String) {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count <= 4096, !key.contains("\n"), !key.contains("\r") else {
            errorText = AppText("The key must fit on one line and be at most 4,096 characters long.")
            return
        }
        do {
            try CredentialStore.saveAIKey(key, provider: config.aiProvider)
            aiKeys[config.aiProvider] = key.isEmpty ? nil : key
            if key.isEmpty { aiKeyProviders.remove(config.aiProvider) }
            else { aiKeyProviders.insert(config.aiProvider) }
            aiStatus = key.isEmpty ? AppText("Key deleted") : AppText("Key saved. You can now test the connection.")
            syncWorkerConfig()
        } catch { errorText = AppText("Could not save the AI key in Keychain.") }
    }

    func connect() {
        let api = credentials.apiId.trimmingCharacters(in: .whitespacesAndNewlines)
        let hash = credentials.apiHash.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(api), value > 0, hash.count == 32,
              hash.allSatisfy({ $0.isHexDigit && $0.isASCII }) else {
            errorText = AppText("Enter a numeric API ID and the 32-character API Hash from my.telegram.org.")
            return
        }
        guard helperReady else { errorText = AppText("Wait for the Telegram worker to start."); return }
        credentials.apiId = api
        credentials.apiHash = hash
        do { try CredentialStore.save(credentials) }
        catch { errorText = AppText(verbatim: error.localizedDescription); return }
        errorText = ""
        busy = true
        send(["command": "connect", "apiId": api, "apiHash": hash, "session": credentials.session])
    }

    func auth(command: String, value: String) {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        busy = true
        errorText = ""
        send(["command": command, command: value])
    }

    func authAction(_ command: String) {
        guard !busy else { return }
        busy = true
        errorText = ""
        if command == "qr" { qrImage = nil }
        send(["command": command])
    }

    func receive(_ object: [String: Any]) {
        guard let type = object["type"] as? String else { return }
        switch type {
        case "ready":
            helperReady = true
            saveConfig()
            if shouldReconnect { shouldReconnect = false; connect() }
        case "state":
            state = object["state"] as? String ?? "disconnected"
            statusText = AppText.field("message", in: object)
            if let name = object["name"] as? String { accountName = name }
            busy = state == "connecting"
            if state != "qr" { qrImage = nil }
            if connected { errorText = configPersistenceError }
        case "qr":
            if let url = object["url"] as? String {
                qrImage = QRRenderer.image(for: url)
                if qrImage == nil { errorText = AppText("Could not display the QR code. Try refreshing it.") }
            }
            qrExpiresAt = Date(timeIntervalSince1970: object["expiresAt"] as? Double ?? 0)
            busy = false
        case "delivery":
            deliveryMethod = AppText.field("method", in: object)
            canResend = object["canResend"] as? Bool ?? false
            resendAt = Date(timeIntervalSince1970: object["resendAt"] as? Double ?? 0)
        case "session":
            credentials.session = object["session"] as? String ?? ""
            do { try CredentialStore.save(credentials) }
            catch { errorText = AppText("This session is active but could not be saved: {0}", error.localizedDescription) }
        case "error":
            errorText = AppText.field("message", in: object, fallback: "Unknown error")
            busy = false
            loadingDialogs = false
            if object["recoverable"] as? Bool != true {
                state = "disconnected"
                statusText = AppText("Reconnection needed")
            }
        case "invalidSession":
            credentials.session = ""
            try? CredentialStore.save(credentials)
            state = "disconnected"; busy = false
            statusText = AppText("Session revoked")
            errorText = AppText("Sign in to Telegram again. The previous session is no longer valid.")
        case "loggedOut":
            credentials.session = ""
            do { try CredentialStore.delete() }
            catch { errorText = AppText(verbatim: error.localizedDescription) }
            state = "disconnected"; busy = false; dialogs = []; accountName = ""
            statusText = AppText("Signed out. The Telegram session was revoked.")
        case "dialogs":
            dialogs = (object["items"] as? [[String: Any]] ?? []).compactMap { row in
                guard let id = row["id"] as? String, let name = row["name"] as? String,
                      let kind = row["kind"] as? String else { return nil }
                return Dialog(id: id, name: name, kind: kind)
            }
            loadingDialogs = false
        case "simulation":
            simulationAllowed = object["allowed"] as? Bool ?? false
            simulationReason = AppText.field("reason", in: object)
        case "aiStatus":
            aiStatus = AppText.field("message", in: object)
            if config.aiEnabled, aiFailureNotice.shouldNotify(
                connection: object["connection"] as? String ?? "unchanged",
                now: ProcessInfo.processInfo.systemUptime) {
                postNotification(AIFailureNotice.content(), id: "ai-connection-failure")
            }
        case "message":
            guard effectiveFilterEnabled else { return }
            deliverMessage(object)
        default: break
        }
    }

    func deliverMessage(_ object: [String: Any]) {
        let ruleAllowed = object["allowed"] as? Bool ?? false
        let deliveryEnabled = effectiveFilterEnabled
        let allowed = ruleAllowed && deliveryEnabled
        let title = AppText.field("title", in: object, fallback: "Telegram")
        let reason = ruleAllowed && !deliveryEnabled ?
            AppText("Filter off") : AppText.field("reason", in: object)
        let url = object["url"] as? String ?? "tg://"
        if allowed { passed += 1 } else { suppressed += 1 }
        activities.insert(Activity(title: title, reason: reason, allowed: allowed, url: url), at: 0)
        if activities.count > 50 { activities.removeLast() }
        if allowed {
            let body = config.showPreview ? AppText.field("text", in: object, fallback: "New message").text : localized("New priority message in Telegram")
            let subtitle = object["kind"] as? String == "private" ? "" : object["sender"] as? String ?? ""
            notify(title: title.text, subtitle: subtitle, body: body, url: url,
                id: "tg-\(object["chatId"] ?? "")-\(object["messageId"] ?? "")")
        }
    }

    func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationsAllowed = [.authorized, .provisional].contains(settings.authorizationStatus)
        switch settings.authorizationStatus {
        case .authorized: notificationStatus = AppText("Notifications allowed")
        case .provisional: notificationStatus = AppText("Delivered quietly")
        case .denied: notificationStatus = AppText("Blocked by macOS")
        default: notificationStatus = AppText("Permission needed")
        }
    }

    func requestNotifications(test: Bool = false) {
        errorText = ""
        NSApp.activate(ignoringOtherApps: true)
        Task {
            do {
                let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                await refreshNotificationStatus()
                if allowed && test {
                    notify(title: "Telegram Focus", subtitle: localized("Notification test"),
                        body: localized("Delivery test. Allow TGFocus in your selected Focus and mute regular Telegram. In manual mode, turn the filter off before leaving Focus."),
                        url: "", id: UUID().uuidString)
                } else if !allowed {
                    errorText = AppText("Allow Telegram Focus in System Settings → Notifications.")
                }
            } catch {
                await refreshNotificationStatus()
                errorText = AppText("macOS did not allow notifications. In System Settings → Notifications → Telegram Focus, enable notifications and repeat the test.")
            }
        }
    }

    func notify(title: String, subtitle: String, body: String, url: String, id: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        if config.playSound { content.sound = .default }
        content.interruptionLevel = .active
        content.userInfo = ["url": url]
        postNotification(content, id: id)
    }

    private func postNotification(_ content: UNNotificationContent, id: String) {
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { [weak self] error in
            if error != nil {
                DispatchQueue.main.async { self?.errorText = AppText("macOS did not accept the notification. Check notification permissions in System Settings.") }
            }
        }
    }

    func loadDialogs() {
        guard connected else { errorText = AppText("Connect Telegram under Connection first."); return }
        loadingDialogs = true
        send(["command": "dialogs"])
    }

    func simulate(text: String, kind: String, chatId: String, senderId: String, mentioned: Bool = false, replyToMe: Bool = false) {
        send(["command": "simulate", "message": ["text": text, "kind": kind, "chatId": chatId, "senderId": senderId, "mentioned": mentioned, "replyToMe": replyToMe]])
    }

    func logout() {
        guard helperReady else { return }
        setFilterEnabled(false)
        busy = true
        send(["command": "logout"])
    }

    func shutdown() {
        shortcutMonitor.stop()
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        if process?.isRunning == true {
            send(["command": "quit"])
            try? input?.close()
        }
    }

    func openTelegram(_ string: String) {
        guard let url = URL(string: string), url.scheme == "tg" else { return }
        NSWorkspace.shared.open(url)
    }

    func openSettings(_ section: String) {
        if let url = URL(string: "x-apple.systempreferences:\(section)") { NSWorkspace.shared.open(url) }
    }
}
