import AudioToolbox
import UIKit

/// Переключатели стоят в приложении, а читает их клавиатура, поэтому хранятся в App Group. Всё включено, пока не выключат.
enum KeyboardSettings {
    static let sound = "keySound", haptic = "keyHaptic", autocorrection = "autocorrection"
    static let store = UserDefaults(suiteName: "group.kz.rlufe.diktovka") ?? .standard

    static func isOn(_ key: String) -> Bool { store.object(forKey: key) as? Bool ?? true }
}

/// Отклик клавиш.
enum Feedback {
    enum Sound: SystemSoundID {
        // Те же звуки, что у клавиатуры iOS: буква, удаление, служебная клавиша.
        case letter = 1104, delete = 1155, modifier = 1156
    }

    static func click(_ sound: Sound = .letter) { AudioServicesPlaySystemSound(sound.rawValue) }

    /// Не `playInputClick`: он молчит, если щелчки выключены в настройках iOS, а здесь свой переключатель.
    static func play(_ sound: Sound, haptic: UIImpactFeedbackGenerator) {
        if KeyboardSettings.isOn(KeyboardSettings.sound) { click(sound) }
        if KeyboardSettings.isOn(KeyboardSettings.haptic) {
            haptic.impactOccurred()
            haptic.prepare()
        }
    }
}
