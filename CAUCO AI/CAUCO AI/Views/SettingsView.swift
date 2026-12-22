import SwiftUI
import FoundationModels

struct SettingsView: View {
    @Bindable var settings: AppSettings
    let model: SystemLanguageModel
    @State private var mcpState = MCPDevelopmentState.shared
    var body: some View {
        TabView {
            Form { Picker("Response language", selection: $settings.responseLanguage) { ForEach(ResponseLanguage.allCases) { Text($0.label).tag($0) } }; Button("Restore Defaults") { settings.restoreDefaults() } }.tabItem { Label("General", systemImage: "gear") }
            Form { Picker("Appearance", selection: $settings.appearance) { ForEach(AppearanceMode.allCases) { Text($0.rawValue.capitalized).tag($0) } }; HStack { Text("Text size"); Slider(value: $settings.textSize, in: 12...24, step: 1); Text("\(Int(settings.textSize))") } }.tabItem { Label("Appearance", systemImage: "paintbrush") }
            Form { LabeledContent("Availability", value: model.isAvailable ? "Available" : "Unavailable"); LabeledContent("Context capacity", value: "\(model.contextSize) tokens"); Picker("Temperature", selection: $settings.temperature) { Text("Default").tag(Double?.none); Text("0.2").tag(Double?(0.2)); Text("0.7").tag(Double?(0.7)); Text("1.0").tag(Double?(1.0)) }; Stepper("Generation reservation: \(settings.generationReservation)", value: $settings.generationReservation, in: 128...4096, step: 128); TextField("Custom assistant instructions", text: $settings.customInstructions, axis: .vertical).lineLimit(4...8); Text("Applies to new or reconstructed sessions.").font(.caption).foregroundStyle(.secondary) }.tabItem { Label("Model", systemImage: "cpu") }
            Form { Text("CAUCO AI processes conversations and attachments locally using SwiftData and Apple Foundation Models. Conversation data is stored in the app's local SwiftData store and removed when its conversation is deleted.").textSelection(.enabled) }.tabItem { Label("Privacy", systemImage: "lock") }
            Form { Text("CAUCO AI").font(.title2); Text("CAUCOLabs"); Text("Version 1.0 (1)"); Text("Powered by Apple Foundation Models"); Text("Licensed under Apache 2.0").foregroundStyle(.secondary) }.tabItem { Label("About", systemImage: "info.circle") }
            #if DEBUG
            Form {
                Toggle("Enabled", isOn: Binding(get: { mcpState.serverConfiguration?.enabled ?? true }, set: { value in mcpState.manager.updateDevelopmentConfiguration(enabled: value, autoConnect: nil) }))
                Toggle("Connect automatically", isOn: Binding(get: { mcpState.serverConfiguration?.autoConnect ?? false }, set: { value in mcpState.manager.updateDevelopmentConfiguration(enabled: nil, autoConnect: value) }))
                LabeledContent("Status", value: mcpState.status)
                HStack { Button(mcpState.status == "Connected" ? "Disconnect" : "Connect") { Task { if mcpState.status == "Connected" { await mcpState.disconnect() } else { await mcpState.connect() } } }; Button("Reconnect") { Task { try? await mcpState.manager.reconnect() } }; if mcpState.isConnecting { ProgressView() } }
                TextField("HTTP MCP endpoint", text: $mcpState.httpEndpoint)
                Button("Connect HTTP MCP server") { Task { await mcpState.connectHTTP() } }
                if !mcpState.discoveredNames.isEmpty {
                    Text("Discovered tools").font(.headline)
                    ForEach(mcpState.catalog) { tool in
                        Toggle(tool.name, isOn: Binding(get: { mcpState.selectedNames.contains(tool.name) }, set: { value in Task { await mcpState.setSelection(tool.name, isSelected: value) } }))
                    }
                    LabeledContent("Selected", value: "\(mcpState.selectedNames.count) / 5")
                    LabeledContent("Schema tokens", value: "\(mcpState.schemaTokens) / \(mcpState.budgetTokens)")
                }
                if let error = mcpState.error { Text(error).foregroundStyle(.red) }
                Text("Development-only in-memory MCP tools. Explicit selection and authorization are required.").font(.caption).foregroundStyle(.secondary)
            }.tabItem { Label("MCP (Dev)", systemImage: "network") }
            #endif
        }.padding(20).frame(width: 560, height: 360).preferredColorScheme(settings.appearance == .system ? nil : settings.appearance == .dark ? .dark : .light)
    }
}
