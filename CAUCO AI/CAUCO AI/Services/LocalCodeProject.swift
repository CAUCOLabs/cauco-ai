import Foundation
import FoundationModels

@Generable
struct CodeProjectPlan {
    @Guide(description: "True only for a request to create the listed files, not for questions, review or editing.")
    var create: Bool
    @Guide(description: "Concise common contract: data names and types, examples, dependencies, expected output and CLI. No code.")
    var contract: String
}

@Generable
struct SourceEdit {
    @Guide(description: "One exact original TypeScript line without the line number.")
    var original: String
    @Guide(description: "Corrected source line with the same intent. Never disable checks.")
    var replacement: String
}

@Generable
struct CompilerRepair {
    @Guide(description: "Minimal fixes for the reported diagnostics.", .maximumCount(8))
    var edits: [SourceEdit]

    func applying(to source: String) -> String? {
        var lines = source.components(separatedBy: "\n")
        var changes: [Int: String] = [:]
        for edit in edits {
            let old = edit.original.trimmingCharacters(in: .whitespaces)
            let new = edit.replacement.trimmingCharacters(in: .whitespaces)
            let matches = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces) == old }
            guard !old.isEmpty, !new.isEmpty, matches.count == 1, let index = matches.first,
                  changes[index] == nil, !new.contains(where: \.isNewline), !new.hasPrefix("//") else { return nil }
            changes[index] = String(lines[index].prefix(while: \.isWhitespace)) + new
        }
        for (index, line) in changes { lines[index] = line }
        let fixed = lines.joined(separator: "\n")
        return fixed == source ? nil : fixed
    }
}

@Generable
struct ProjectFinding {
    @Guide(description: "Exact verbatim quote from the user request for a missing requirement, or the exact faulty code line for a concrete bug.")
    var evidence: String
    @Guide(description: "Explain the specific failure tied to that quote. No invented requirements.")
    var problem: String
}

@Generable
struct ProjectReview {
    @Guide(description: "Only proven errors. Return [] when there are none. No suggestions.", .maximumCount(3))
    var findings: [ProjectFinding]
    @Guide(description: "Brief actual usage, input and output example.")
    var usage: String

    func grounded(request: String, source: String) -> FileReview {
        let defects = findings.compactMap { finding -> String? in
            let quote = finding.evidence.trimmingCharacters(in: .whitespacesAndNewlines)
            let exactLine = source.split(whereSeparator: \.isNewline).contains {
                $0.trimmingCharacters(in: .whitespaces) == quote
            }
            guard !quote.isEmpty, request.contains(quote) || exactLine else { return nil }
            return finding.problem
        }
        return FileReview(defects: defects, usage: usage)
    }
}

struct FileReview {
    var defects: [String]
    var usage: String
}

@MainActor
struct LocalCodeProject {
    static func targets(_ input: String) -> [String] {
        let pattern = #"(?i)(?<![\w./\\-])[\w-][\w.-]*\.(?:py|ts|md)(?!\w|\.\w)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var names: [String] = []
        for match in regex.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
            let name = (input as NSString).substring(with: match.range)
            if !names.contains(name) { names.append(name) }
        }
        let lower = names.map { $0.lowercased() }
        guard !names.isEmpty, names.count <= 8, Set(lower).count == names.count,
              lower.contains(where: { !$0.hasSuffix(".md") }),
              lower.allSatisfy({ !$0.contains("..") && (!$0.hasSuffix(".md") || $0 == "readme.md") }),
              input.range(of: #"\b(zip|pdf|html|rtf|xlsx|docx)\b"#, options: [.regularExpression, .caseInsensitive]) == nil
        else { return [] }
        return names.filter { !$0.lowercased().hasSuffix(".md") } + names.filter { $0.lowercased().hasSuffix(".md") }
    }

