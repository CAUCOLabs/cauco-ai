import Foundation
import FoundationModels

enum FragmentProcessingState: Equatable { case pending, processed, skipped, failed(String) }
struct FragmentCoverage: Equatable {
    let total: Int
    var states: [Int64: FragmentProcessingState]
    var processed: Int { states.values.filter { if case .processed = $0 { return true }; return false }.count }
    var complete: Bool { total > 0 && processed == total }
}

struct DocumentAnalysisCoordinator {
    struct Progress: Equatable { let processed: Int; let total: Int; let failed: Int; let cancelled: Bool }
    static func estimatedTokens(_ text: String) -> Int { max(1, (text.utf8.count + 3) / 4) }
    static func admitted(_ fragments: [IndexedFragment], availableTokens: Int) -> [IndexedFragment] {
        var used = 0; var result: [IndexedFragment] = []
        for fragment in fragments { let cost = estimatedTokens(fragment.content) + 32; guard used + cost <= availableTokens else { continue }; result.append(fragment); used += cost }
        return result
    }
    static func sourceText(_ fragment: IndexedFragment) -> String {
        "\n\n[Source: \(fragment.filename)\(fragment.sourcePath.map { " / \($0)" } ?? ""), fragment \(fragment.fragmentIndex + 1)]\n\(fragment.content)\n[End Source]"
    }
    static func coverage(for fragments: [IndexedFragment]) -> FragmentCoverage { FragmentCoverage(total: fragments.count, states: Dictionary(uniqueKeysWithValues: fragments.map { ($0.id, .pending) })) }

    @MainActor
    static func analyzeExhaustively(_ fragments: [IndexedFragment], session: FoundationModelSessionManager, conversationID: UUID, onProgress: @escaping (Progress) -> Void) async -> (coverage: FragmentCoverage, answer: String) {
        var coverage = coverage(for: fragments); var output = ""; var failures = 0
        for fragment in fragments {
            if Task.isCancelled { onProgress(Progress(processed: coverage.processed, total: fragments.count, failed: failures, cancelled: true)); return (coverage, output) }
            do {
                var response = ""
                let prompt = "Exhaustive document analysis fragment. Preserve source reference [(fragment.filename), fragment (fragment.fragmentIndex + 1)]. Analyze only this fragment and return concise findings for later aggregation:\n\(fragment.content)"
                try await session.streamResponse(for: conversationID, prompt: prompt) { response = $0 }
                output += "\n[Source: \(fragment.filename), fragment \(fragment.fragmentIndex + 1)]\n\(response)"
                coverage.states[fragment.id] = .processed
            } catch { failures += 1; coverage.states[fragment.id] = .failed(error.localizedDescription) }
            onProgress(Progress(processed: coverage.processed, total: fragments.count, failed: failures, cancelled: false))
        }
        return (coverage, output)
    }
}
