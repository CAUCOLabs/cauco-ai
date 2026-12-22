import Testing
import Foundation
import FoundationModels
@testable import CAUCO_AI

struct CAUCO_AITests {
    @Test func calculatorExecutesOnlySupportedFiniteOperations() async throws {
        let tool = CalculatorTool()
        #expect(try await tool.call(arguments: CalculatorArguments(expression: "(2 + 3) * 4")) == "20.0")
        #expect(try await tool.call(arguments: CalculatorArguments(expression: "1 / 0")) == "Division by zero is not allowed.")
    }

    @Test func nativeToolRegistryContainsOnlyExplicitCalculatorTool() {
        #expect(NativeToolRegistry.tools().map(\.name) == ["calculator"])
    }

    @Test @MainActor func foundationModelSessionsAreIndependentAndReleasable() throws {
        let manager = FoundationModelSessionManager()
        let first = UUID(); let second = UUID()
        try manager.createSession(for: first)
        try manager.createSession(for: second)
        #expect(manager.retainedSessionCount == 2)
        try manager.releaseSession(for: first)
        #expect(!manager.hasSession(for: first))
        #expect(manager.hasSession(for: second))
    }
}
