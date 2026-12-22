import SwiftUI
import FoundationModels

struct SettingsView: View {
    @Bindable var settings: AppSettings
    let model: SystemLanguageModel
    let mcpManager: MCPServerManager
    var body: some View {
        TabView {
            Form { Picker("Response language", selection: $settings.responseLanguage) { ForEach(ResponseLanguage.allCases) { Text($0.label).tag($0) } }; Button("Restore Defaults") { settings.restoreDefaults() } }.tabItem { Label("General", systemImage: "gear") }
            Form { Picker("Appearance", selection: $settings.appearance) { ForEach(AppearanceMode.allCases) { Text($0.rawValue.capitalized).tag($0) } }; HStack { Text("Text size"); Slider(value: $settings.textSize, in: 12...24, step: 1); Text("\(Int(settings.textSize))") } }.tabItem { Label("Appearance", systemImage: "paintbrush") }
            Form { LabeledContent("Availability", value: model.isAvailable ? "Available" : "Unavailable"); LabeledContent("Context capacity", value: "\(model.contextSize) tokens"); Picker("Temperature", selection: $settings.temperature) { Text("Default").tag(Double?.none); Text("0.2").tag(Double?(0.2)); Text("0.7").tag(Double?(0.7)); Text("1.0").tag(Double?(1.0)) }; Stepper("Generation reservation: \(settings.generationReservation)", value: $settings.generationReservation, in: 128...4096, step: 128); TextField("Custom assistant instructions", text: $settings.customInstructions, axis: .vertical).lineLimit(4...8); Text("Applies to new or reconstructed sessions.").font(.caption).foregroundStyle(.secondary) }.tabItem { Label("Model", systemImage: "cpu") }
            Form { Text("CAUCO AI processes conversations and attachments locally using SwiftData and Apple Foundation Models. Conversation data is stored in the app's local SwiftData store and removed when its conversation is deleted.").textSelection(.enabled) }.tabItem { Label("Privacy", systemImage: "lock") }
            Form { Text("CAUCO AI").font(.title2); Text("CAUCOLabs"); Text("Version 1.0 (1)"); Text("Powered by Apple Foundation Models"); Text("Licensed under Apache 2.0").foregroundStyle(.secondary) }.tabItem { Label("About", systemImage: "info.circle") }
            MCPServerManagerView(manager: mcpManager).tabItem { Label("MCP Servers", systemImage: "network") }
        }.padding(20).frame(width: 560, height: 360).preferredColorScheme(settings.appearance == .system ? nil : settings.appearance == .dark ? .dark : .light)
    }
}
