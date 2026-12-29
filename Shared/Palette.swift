import SwiftUI

extension Color {
    /// Оранжевая заливка с иконки и тёмный знак на ней, одинаковые в обеих темах.
    static let flame = Color(red: 1, green: 0.54, blue: 0.12), onFlame = Color(red: 0.06, green: 0.07, blue: 0.09)
}

extension UIColor {
    /// Оранжевый для текста: в светлой теме темнее, чтобы читался.
    static let voice = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0.54, blue: 0.12, alpha: 1) : UIColor(red: 0.7, green: 0.31, blue: 0, alpha: 1) }
}
