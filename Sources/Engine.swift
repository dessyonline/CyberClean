import Foundation

/// Temizlik motoru (Resources/engine.sh) ile konuşur.
/// Motor her satırda sekmeyle ayrılmış bir olay yazar: DISK, CAT, APP, SYS, START, DONE, BIG, ITEM, H.
enum Engine {
    static var scriptPath: String {
        Bundle.main.path(forResource: "engine", ofType: "sh") ?? ""
    }

    static var dataDir: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cyberclean").path
    }

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let base = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let path = env["PATH"], !path.isEmpty {
            env["PATH"] = base + ":" + path
        } else {
            env["PATH"] = base
        }
        env["LANG"] = "en_US.UTF-8"
        env["MT_API"] = "1"
        env["MT_DATA"] = dataDir
        env.removeValue(forKey: "LC_ALL")
        return env
    }

    /// Motoru çalıştırır; her satırı ana iş parçacığında, geliş sırasıyla `onLine`'a verir.
    @discardableResult
    static func run(_ args: [String], onLine: @escaping @MainActor ([String]) -> Void) async -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptPath, "--api"] + args
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return -1
        }
        do {
            for try await line in pipe.fileHandleForReading.bytes.lines {
                let fields = line.components(separatedBy: "\t")
                await onLine(fields)
            }
        } catch {}
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Yönetici izni gerektiren bölümleri macOS'un kendi şifre penceresiyle çalıştırır.
    /// Kullanıcı iptal ederse `ok` false döner.
    static func runAdmin(_ args: [String], prompt: String) async -> (ok: Bool, lines: [[String]]) {
        let path = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let exclude = dataDir + "/haric.txt"
        let command = "MT_ROOT_OK=1 MT_API=1 LANG=en_US.UTF-8 PATH=\(shellQuote(path)) MT_DATA=\(shellQuote(dataDir)) MT_EXCL=\(shellQuote(exclude)) /bin/bash "
            + shellQuote(scriptPath) + " --api " + args.map(shellQuote).joined(separator: " ")
        let source = "do shell script \(appleScriptString(command)) with prompt \(appleScriptString(prompt))"
            + " with administrator privileges without altering line endings"
        let result = await Shell.run("/usr/bin/osascript", ["-e", source])
        let lines = result.output
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .map { String($0).components(separatedBy: "\t") }
        return (result.status == 0, lines)
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

/// Basit komut çalıştırıcı: çıktıyı ve çıkış kodunu döndürür (ana iş parçacığını bloklamaz).
enum Shell {
    static func run(_ path: String, _ args: [String]) async -> (status: Int32, output: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = args
                var env = ProcessInfo.processInfo.environment
                env["LC_ALL"] = "C"
                process.environment = env
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: (-1, ""))
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }
}

enum Fmt {
    /// Motor boyutları KB (1024 tabanlı) verir.
    static func size(_ kb: Int64) -> String {
        let value = Double(kb)
        if kb >= 1_048_576 { return String(format: "%.1f GB", locale: Locale.current, value / 1_048_576) }
        if kb >= 1024 { return String(format: "%.0f MB", locale: Locale.current, value / 1024) }
        if kb > 0 { return "\(kb) KB" }
        return "0 MB"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let days = Int(seconds / 86_400)
        let hours = Int(seconds.truncatingRemainder(dividingBy: 86_400) / 3600)
        if days > 0 { return "\(days) g \(hours) sa" }
        let minutes = Int(seconds.truncatingRemainder(dividingBy: 3600) / 60)
        return "\(hours) sa \(minutes) dk"
    }
}
