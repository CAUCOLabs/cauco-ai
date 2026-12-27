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
        guard let executable = paths.map({ $0 + "/" + name }).first(where: fm.isExecutableFile(atPath:)),
              fm.isExecutableFile(atPath: "/usr/bin/sandbox-exec") else {
            throw DocumentGenerationError.invalidSpec("Verificación no disponible: \(name) o sandbox-exec")
        }
        let resolved = URL(fileURLWithPath: executable).resolvingSymlinksInPath()
        let framework = resolved.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Python.app/Contents/MacOS/Python")
        if !python && source.range(of: #"@ts-(nocheck|ignore|expect-error)"#, options: .regularExpression) != nil {
            return Result(diagnostic: "Remove TypeScript suppressions and fix the type errors", output: "")
        }
        let runtime = python && fm.isExecutableFile(atPath: framework.path) ? framework : resolved
        let dir = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let file = python ? "source.py" : "source.ts"
        try Data(source.utf8).write(to: dir.appendingPathComponent(file))
        let bin = resolved.deletingLastPathComponent()
        let libraries = bin.deletingLastPathComponent().appendingPathComponent("lib")
        func run(_ arguments: [String], compiler: URL? = nil) async throws -> Result {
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
            let profile = """
            (version 1)
            (deny default)
            (import "system.sb")
            (deny network* file-write* process-fork process-exec)
            (allow file-map-executable)
            (allow process-exec (literal (param "EXE")))
            (allow sysctl-read file-read-metadata)
            (allow file-read* (subpath "/System") (subpath "/usr/lib") (subpath "/usr/share")
              (subpath "/opt/homebrew/Cellar") (subpath "/Library/Frameworks/Python.framework")
              (literal "/dev/null") (literal "/dev/urandom") (literal "/dev/random")
              (literal (param "EXE")) (subpath (param "LIB")) (subpath (param "WORK")))
            """ + (compiler == nil ? "" : """

            (allow file-read* (subpath (param "TSC")))
            (allow file-write* (literal (param "JS")))
            """)
            // The shell command is constant. All paths and program arguments are positional.
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", #"ulimit -f 128 && ulimit -t 8 && exec /usr/bin/sandbox-exec "$@""#, "check",
                                 "-D", "EXE=" + runtime.path, "-D", "LIB=" + libraries.path,
                                 "-D", "WORK=" + dir.path, "-D", "TSC=" + (compiler?.path ?? dir.path),
                                 "-D", "JS=" + dir.appendingPathComponent("source.js").path,
                                 "-p", profile, runtime.path] + arguments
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
            return try await run(["-I", "-S", "-B", file])
        }
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let candidates = [support.appendingPathComponent("CAUCO AI/toolchain/node_modules/typescript/bin/tsc")]
            + paths.map { URL(fileURLWithPath: $0 + "/tsc") }
        guard let tsc = candidates.first(where: { fm.isExecutableFile(atPath: $0.path) })?.resolvingSymlinksInPath() else {
            throw DocumentGenerationError.invalidSpec("No se encontró el compilador local TypeScript (tsc)")
        }
        let compiled = try await run(["--max-old-space-size=256", tsc.path, "--strict", "--target", "ES2020",
                                      "--module", "commonjs", "--noEmitOnError", "--skipLibCheck", "--noResolve",
                                      "--typeRoots", "./empty", file], compiler: tsc.deletingLastPathComponent().deletingLastPathComponent())
        guard compiled.diagnostic.isEmpty else { return compiled }
        return try await run(["--max-old-space-size=96", "source.js"])
    }
}