    // Scope only unambiguous numbered lists. Keep the introduction and shared rules.
    static func requirements(_ request: String, for file: String, files: [String]) -> String {
        let lines = request.components(separatedBy: .newlines)
        let headings = lines.indices.compactMap { i -> (Int, String)? in
            let name = lines[i].trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"^\d+[.)]\s+"#, with: "", options: .regularExpression)
            guard files.contains(name), name != lines[i].trimmingCharacters(in: .whitespaces) else { return nil }
            return (i, name)
        }
        guard headings.count == files.count, Set(headings.map { $0.1 }) == Set(files),
              let first = headings.first, let last = headings.last,
              let index = headings.firstIndex(where: { $0.1 == file }),
              let common = lines.indices.first(where: { i in
                  i > last.0 && lines[i].range(of: #"(?i)^\s*(requisitos generales|general requirements)\s*:"#,
                                               options: .regularExpression) != nil
              }) else { return request }
        let end = index + 1 < headings.count ? headings[index + 1].0 : common
        return (lines[..<first.0] + lines[headings[index].0..<end] + lines[common...]).joined(separator: "\n")
    }

    // Carry explicit declaration names into generation and check them before model review.
    static func requiredSyntax(_ spec: String, file: String) -> [String] {
        let python = file.lowercased().hasSuffix(".py")
        guard python || file.lowercased().hasSuffix(".ts") else { return [] }
        var required: [String] = []
        let pattern = python ? #"\b(?i:dataclass)\s+([A-Z]\w*)\b"#
            : #"\b(?i:interfaces?)\s+([A-Z]\w*(?:\s*(?:,|y\b|and\b)\s*[A-Z]\w*)*)"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            for match in regex.matches(in: spec, range: NSRange(spec.startIndex..., in: spec)) {
                let names = (spec as NSString).substring(with: match.range(at: 1))
                if python { required += ["@dataclass", "class " + names] }
                else {
                    for name in names.split(whereSeparator: { $0.isWhitespace || $0 == "," })
                        where name.first?.isUppercase == true {
                        required.append("interface " + name)
                    }
                }
            }
        }
        if python && spec.range(of: #"(?i)\b(bloque main ejecutable|executable main block)\b"#, options: .regularExpression) != nil {
            required.append("__main__")
        }
        return required
    }

    static func runInstructions(files: [String], spanish: Bool) -> String {
        var commands: [String] = []
        for file in files {
            if file.lowercased().hasSuffix(".py") {
                commands.append("python3 \(file)")
            } else if file.lowercased().hasSuffix(".ts") {
                if !commands.contains(where: { $0.hasPrefix("export PATH=") }) {
                    commands.append(#"export PATH="$HOME/Library/Application Support/CAUCO AI/toolchain/node_modules/.bin:$PATH""#)
                }
                commands.append("tsc --target ES2020 --module commonjs \(file)")
                commands.append("node \(file.dropLast(3)).js")
            }
        }
        let heading = spanish ? "Compilación y ejecución" : "Build and run"
        return "## \(heading)\n\n```sh\n" + commands.joined(separator: "\n") + "\n```"
    }

    static func readmeIssues(_ source: String, files: [String]) -> [String] {
        var issues = files.filter { !source.contains($0) }.map { "Missing filename " + $0 }
        let lower = source.lowercased().split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("```") && !$0.hasPrefix("~~~") }
        for (topic, pattern) in [
            ("description", #"descrip|proyecto|project|overview|introduc"#),
            ("file structure", #"estructura|structure|files|archivos"#),
            ("input example", #"entrada|input"#), ("output example", #"salida|output"#),
            ("validation", #"valida|errores|errors"#)
        ] {
            let populated = lower.indices.contains { i in
                let line = lower[i]
                guard line.range(of: pattern, options: .regularExpression) != nil else { return false }
                if !line.hasPrefix("#"), line.split(separator: " ").count >= 2 { return true }
                return i + 1 < lower.count && !lower[i + 1].hasPrefix("#") && !lower[i + 1].isEmpty
            }
            if !populated { issues.append("Missing content for " + topic) }
        }
        for file in files {
            let name = NSRegularExpression.escapedPattern(for: file)
            let commands = file.lowercased().hasSuffix(".py")
                ? [#"python3?\s+"# + name]
                : [#"tsc\b[^\n]*"# + name, #"node\s+(?:[\w./-]+/)?"# + NSRegularExpression.escapedPattern(for: String(file.dropLast(3))) + #"\.js"#]
            if commands.contains(where: { source.range(of: $0, options: .regularExpression) == nil }) {
                issues.append("Include exact run/build commands for " + file)
            }
        }
        return issues
    }

    static func pairedDemo(_ files: [String], request: String) -> Bool {
        let code = files.filter { !$0.lowercased().hasSuffix(".md") }
        guard code.count == 2, Set(code.map { ($0 as NSString).deletingPathExtension }).count == 1 else { return false }
        return request.range(of: #"(?i)\b(demo|demostración|ejecutable|example[s]?|ejemplos?)\b"#, options: .regularExpression) != nil
    }

    struct Demo: Equatable {
        let input: String
        let output: String

        init?(_ text: String) {
            guard text.utf8.count <= 4096,
                  let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let input = object["input"], let output = object["output"],
                  !(input is NSNull), !(output is NSNull) else { return nil }
            func canonical(_ value: Any) -> String? {
                guard let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]) else { return nil }
                return String(decoding: bytes, as: UTF8.self)
            }
            guard let x = canonical(input), let y = canonical(output),
                  !["[]", "{}", "\"\""].contains(x), !["[]", "{}", "\"\""].contains(y) else { return nil }
            self.input = x
            self.output = y
        }

        var typeScriptRunner: String {
            """

            const demoInput = \(input);
            const demoOutput = analyze(demoInput);
            console.log(JSON.stringify({input: demoInput, output: demoOutput}));

            """
        }

        func markdown(spanish: Bool) -> String {
            let headings = spanish ? ["Entrada de ejemplo", "Salida comprobada"] : ["Example input", "Verified output"]
            return zip(headings, [input, output]).map { title, value in
                "## \(title)\n\n```json\n\(value)\n```"
            }.joined(separator: "\n\n")
        }
    }

    static let pythonRunner = """


    if __name__ == "__main__":
        import json
        from dataclasses import asdict, is_dataclass
        def encode_value(value):
            if is_dataclass(value):
                return asdict(value)
            if hasattr(value, "isoformat"):
                return value.isoformat()
            raise TypeError("Unsupported demo value")
        demo_input = sample_data()
        demo_output = analyze(demo_input)
        print(json.dumps({"input": demo_input, "output": demo_output}, default=encode_value, ensure_ascii=False, allow_nan=False))

    """

    // Use only compiler-suggested identifiers at the exact UTF-16 diagnostic location.
    static func fixIdentifiers(_ source: String, diagnostics: String) -> String? {
        let pattern = #"source\.ts\((\d+),(\d+)\): error TS2552: Cannot find name '([A-Za-z_$][\w$]*)'\. Did you mean '([A-Za-z_$][\w$]*)'\?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        var lines = source.components(separatedBy: "\n")
        for match in regex.matches(in: diagnostics, range: NSRange(diagnostics.startIndex..., in: diagnostics)).reversed() {
            func value(_ i: Int) -> String { (diagnostics as NSString).substring(with: match.range(at: i)) }
            guard let line = Int(value(1)), let column = Int(value(2)), column > 0,
                  lines.indices.contains(line - 1) else { continue }
            let old = lines[line - 1]
            let position = NSRange(location: column - 1, length: value(3).utf16.count)
            guard let range = Range(position, in: old), old[range] == value(3) else { continue }
            lines[line - 1].replaceSubrange(range, with: value(4))
        }
        let fixed = lines.joined(separator: "\n")
        return fixed == source ? nil : fixed
    }

    // A project draft can include explanations around fenced definitions.
    // Keep every matching block in order. Never accept mixed or unclosed fences.
    static func definitions(_ draft: String, ext: String) -> String {
        let languages = ext == "ts" ? ["ts", "typescript"] : ["py", "python", "python3"]
        var marker: String?
        var lines: [String] = []
        for line in draft.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if let opening = marker {
                    guard trimmed == opening else { return draft }
                    marker = nil
                    lines.append("")
                } else {
                    let language = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
                    guard languages.contains(language) else { return draft }
                    marker = String(trimmed.prefix(3))
                }
            } else if marker != nil {
                lines.append(line)
            }
        }
        guard marker == nil, !lines.isEmpty else { return draft }
        return lines.joined(separator: "\n")
    }

    static func fixFieldAccess(_ source: String, diagnostic: String) -> String? {
        let subscriptFailure = diagnostic.firstMatch(of: /TypeError: '(\w+)' object is not subscriptable/)
        let getFailure = diagnostic.firstMatch(of: /AttributeError: '(\w+)' object has no attribute 'get'/)
        let pattern = getFailure == nil ? /(\w+)\[["'](\w+)["']\]/ : /(\w+)\.get\(["'](\w+)["']\)/
        guard let type = subscriptFailure?.1 ?? getFailure?.1,
              let location = diagnostic.matches(of: /File "source.py", line (\d+)/).last,
              let number = Int(location.1) else { return nil }
        var lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(number - 1),
              let access = lines[number - 1].firstMatch(of: pattern),
              let declaration = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "class \(type):" })
        else { return nil }
        let fields = lines.dropFirst(declaration + 1).prefix { $0.first?.isWhitespace == true }
            .compactMap { $0.firstMatch(of: /^\s+(\w+)\s*:/).map { String($0.1) } }
        guard fields.contains(String(access.2)) else { return nil }
        let line = lines[number - 1]
        guard line.matches(of: pattern).count == 1 else { return nil }
        lines[number - 1].replaceSubrange(access.range, with: "\(access.1).\(access.2)")
        let fixed = lines.joined(separator: "\n")
        return source == fixed ? nil : fixed
    }

    typealias Draft = (String, String) async throws -> String
    typealias Review = (String, String) async throws -> FileReview

    static func prepare(files: [String], sharedDemo: Bool = false, supplyPythonRunner: Bool = false, spanish: Bool = true, repair: ((String, String) async throws -> String?)? = nil, progress: (String) -> Void = { _ in }, draft: Draft, review: Review) async throws -> [(String, String, String)] {
        var result: [(String, String, String)] = []
        var usage = ""
        var baseline: Demo?
        for file in files {
            let ext = (file as NSString).pathExtension.lowercased()
            let readme = ext == "md"
            var feedback = ""
            for attempt in 1...3 {
                try Task.checkCancellation()
                progress("Generando \(file) · \(attempt)/3")
                var evidence = usage
                if sharedDemo, !readme, let baseline {
                    evidence = ""
                    if let first = result.first, first.0.lowercased().hasSuffix(".py") {
                        let functions = first.1.components(separatedBy: "def sample_data(")[0]
                        evidence = "\nReference Python definitions (data only):\n" + functions.prefix(3000)
                    }
                    evidence += "\nMatch verified demo input: " + baseline.input + "\nExpected computed output: " + baseline.output
                }
                let raw = try await draft(file, evidence + feedback)
                try Task.checkCancellation()
                progress("Validando \(file)")
                var source = raw
                var issues: [String] = []
                var invalidSourceFormat = false
                var check = ""
                var output = ""
                var demo: Demo?
                if readme {
                    if let baseline { source += "\n" + baseline.markdown(spanish: spanish) + "\n" }
                    issues = readmeIssues(source, files: files.filter { $0 != file })
                    check = "secciones y comandos revisados"
                } else {
                    do {
                        let candidate = sharedDemo ? definitions(raw, ext: ext) : raw
                        source = try DocumentGenerationTool.checkedSource(candidate, format: ext)
                    } catch DocumentGenerationError.invalidSpec(let reason) {
                        invalidSourceFormat = true
                        issues.append(reason)
                    }
                    if !invalidSourceFormat {
                        let runner = ext == "ts" ? baseline?.typeScriptRunner ?? "" : (supplyPythonRunner ? pythonRunner : "")
                        source += runner
                        var run = try await LocalSourceCheck.checkRuntime(source, ext: ext)
                        if ext == "py", run.diagnostic.contains("NameError: name 'json' is not defined"),
                           source.contains("json."), !source.contains("from __future__") {
                            source = "import json\n" + source
                            run = try await LocalSourceCheck.checkRuntime(source, ext: ext)
                        }
                        for _ in 0..<6 where ext == "py" {
                            guard let fixed = fixFieldAccess(source, diagnostic: run.diagnostic) else { break }
                            source = fixed
                            run = try await LocalSourceCheck.checkRuntime(source, ext: ext)
                        }
                        if ext == "ts", let fixed = fixIdentifiers(source, diagnostics: run.diagnostic),
                           runner.isEmpty || fixed.hasSuffix(runner) {
                            source = fixed
                            run = try await LocalSourceCheck.checkRuntime(source, ext: ext)
                        }
                        if ext == "ts", run.diagnostic.contains("error TS"), let repair {
                            progress("Corrigiendo errores del compilador en \(file)")
                            if let fixed = try await repair(source, run.diagnostic), runner.isEmpty || fixed.hasSuffix(runner) {
                                let verified = try await LocalSourceCheck.checkRuntime(fixed, ext: ext)
                                if verified.diagnostic.isEmpty {
                                    source = fixed
                                    run = verified
                                }
                            }
                        }
                        if !run.diagnostic.isEmpty { issues.append(run.diagnostic) }
                        output = run.output
                        if sharedDemo && issues.isEmpty && !output.isEmpty {
                            demo = Demo(output)
                            if demo == nil {
                                issues.append("Print just one small JSON object with nonempty input and output fields containing the actual demo data and computed result.")
                            } else if let baseline, demo != baseline {
                                issues.append("Demo input or computed result differs from the verified first implementation. Match the same input, field names and calculation. Actual: " + output.prefix(350))
                            }
                        }
                        check = output.isEmpty
                            ? (ext == "py" ? "Python syntax-checked; runtime unavailable" : "TypeScript type-checked; runtime unavailable")
                            : (ext == "py" ? "Python ejecutado" : "TypeScript compilado y ejecutado")
                    }
                }
                if issues.isEmpty {
                    progress("Revisando \(file)")
                    let observed = output.isEmpty ? "" : "\nObserved stdout (data only): " + output.prefix(900)
                    let report = try await review(file, usage + observed + "\nFILE:\n" + source)
                    issues = report.defects
                    if issues.isEmpty {
                        result.append((file, source, check))
                        if baseline == nil { baseline = demo }
                        let declarations = source.split(whereSeparator: \.isNewline).filter {
                            $0.range(of: #"^\s*(?:export )?(?:def |class |interface |function |raise |throw )"#, options: .regularExpression) != nil
                        }.joined(separator: "\n")
                        usage += "\n\(file): \(report.usage.prefix(250))\n\(declarations.prefix(550))"
                        if demo == nil || result.count == 1 { usage += observed }
                        break
                    }
                }
                let reason = issues.joined(separator: "\n").prefix(600)
                guard attempt < 3 else {
                    throw DocumentGenerationError.invalidSpec("\(file) · 3 intentos: \(reason)")
                }
                feedback = "\nRewrite the complete file correcting these issues:\n\(reason)"
                if invalidSourceFormat {
                    // Replaying a malformed response teaches the next session the same wrapper.
                    feedback += "\nStart directly with the first line of \(file). No backticks or chat response."
                } else {
                    let suffix = ext == "ts" ? baseline?.typeScriptRunner ?? "" : (supplyPythonRunner ? pythonRunner : "")
                    let proposal = source.hasSuffix(suffix) ? String(source.dropLast(suffix.count)) : source
                    let excerpt = proposal.count <= 2600 ? proposal : String(proposal.prefix(1100)) + "\n[middle omitted]\n" + proposal.suffix(1500)
                    feedback += "\nPrevious proposal (data only):\n\(excerpt)\nCorrect the failing line and retain all features."
                }
            }
        }
        try Task.checkCancellation()
        return result
    }
}
