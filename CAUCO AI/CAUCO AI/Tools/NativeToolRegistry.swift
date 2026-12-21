import Foundation
import FoundationModels

enum NativeToolRegistry {
    static func tools(onCalculatorExecution: (@Sendable (String, String) -> Void)? = nil) -> [any Tool] {
        [CalculatorTool(onExecution: onCalculatorExecution)]
    }
}
