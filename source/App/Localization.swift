import Foundation

enum AppLanguage: String {
    case english = "en"
    case russian = "ru"

    static var current: AppLanguage = .english

    static func read(from file: URL?) -> AppLanguage {
        guard let file, let handle = try? FileHandle(forReadingFrom: file) else { return .english }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 8), data.count < 8 else { return .english }
        return AppLanguage(rawValue: String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)) ?? .english
    }
}

/// Keep both forms for status and history entries so switching language does
/// not require reconnecting or translating user-supplied names and messages.
struct AppText: Equatable, ExpressibleByStringLiteral {
    let english: String
    let russian: String
    var text: String { AppLanguage.current == .russian ? russian : english }
    var isEmpty: Bool { english.isEmpty }

    private static let translations: [String: String] = {
        let url = Bundle.main.url(forResource: "ru", withExtension: "json")
            ?? Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("ru.json")
        guard let url,
              let bytes = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode([String: String].self, from: bytes) else { return [:] }
        return table
    }()
    private static let placeholder = try! NSRegularExpression(pattern: #"\{([0-9]+)\}"#)

    init(english: String, russian: String) {
        self.english = english
        self.russian = russian
    }

    init(verbatim value: String) { self.init(english: value, russian: value) }
    init(stringLiteral value: String) { self.init(key: value, arguments: []) }
    init(_ key: String, _ arguments: Any...) { self.init(key: key, arguments: arguments) }
    init(key: String, arguments: [Any]) {
        let translation = Self.translations[key] ?? key
        guard !arguments.isEmpty else { self.init(english: key, russian: translation); return }
        let values = arguments.map { $0 as? AppText ?? AppText(verbatim: String(describing: $0)) }
        self.init(english: Self.format(key, values.map(\.english)),
                  russian: Self.format(translation, values.map(\.russian)))
    }

    private static func format(_ template: String, _ values: [String]) -> String {
        let source = template as NSString
        let result = NSMutableString(string: template)
        // Ranges come from the template. Braces inside inserted values stay literal.
        for match in placeholder.matches(in: template, range: NSRange(location: 0, length: source.length)).reversed() {
            if let index = Int(source.substring(with: match.range(at: 1))), values.indices.contains(index) {
                result.replaceCharacters(in: match.range, with: values[index])
            }
        }
        return result as String
    }

    static func field(_ key: String, in event: [String: Any], fallback: AppText = "") -> AppText {
        guard let value = event[key] as? String else { return fallback }
        let translations = event["localizations"] as? [String: [String: String]]
        return AppText(english: value, russian: translations?["ru"]?[key] ?? value)
    }
}

func localized(_ key: String, _ arguments: Any...) -> String {
    AppText(key: key, arguments: arguments).text
}
