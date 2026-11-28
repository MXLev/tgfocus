import Foundation
import CoreImage
import Darwin
import AppKit
import UserNotifications

@main
struct NativeTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        var failureNotice = AIFailureNotice()
        precondition(!failureNotice.shouldNotify(connection: "unchanged", now: 0))
        precondition(failureNotice.shouldNotify(connection: "failed", now: 0))
        precondition(!failureNotice.shouldNotify(connection: "failed", now: 600)) // Same outage.
        precondition(!failureNotice.shouldNotify(connection: "unchanged", now: 600))
        precondition(!failureNotice.shouldNotify(connection: "ready", now: 601))
        precondition(failureNotice.shouldNotify(connection: "failed", now: 602)) // A new outage.
        precondition(!failureNotice.shouldNotify(connection: "ready", now: 603))
        precondition(!failureNotice.shouldNotify(connection: "failed", now: 604)) // Flapping, cooldown.
        precondition(!failureNotice.shouldNotify(connection: "failed", now: 1000))
        failureNotice.resetOutage()
        precondition(failureNotice.shouldNotify(connection: "failed", now: 1001))
        let failureContent = AIFailureNotice.content()
        precondition(failureContent.sound == nil)
        precondition(failureContent.userInfo["settingsPage"] as? String == "ai")
        precondition(failureContent.body.contains("Local rules"))
        let settings = SettingsWindowController()
        var creations = 0
        func content() -> NSViewController {
            creations += 1
            let controller = NSViewController()
            controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 1060, height: 790))
            return controller
        }
        settings.show(makeContent: content)
        let originalWindow = settings.window!
        precondition(originalWindow.isVisible)
        originalWindow.close()
        precondition(!originalWindow.isVisible)
        settings.show(makeContent: content)
        precondition(settings.window === originalWindow && originalWindow.isVisible && creations == 1)
        originalWindow.close()
        precondition(FilterPresentation.title(enabled: false) == "Filter off")
        precondition(FilterPresentation.title(enabled: true) == "Filter on")
        let onIcon = FilterPresentation.icon(enabled: true)
        let offIcon = FilterPresentation.icon(enabled: false)
        precondition(onIcon.isTemplate && offIcon.isTemplate && onIcon.tiffRepresentation != offIcon.tiffRepresentation)
        let model = AppModel(startRuntime: false)
        let configDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: configDirectory) }
        let localizedModel = AppModel(startRuntime: false, languageDirectory: configDirectory)
        precondition(localizedModel.language == .english)
        localizedModel.receive(["type": "state", "state": "connected", "name": "Filter off",
            "message": "Connected", "localizations": ["ru": ["message": "На связи"]]])
        localizedModel.config.keywords = ["Помощь {0}", "urgent"]
        localizedModel.setLanguage(.russian)
        precondition(localizedModel.statusText.text == "На связи" && localizedModel.accountName == "Filter off")
        precondition(localizedModel.config.keywords == ["Помощь {0}", "urgent"])
        precondition(localizedModel.filterTitle == "Фильтр выключен")
        precondition(AppLanguage.read(from: configDirectory.appendingPathComponent("language")) == .russian)
        precondition(localized("Delivery method: {0}", "Filter off {0}") == "Способ доставки: Filter off {0}")
        let reopened = AppModel(startRuntime: false, languageDirectory: configDirectory)
        precondition(reopened.language == .russian)
        reopened.setLanguage(.english)
        precondition(localized("Language") == "Language")
        let configURL = configDirectory.appendingPathComponent("rules.json")
        let originalConfig = Data("{\"people\":[{\"id\":\"42\",\"name\":\"VIP\"}],broken".utf8)
        try originalConfig.write(to: configURL)
        let damagedModel = AppModel(startRuntime: false)
        damagedModel.loadConfig(from: configURL)
        damagedModel.receive(["type": "ready"])
        damagedModel.receive(["type": "state", "state": "connected"])
        damagedModel.setFilterEnabled(true)
        let preservedConfig = try Data(contentsOf: configURL)
        precondition(preservedConfig == originalConfig)
        precondition(!damagedModel.startupNotice.isEmpty && !damagedModel.errorText.isEmpty)
        try Data("{\"people\":[{\"id\":\"42\",\"name\":\"VIP\"}]}".utf8).write(to: configURL)
        let repairedStore = ConfigFileStore(url: configURL)
        var repairedConfig = try repairedStore.load()
        repairedConfig.enabled = true
        try repairedStore.save(repairedConfig)
        let persistedConfig = try repairedStore.load()
        precondition(persistedConfig.people.first?.id == "42")
        model.filterBinding.wrappedValue = false // The settings control uses this binding.
        precondition(!model.config.enabled && !model.effectiveFilterEnabled && model.filterTitle == "Filter off")
        model.setFilterEnabled(true) // The menu uses the same setter.
        precondition(model.filterBinding.wrappedValue && model.effectiveFilterEnabled && model.filterTitle == "Filter on")
        model.setFilterEnabled(false)
        model.deliverMessage(["allowed": true, "title": "test"])
        precondition(model.passed == 0 && model.suppressed == 1)
        model.setFilterEnabled(true)
        model.receive(["type": "message", "allowed": false, "title": "test", "reason": "rule rejected"])
        precondition(model.suppressed == 2 && model.activities.first?.reason == "rule rejected")
        model.setFilterEnabled(false)
        model.receive(["type": "message", "allowed": true, "title": "test"])
        precondition(model.passed == 0 && model.suppressed == 2)
        model.config.shortcutAutomation = true
        model.setFilterEnabled(true)
        precondition(!model.effectiveFilterEnabled) // Unknown must never allow delivery.
        model.shortcutState = .on
        precondition(model.effectiveFilterEnabled && model.filterTitle == "Filter on")
        model.shortcutState = .off
        precondition(!model.effectiveFilterEnabled && model.filterTitle == "Filter off")
        model.receive(["type": "message", "allowed": true, "title": "late notification"])
        precondition(model.passed == 0 && model.suppressed == 2)
        model.shortcutState = .on
        model.setFilterEnabled(false)
        precondition(!model.effectiveFilterEnabled)
        for (value, expected) in [("ON\n", ShortcutFocusState.on), ("OFF", .off), ("", .unknown),
                                  ("Work", .unknown), ("1", .unknown), ("on", .unknown)] {
            precondition(ShortcutFocusState.parse(Data(value.utf8)) == expected)
        }
        precondition(ShortcutFocusState.parse(Data(repeating: 65, count: 33)) == .unknown)
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fixture) }
        try Data("ON".utf8).write(to: fixture)
        var observed: [ShortcutFocusState] = []
        let monitor = ShortcutFocusMonitor(executable: URL(fileURLWithPath: "/bin/cp"),
            arguments: { _, output in [fixture.path, output.path] })
        monitor.onResult = { observed.append($0) }
        monitor.start(name: "fixture", interval: 30)
        for _ in 0..<100 where observed.last != .on { try await Task.sleep(for: .milliseconds(20)) }
        precondition(observed.last == .on)
        try Data("OFF".utf8).write(to: fixture)
        monitor.check()
        for _ in 0..<100 where observed.last != .off { try await Task.sleep(for: .milliseconds(20)) }
        precondition(observed.last == .off)
        monitor.stop()
        precondition(observed.last == .unknown)
        let timedMonitor = ShortcutFocusMonitor(executable: URL(fileURLWithPath: "/bin/sleep"), timeoutSeconds: 0.1,
            arguments: { _, _ in ["5"] })
        var timedResults = 0
        timedMonitor.onResult = { state in precondition(state == .unknown); timedResults += 1 }
        timedMonitor.start(name: "timeout", interval: 30)
        for _ in 0..<100 where timedResults < 2 { try await Task.sleep(for: .milliseconds(20)) }
        precondition(timedResults >= 2)
        timedMonitor.stop()
        let lockDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: lockDirectory) }
        do {
            let first = try RuntimeLock(directory: lockDirectory)
            try withExtendedLifetime(first) {
                do {
                    _ = try RuntimeLock(directory: lockDirectory)
                    fatalError("Second app instance acquired the same lock")
                } catch let error as POSIXError {
                    precondition(error.code.rawValue == EWOULDBLOCK)
                }
            }
        }
        _ = try RuntimeLock(directory: lockDirectory) // Lock is released when the first copy exits.
        let decoder = LineDecoder()
        let text = "{\"type\":\"message\",\"text\":\"Срочно 📨\"}\n{\"type\":\"ready\"}\n"
        var messages: [[String: Any]] = []
        for byte in Data(text.utf8) { messages.append(contentsOf: decoder.consume(Data([byte]))) }
        precondition(messages.count == 2)
        precondition(messages[0]["text"] as? String == "Срочно 📨")
        precondition(messages[1]["type"] as? String == "ready")
        precondition(decoder.consume(Data("broken\n".utf8)).isEmpty)
        precondition(decoder.consume(Data("{\"type\":\"ok\"}\n".utf8)).count == 1)
        let oversizedDecoder = LineDecoder()
        precondition(oversizedDecoder.consume(Data(repeating: 65, count: 1_048_576)).isEmpty)
        precondition(oversizedDecoder.consume(Data("overflow".utf8)).isEmpty)
        let recovered = oversizedDecoder.consume(Data("\n{\"type\":\"ok\"}\n".utf8))
        precondition(recovered.count == 1 && recovered[0]["type"] as? String == "ok")
        var config = FilterConfig()
        precondition(!config.enabled && !config.onlyDuringFocus && !config.shortcutAutomation && !config.aiEnabled)
        config.enabled = true
        config.people = [Person(id: "42", name: "Важный")]
        config.chats = [ChatRule(id: "-100123", name: "Учёба")]
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(FilterConfig.self, from: data)
        precondition(decoded.people == config.people)
        precondition(decoded.chats == config.chats)
        precondition(decoded.enabled && !decoded.allPrivate && decoded.chats[0].keywordsOnly)
        let raw = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(raw["people"] is [[String: Any]])
        precondition(raw["apiHash"] == nil && raw["session"] == nil)
        precondition(raw["aiApiKey"] == nil)
        var optional = config
        optional.shortcutAutomation = true
        optional.aiEnabled = true
        optional.aiExcludedChats = [Person(id: "42", name: "Не отправлять")]
        let optionalDecoded = try JSONDecoder().decode(FilterConfig.self, from: JSONEncoder().encode(optional))
        precondition(optionalDecoded.shortcutAutomation && optionalDecoded.aiEnabled)
        precondition(optionalDecoded.aiExcludedChats == optional.aiExcludedChats)
        let oldMinimal = try JSONDecoder().decode(FilterConfig.self, from: Data("{\"enabled\":true}".utf8))
        precondition(oldMinimal.enabled && !oldMinimal.shortcutAutomation && !oldMinimal.aiEnabled)
        var legacy = raw
        legacy.removeValue(forKey: "allowMentions")
        legacy.removeValue(forKey: "allowReplies")
        legacy.removeValue(forKey: "onlyDuringFocus")
        let migrated = try JSONDecoder().decode(FilterConfig.self, from: JSONSerialization.data(withJSONObject: legacy))
        precondition(migrated.allowMentions)
        precondition(migrated.allowReplies)
        precondition(!migrated.onlyDuringFocus && migrated.enabled)
        precondition(migrated.people == config.people && migrated.chats == config.chats)
        precondition(migrated.keywords == config.keywords)
        config.allowMentions = false
        let disabledMentions = try JSONDecoder().decode(FilterConfig.self, from: JSONEncoder().encode(config))
        precondition(!disabledMentions.allowMentions)
        var oldDisabled = raw
        oldDisabled["allowMentions"] = false
        oldDisabled.removeValue(forKey: "allowReplies")
        oldDisabled.removeValue(forKey: "onlyDuringFocus")
        let migratedDisabled = try JSONDecoder().decode(FilterConfig.self, from: JSONSerialization.data(withJSONObject: oldDisabled))
        precondition(!migratedDisabled.allowMentions && !migratedDisabled.allowReplies && !migratedDisabled.onlyDuringFocus)
        config.allowReplies = false
        let savedOptions = try JSONDecoder().decode(FilterConfig.self, from: JSONEncoder().encode(config))
        precondition(!savedOptions.allowMentions && !savedOptions.allowReplies && savedOptions.enabled)
        var oldAutomatic = raw
        oldAutomatic["enabled"] = true
        oldAutomatic["onlyDuringFocus"] = true
        let paused = try JSONDecoder().decode(FilterConfig.self, from: JSONSerialization.data(withJSONObject: oldAutomatic))
        precondition(!paused.enabled && !paused.onlyDuringFocus && paused.migratedFromAutomaticMode)
        precondition(paused.people == config.people && paused.chats == config.chats && paused.keywords == config.keywords)
        let persistedPause = try JSONDecoder().decode(FilterConfig.self, from: JSONEncoder().encode(paused))
        precondition(!persistedPause.enabled && !persistedPause.migratedFromAutomaticMode)
        let fakeURL = "tg://login?token=TEST_NOT_A_REAL_TOKEN"
        guard let qr = QRRenderer.image(for: fakeURL) else { fatalError("QR image generation failed") }
        guard let tiff = qr.tiffRepresentation, let image = CIImage(data: tiff) else { fatalError("QR image serialization failed") }
        guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: CIContext(options: [.useSoftwareRenderer: true]),
                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { fatalError("QR detector creation failed") }
        guard let result = detector.features(in: image).first as? CIQRCodeFeature else { fatalError("QR image decoding failed") }
        precondition(result.messageString == fakeURL)
        precondition(QRRenderer.image(for: "https://example.org") == nil)
        for suffix in ["", "token&extra=1", "token fragment", "token#fragment", "token%20"] {
            precondition(QRRenderer.image(for: "tg://login?token=" + suffix) == nil)
        }
        print("Native startup lock: duplicate instance rejected, lock released after exit OK")
        print("Native settings window: opens and reopens the same retained window OK")
        print("Native manual filter: shared controls, pause and safe legacy preference migration OK")
        print("Native optional modes: strict ON/OFF, child process output and timeout, effective state and secret separation OK")
        print("Native checks: split Unicode IPC, invalid frames, config persistence and secret separation OK")
        print("Native QR rendering: generated image decodes to the exact login URI OK")
    }
}
