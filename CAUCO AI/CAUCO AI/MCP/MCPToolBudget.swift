import Foundation
import FoundationModels

struct MCPToolBudget: Sendable {
    let contextSize: Int
    let schemaTokenBudget: Int
    let maximumToolCount: Int

    init(model: SystemLanguageModel = .default, fraction: Double = 0.15, maximumToolCount: Int = 5) {
        contextSize = model.contextSize
        schemaTokenBudget = Int(Double(contextSize) * fraction)
        self.maximumToolCount = maximumToolCount
    }
    init(contextSize: Int, fraction: Double = 0.15, maximumToolCount: Int = 5) {
        self.contextSize = contextSize; schemaTokenBudget = Int(Double(contextSize) * fraction); self.maximumToolCount = maximumToolCount
    }

    func validate(toolCount: Int, schemaTokens: Int) throws {
        guard toolCount <= maximumToolCount else { throw MCPToolBudgetError.tooManyTools(toolCount, maximumToolCount) }
        guard schemaTokens <= schemaTokenBudget else { throw MCPToolBudgetError.budgetExceeded(schemaTokens, schemaTokenBudget) }
    }
}

enum MCPToolBudgetError: Error, Equatable, LocalizedError {
    case tooManyTools(Int, Int)
    case budgetExceeded(Int, Int)
    var errorDescription: String? {
        switch self { case .tooManyTools(let count, let max): "Selected (count) MCP tools; maximum is (max)."; case .budgetExceeded(let used, let budget): "MCP tool schemas use (used) tokens; budget is (budget)." }
    }
}
