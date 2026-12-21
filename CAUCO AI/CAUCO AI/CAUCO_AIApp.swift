//
//  CAUCO_AIApp.swift
//  CAUCO AI
//
//  Created by Claudio Valenzuela on 20.12.2026.
//

import SwiftUI
import SwiftData

@main
struct CAUCO_AIApp: App {
    private let container: ModelContainer

    init() {
        do { container = try ConversationPersistence.makeContainer() }
        catch { fatalError("Unable to create conversation store: \(error)") }
    }

    var body: some Scene {
        WindowGroup {
            ContentView(modelContext: container.mainContext)
        }
    }
}
