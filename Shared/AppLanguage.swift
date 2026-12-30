import Foundation
import Observation

/// Язык интерфейса приложения и клавиатуры. Он не связан ни с языком распознавания речи, ни с раскладкой клавиатуры.
nonisolated enum AppLanguage: String, CaseIterable, Identifiable {
    case kk, ru, en

    static let key = "interfaceLanguage"
    /// Приложение для казахоязычных: язык iPhone вне этих трёх даёт казахский.
    static let fallback = AppLanguage.kk

    var id: Self { self }

    /// Название на самом языке, чтобы его находили, даже если интерфейс открыт на чужом.
    var name: String {
        switch self {
        case .kk: "Қазақша"
        case .ru: "Русский"
        case .en: "English"
        }
    }

    var locale: Locale { Locale(identifier: rawValue) }

    /// Первый язык из списка языков iPhone, который у нас есть.
    static func system(preferred: [String] = Locale.preferredLanguages) -> AppLanguage {
        for identifier in preferred {
            if let code = Locale(identifier: identifier).language.languageCode?.identifier, let language = AppLanguage(rawValue: code) {
                return language
            }
        }
        return fallback
    }

    /// Строки этого языка из пакета, независимо от языка iOS.
    var bundle: Bundle {
        Bundle.main.path(forResource: rawValue, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }
}

/// Выбранный язык лежит в App Group: меняет его приложение, а читает ещё и клавиатура.
/// Пока выбора нет, берётся язык iPhone, поэтому при первом запуске ничего сохранять не нужно.
/// Пишется только с главного потока, читать можно откуда угодно: значение одно из трёх, поэтому гонка безвредна.
@Observable
nonisolated final class Interface: @unchecked Sendable {
    static let shared = Interface()

    private let store: UserDefaults

    private(set) var language: AppLanguage

    init(store: UserDefaults = UserDefaults(suiteName: "group.kz.rlufe.diktovka") ?? .standard) {
        self.store = store
        language = Self.read(store)
    }

    /// Выбор пользователя.
    func select(_ language: AppLanguage) {
        store.set(language.rawValue, forKey: AppLanguage.key)
        self.language = language
    }

    /// Клавиатуре язык мог сменить другой процесс.
    func reload() {
        let stored = Self.read(store)
        if stored != language { language = stored }
    }

    private static func read(_ store: UserDefaults) -> AppLanguage {
        store.string(forKey: AppLanguage.key).flatMap(AppLanguage.init) ?? .system()
    }
}

extension BinaryInteger {
    /// Размер файла с единицами на языке интерфейса, а не iPhone: «463 МБ», «463 MB».
    nonisolated var fileSize: String {
        Int64(self).formatted(.byteCount(style: .file).locale(Interface.shared.language.locale))
    }
}

/// Строка на языке интерфейса для того, что не `Text`: ошибки, названия, подписи для VoiceOver.
/// Читает `Interface.shared`, поэтому вид, который её вызывает, обновится при смене языка.
nonisolated func tr(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: Interface.shared.language.bundle)
}
