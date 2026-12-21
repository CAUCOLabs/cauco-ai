import Foundation
import FoundationModels

@Generable
struct CalculatorArguments: Sendable {
    @Guide(description: "A complete mathematical expression using numbers, +, -, *, /, parentheses, and decimals") var expression: String
    init(expression: String) { self.expression = expression }
}

enum CalculatorError: Error, Equatable, LocalizedError {
    case expressionTooLong, nestingTooDeep, malformedExpression, divisionByZero, nonFiniteResult
    var errorDescription: String? {
        switch self { case .expressionTooLong: "Calculator expression is too long."; case .nestingTooDeep: "Calculator expression nesting is too deep."; case .malformedExpression: "Calculator expression is malformed."; case .divisionByZero: "Division by zero is not allowed."; case .nonFiniteResult: "Calculator result is not finite." }
    }
}

struct CalculatorTool: Tool {
    typealias Arguments = CalculatorArguments; typealias Output = String
    let name = "calculator"
    let description = "Evaluates a complete mathematical expression deterministically. Supports +, -, *, /, parentheses, and decimals."
    let onExecution: (@Sendable (String, String) -> Void)?
    init(onExecution: (@Sendable (String, String) -> Void)? = nil) { self.onExecution = onExecution }
    func call(arguments: CalculatorArguments) async throws -> String {
        let result: String
        do { var parser = try ArithmeticParser(arguments.expression); result = String(try parser.parse()) }
        catch let error as CalculatorError { result = error.localizedDescription }
        catch { result = CalculatorError.malformedExpression.localizedDescription }
        onExecution?(arguments.expression, result); return result
    }
}

private struct ArithmeticParser {
    private static let maxLength = 1_024, maxDepth = 64
    private let chars: [Character]; private var index = 0; private var depth = 0
    init(_ source: String) throws {
        guard source.count <= Self.maxLength else { throw CalculatorError.expressionTooLong }
        chars = Array(source.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "−", with: "-"))
    }
    mutating func parse() throws -> Double { let value = try parseExpression(); skipWhitespace(); guard index == chars.count else { throw CalculatorError.malformedExpression }; guard value.isFinite else { throw CalculatorError.nonFiniteResult }; return value }
    private mutating func parseExpression() throws -> Double { var value = try parseTerm(); while true { skipWhitespace(); guard let op = peek(), op == "+" || op == "-" else { return value }; index += 1; let rhs = try parseTerm(); value = op == "+" ? value + rhs : value - rhs; guard value.isFinite else { throw CalculatorError.nonFiniteResult } } }
    private mutating func parseTerm() throws -> Double { var value = try parseUnary(); while true { skipWhitespace(); guard let op = peek(), op == "*" || op == "/" else { return value }; index += 1; let rhs = try parseUnary(); if op == "/" { guard rhs != 0 else { throw CalculatorError.divisionByZero }; value /= rhs } else { value *= rhs }; guard value.isFinite else { throw CalculatorError.nonFiniteResult } } }
    private mutating func parseUnary() throws -> Double { skipWhitespace(); if let op = peek(), op == "+" || op == "-" { index += 1; let value = try parseUnary(); return op == "-" ? -value : value }; return try parsePrimary() }
    private mutating func parsePrimary() throws -> Double { skipWhitespace(); if peek() == "(" { index += 1; depth += 1; guard depth <= Self.maxDepth else { throw CalculatorError.nestingTooDeep }; let value = try parseExpression(); skipWhitespace(); guard peek() == ")" else { throw CalculatorError.malformedExpression }; index += 1; depth -= 1; return value }; return try parseNumber() }
    private mutating func parseNumber() throws -> Double { skipWhitespace(); let start = index; var hasDigit = false; while let c = peek(), c.isNumber { hasDigit = true; index += 1 }; if peek() == "." { index += 1; while let c = peek(), c.isNumber { hasDigit = true; index += 1 } }; guard hasDigit, let value = Double(String(chars[start..<index])), value.isFinite else { throw CalculatorError.malformedExpression }; return value }
    private mutating func skipWhitespace() { while let c = peek(), c.isWhitespace { index += 1 } }
    private func peek() -> Character? { index < chars.count ? chars[index] : nil }
}
