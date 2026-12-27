import Foundation
import Darwin

enum LocalSourceCheck {
    struct Result: Sendable {
        let diagnostic: String
        let output: String
    }

    // Only the compiler may create files. Generated programs inherit no environment,
    // have no network, child process or filesystem write permission, and read only
    // their temporary workspace, runtime libraries and system resources.
    nonisolated static func check(_ source: String, ext: String) async throws -> Result {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let paths = ["/opt/homebrew/bin", "/usr/local/bin", home.path + "/.local/bin", "/usr/bin"]
        let python = ext == "py"
        let name = python ? "python3" : "node"
        guard let executable = paths.map({ $0 + "/" + name }).first(where: fm.isExecutableFile(atPath:)) else {
            throw DocumentGenerationError.invalidSpec("Verificación no disponible: \(name)")
        }
        let resolved = URL(fileURLWithPath: executable).resolvingSymlinksInPath()
        let framework = resolved.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Python.app/Contents/MacOS/Python")
        if !python && source.range(of: #"@ts-(nocheck|ignore|expect-error)"#, options: .regularExpression) != nil {
            return Result(diagnostic: "Remove TypeScript suppressions and fix the type errors", output: "")
        }
        let runtime = python && fm.isExecutableFile(atPath: framework.path) ? framework : resolved
        // Keep compiler workspaces inside the app container. /private/tmp is
        // outside the App Sandbox writable scope and cannot be used as cwd by
        // the nested validation process.
        let cacheRoot = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CAUCO AI/source-check", isDirectory: true)
        try fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        let dir = cacheRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let file = python ? "source.py" : "source.ts"
        try Data(source.utf8).write(to: dir.appendingPathComponent(file))
        let bin = resolved.deletingLastPathComponent()
        let libraries = bin.deletingLastPathComponent().appendingPathComponent("lib")
        func run(_ arguments: [String]) async throws -> Result {
            try Task.checkCancellation()
            let log = dir.appendingPathComponent(UUID().uuidString)
            try Data().write(to: log)
            let handle = try FileHandle(forWritingTo: log)
            defer { try? handle.close() }
            let process = Process()
            process.currentDirectoryURL = dir
            process.environment = ["LANG": "en_US.UTF-8", "OPENSSL_CONF": "/dev/null"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = handle
            process.standardError = handle
            // The application already runs under App Sandbox. Do not invoke
            // sandbox-exec here: nested sandbox_apply is rejected by macOS.
            // Validation commands are limited to syntax/type checking below;
            // generated source is never used as the process executable.
            process.executableURL = URL(fileURLWithPath: runtime.path)
            process.arguments = arguments
            try process.run()
            do {
                for _ in 0..<200 where process.isRunning { try await Task.sleep(for: .milliseconds(50)) }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                    return Result(diagnostic: "Execution timed out after 10 seconds", output: "")
                }
            } catch {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                throw error
            }
            try Task.checkCancellation()
            let message = try String(contentsOf: log, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            guard process.terminationStatus != 0 else { return Result(diagnostic: "", output: message) }
            if message.contains("sandbox-exec:") || message.contains("dyld[") {
                throw DocumentGenerationError.invalidSpec("Entorno aislado no disponible: \(message.prefix(200))")
            }
            let compact = message.replacingOccurrences(of: dir.path + "/", with: "")
            let detail = python ? String(compact.suffix(600)) : String(compact.prefix(600))
            return Result(diagnostic: detail.isEmpty ? "Process exited \(process.terminationStatus)" : detail, output: "")
        }
        if python {
            let lint = #"""
            import ast, pathlib
            text = pathlib.Path('source.py').read_text(encoding='utf8')
            tree = ast.parse(text, 'source.py')
            compile(tree, 'source.py', 'exec')
            for n in ast.walk(tree):
                if isinstance(n, ast.withitem) and isinstance(n.context_expr, ast.Call):
                    call = n.context_expr
                    if ast.unparse(call.func) in ('reader', 'csv.reader', 'csv.DictReader', 'DictReader'):
                        raise ValueError(f'line {call.lineno}: open the CSV file with open(), then pass the file handle to csv.reader inside the with block')
            """#
            let analysis = try await run(["-I", "-S", "-B", "-c", lint])
            guard analysis.diagnostic.isEmpty else { return analysis }
            return analysis
        }
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let candidates = [support.appendingPathComponent("CAUCO AI/toolchain/node_modules/typescript/bin/tsc")]
            + paths.map { URL(fileURLWithPath: $0 + "/tsc") }
        guard let tsc = candidates.first(where: { fm.isExecutableFile(atPath: $0.path) })?.resolvingSymlinksInPath() else {
            throw DocumentGenerationError.invalidSpec("No se encontró el compilador local TypeScript (tsc)")
        }
        let compiled = try await run([tsc.path, "--strict", "--target", "ES2020",
                                      "--module", "commonjs", "--noEmit", "--noEmitOnError", "--skipLibCheck", "--noResolve",
                                      "--typeRoots", "./empty", file])
        guard compiled.diagnostic.isEmpty else { return compiled }
        return compiled
    }

    /// Project-generation hook. Runtime execution is intentionally unavailable
    /// in the sandboxed application; callers still receive syntax/type results.
    nonisolated static func checkRuntime(_ source: String, ext: String) async throws -> Result {
        let syntax = try await check(source, ext: ext)
        return Result(diagnostic: syntax.diagnostic, output: "")
    }
}
