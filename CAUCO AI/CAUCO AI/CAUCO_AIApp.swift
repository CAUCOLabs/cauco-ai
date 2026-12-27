//
//  CAUCO_AIApp.swift
//  CAUCO AI
//
//  Created by Claudio Valenzuela on 20.12.2026.
//

import SwiftUI
import SwiftData
import FoundationModels

@main
struct CAUCO_AIApp: App {
    private let container: ModelContainer
    @State private var settings: AppSettings
    @State private var sessionManager: FoundationModelSessionManager

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _sessionManager = State(initialValue: FoundationModelSessionManager(settings: settings))
        do { container = try ConversationPersistence.makeContainer() }
        catch { fatalError("Unable to create conversation store: \(error)") }
    }

    var body: some Scene {
        WindowGroup {
            ContentView(modelContext: container.mainContext, settings: settings, sessionManager: sessionManager)
        }
        Settings { SettingsView(settings: settings, model: .default) }
    }
}
