import UIKit

/// Что клавиатура делает в этом поле.
nonisolated enum FieldMode: Equatable {
    /// Подсказки, исправление и запоминание слов.
    case full
    /// Поле поиска: подсказки есть, но слово само не меняется и слова не запоминаются.
    case suggestionsOnly
    /// Адреса, пароли, коды и поля, которые просят не исправлять: ничего не подсказываем и не запоминаем.
    case off

    /// Поле поиска узнаём по клавиатуре `.webSearch` или по клавише «Найти» (`.search`, `.google`, `.yahoo`).
    /// `autocorrectionType == .no` ставят и в полях логинов и кодов, поэтому сам по себе он подсказки не включает.
    init(keyboardType: UIKeyboardType?, returnKey: UIReturnKeyType?, autocorrection: UITextAutocorrectionType?,
         isSecure: Bool?, contentType: UITextContentType?) {
        let sensitive: [UITextContentType] = [.password, .newPassword, .oneTimeCode, .username, .emailAddress, .URL]
        if isSecure == true || [.emailAddress, .URL].contains(keyboardType ?? .default) || contentType.map(sensitive.contains) == true {
            self = .off
        } else if keyboardType == .webSearch || [.search, .google, .yahoo].contains(returnKey ?? .default) {
            self = .suggestionsOnly
        } else {
            self = autocorrection == .no ? .off : .full
        }
    }
}
