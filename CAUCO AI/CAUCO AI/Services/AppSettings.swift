import Foundation
import Observation

enum ResponseLanguage: String, CaseIterable, Identifiable { case automatic, english, spanish, finnish; var id: String { rawValue }; var label: String { rawValue.capitalized } }
enum AppearanceMode: String, CaseIterable, Identifiable { case system, light, dark; var id: String { rawValue } }

@Observable
final class AppSettings {
    private let defaults: UserDefaults
    var responseLanguage: ResponseLanguage { didSet { defaults.set(responseLanguage.rawValue, forKey: "responseLanguage") } }
    var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    var textSize: Double { didSet { defaults.set(min(max(textSize, 12), 24), forKey: "textSize") } }
    var temperature: Double? { didSet { defaults.set(temperature, forKey: "temperature") } }
    var generationReservation: Int { didSet { defaults.set(min(max(generationReservation, 128), 4096), forKey: "generationReservation") } }
    var customInstructions: String { didSet { defaults.set(customInstructions, forKey: "customInstructions") } }
    init(defaults: UserDefaults = .standard) { self.defaults = defaults; responseLanguage = ResponseLanguage(rawValue: defaults.string(forKey: "responseLanguage") ?? "automatic") ?? .automatic; appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "system") ?? .system; textSize = min(max(defaults.object(forKey: "textSize") as? Double ?? 15, 12), 24); temperature = defaults.object(forKey: "temperature") as? Double; generationReservation = min(max(defaults.object(forKey: "generationReservation") as? Int ?? 512, 128), 4096); customInstructions = defaults.string(forKey: "customInstructions") ?? "" }
    func restoreDefaults() { responseLanguage = .automatic; appearance = .system; textSize = 15; temperature = nil; generationReservation = 512; customInstructions = "" }
    var languageInstruction: String { responseLanguage == .automatic ? "" : "Respond in \(responseLanguage == .spanish ? "Spanish" : responseLanguage == .finnish ? "Finnish" : "English") unless the user explicitly requests another language." }
}
