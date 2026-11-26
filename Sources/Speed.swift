import SwiftUI
import AppKit

struct SystemStats: Equatable {
    var cpu: Double = 0            // 0…100
    var memFree: Double = 100      // memory_pressure: boş bellek yüzdesi
    var ramTotalGB: Double = 0
    var swapUsedMB: Double = 0
    var thermal: Int = 0           // 0 normal … 3 kritik
    var uptime: TimeInterval = 0
    var loaded = false
}

struct AppUsage: Identifiable, Equatable {
    let id: String
    let name: String
    let appPath: String?
    var cpu: Double
    var rssKB: Int64
    var isSystem: Bool
    var quittable: Bool
    var appPID: Int32?             // uygulamanın ana süreci (Dock'taki); kapatma bununla yapılır
}

struct LaunchAgent: Identifiable, Equatable {
    let path: String
    let label: String
    let program: String
    var enabled: Bool
    var loaded: Bool

    var id: String { label + "|" + path }

    var appPath: String? {
        guard let r = program.range(of: ".app/") else { return nil }
        return String(program[..<r.lowerBound]) + ".app"
    }

    var displayName: String {
        if let app = appPath { return ((app as NSString).lastPathComponent as NSString).deletingPathExtension }
        return label
    }
}

enum RecAction: Equatable { case clean, restart, showApps, showAgents, optimize }

struct Recommendation: Identifiable, Equatable {
    let id: String
    let icon: String
    let title: String
    let detail: String
    let level: Int                 // 0 bilgi, 1 uyarı, 2 kritik
    let action: RecAction?
    let actionTitle: String
}

@MainActor
final class SpeedModel: ObservableObject {
    static let shared = SpeedModel()

    @Published var stats = SystemStats()
    @Published var apps: [AppUsage] = []
    @Published var agents: [LaunchAgent] = []
    @Published var systemAgentCount = 0
    @Published var recommendations: [Recommendation] = []
    @Published var isRefreshing = false
    @Published var isOptimizing = false
    @Published var optimizeMessage = ""
    @Published var agentMessage = ""
    @Published var appMessage = ""
    @Published var quitting: Set<String> = []

    // Onaylar
    @Published var pendingQuit: AppUsage?
    @Published var pendingAgent: LaunchAgent?
    @Published var askRestart = false

    private var loop: Task<Void, Never>?

    static var agentsDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
    }

    static var disabledDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cyberclean/devre-disi-ajanlar")
    }

    // MARK: Yenileme döngüsü (sekme açıkken)

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            await self?.loadAgents()
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleep(nanoseconds: 6_000_000_000)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        async let cpuOut = Shell.run("/usr/bin/top", ["-l", "2", "-n", "0", "-s", "1"])
        async let memOut = Shell.run("/usr/bin/memory_pressure", ["-Q"])
        async let swapOut = Shell.run("/usr/sbin/sysctl", ["-n", "vm.swapusage"])
        async let bootOut = Shell.run("/usr/sbin/sysctl", ["-n", "kern.boottime"])
        async let psOut = Shell.run("/bin/ps", ["-axo", "pid=,pcpu=,rss=,command="])
        let cpuText = await cpuOut.output
        let memText = await memOut.output
        let swapText = await swapOut.output
        let bootText = await bootOut.output
        let psText = await psOut.output

        var s = SystemStats()
        if let idle = Self.number(before: "% idle", in: cpuText) { s.cpu = max(0, min(100, 100 - idle)) }
        if let free = Self.number(after: "percentage:", in: memText) { s.memFree = free }
        s.ramTotalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        s.swapUsedMB = Self.swapUsedMB(swapText)
        s.thermal = ProcessInfo.processInfo.thermalState.rawValue
        if let boot = Self.number(after: "sec = ", in: bootText), boot > 0 {
            s.uptime = Date().timeIntervalSince1970 - boot
        } else {
            s.uptime = ProcessInfo.processInfo.systemUptime
        }
        s.loaded = true
        stats = s
        apps = Self.groupProcesses(psText, ramTotalKB: Int64(s.ramTotalGB * 1_048_576))
        buildRecommendations()
        isRefreshing = false
    }

    // MARK: Ayrıştırma

    static func number(after marker: String, in text: String) -> Double? {
        guard let r = text.range(of: marker, options: .backwards) else { return nil }
        let tail = text[r.upperBound...].drop(while: { $0 == " " })
        let digits = tail.prefix(while: { $0.isNumber || $0 == "." })
        return Double(String(digits))
    }

    static func number(before marker: String, in text: String) -> Double? {
        guard let r = text.range(of: marker, options: .backwards) else { return nil }
        let head = text[..<r.lowerBound]
        let digits = head.reversed().prefix(while: { $0.isNumber || $0 == "." || $0 == "," })
        return Double(String(digits.reversed()).replacingOccurrences(of: ",", with: "."))
    }

    static func swapUsedMB(_ text: String) -> Double {
        guard let r = text.range(of: "used = ") else { return 0 }
        let token = text[r.upperBound...].prefix(while: { $0 != " " })
        let value = Double(String(token.dropLast()).replacingOccurrences(of: ",", with: ".")) ?? 0
        if token.hasSuffix("G") { return value * 1024 }
        if token.hasSuffix("K") { return value / 1024 }
        return value
    }

    /// `ps` çıktısını uygulama paketlerine göre toplar (Chrome'un yardımcı süreçleri Chrome'a eklenir).
    static func groupProcesses(_ text: String, ramTotalKB: Int64) -> [AppUsage] {
        let me = ProcessInfo.processInfo.processIdentifier
        // Normal uygulamalar süreç numarasıyla eşlenir; yol karşılaştırması, uygulama farklı bir yoldan
        // (sembolik bağ, Cryptex, App Translocation) çalışınca tutmuyor ve Kapat düğmesi çıkmıyordu.
        var regularPIDs = Set<Int32>()
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != me && app.bundleIdentifier != "com.apple.finder" {
            regularPIDs.insert(app.processIdentifier)
        }
        let ownPath = Bundle.main.bundlePath

        var groups: [String: AppUsage] = [:]
        for raw in text.split(separator: "\n") {
            var rest = Substring(raw).drop(while: { $0 == " " })
            let pidText = rest.prefix(while: { $0 != " " })
            rest = rest.dropFirst(pidText.count).drop(while: { $0 == " " })
            let cpuText = rest.prefix(while: { $0 != " " })
            rest = rest.dropFirst(cpuText.count).drop(while: { $0 == " " })
            let rssText = rest.prefix(while: { $0 != " " })
            rest = rest.dropFirst(rssText.count).drop(while: { $0 == " " })
            let command = String(rest)
            guard let pid = Int32(pidText), pid != me,
                  let cpu = Double(cpuText.replacingOccurrences(of: ",", with: ".")),
                  let rss = Int64(rssText), !command.isEmpty else { continue }
            if command.contains("engine.sh") || command.hasPrefix("/usr/bin/top") || command.hasPrefix("/bin/ps") { continue }

            let key: String
            let name: String
            var appPath: String?
            let system: Bool
            if let r = command.range(of: ".app/") {
                let path = String(command[..<r.lowerBound]) + ".app"
                if path == ownPath { continue }
                appPath = path
                key = path
                name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                system = path.hasPrefix("/System/")
            } else {
                let exe = String(command.prefix(while: { $0 != " " }))
                name = (exe as NSString).lastPathComponent
                key = "proc:" + name
                system = !exe.hasPrefix("/Users/") && !exe.hasPrefix("/opt/") && !exe.hasPrefix("/usr/local/")
            }
            let isMainApp = appPath != nil && regularPIDs.contains(pid)
            var g = groups[key] ?? AppUsage(id: key, name: name, appPath: appPath, cpu: 0, rssKB: 0,
                                            isSystem: system, quittable: false, appPID: nil)
            g.cpu += cpu
            g.rssKB += rss
            if isMainApp {
                g.appPID = pid
                g.quittable = true
                g.isSystem = false
            }
            groups[key] = g
        }
        let total = Double(max(1, ramTotalKB))
        return groups.values
            .filter { $0.cpu >= 1 || $0.rssKB >= 200 * 1024 }
            .sorted { ($0.cpu + Double($0.rssKB) / total * 100) > ($1.cpu + Double($1.rssKB) / total * 100) }
            .prefix(9)
            .map { $0 }
    }

    // MARK: Öneriler

    func buildRecommendations() {
        var recs: [Recommendation] = []
        let clean = CleanerModel.shared
        let used = clean.usedFraction
        if used >= 0.85 {
            recs.append(Recommendation(
                id: "disk", icon: "internaldrive.fill",
                title: "Disk %" + String(Int(used * 100)) + " dolu",
                detail: "macOS takas (swap) ve önbellek için boş alana ihtiyaç duyar; disk dolunca Mac belirgin yavaşlar. Hızlı temizlik yaklaşık \(Fmt.size(clean.quickKB)) açabilir.",
                level: used >= 0.92 ? 2 : 1, action: .clean, actionTitle: "Temizle"))
        }
        if stats.loaded && stats.uptime > 7 * 86_400 {
            recs.append(Recommendation(
                id: "restart", icon: "arrow.clockwise.circle.fill",
                title: "Mac \(Int(stats.uptime / 86_400)) gündür yeniden başlatılmadı",
                detail: "Yeniden başlatmak belleği, takası ve takılı kalmış arka plan süreçlerini sıfırlar. En etkili hızlandırma budur.",
                level: stats.uptime > 21 * 86_400 ? 2 : 1, action: .restart, actionTitle: "Yeniden başlat"))
        }
        if stats.loaded && (stats.memFree < 20 || stats.swapUsedMB > 4096) {
            recs.append(Recommendation(
                id: "memory", icon: "memorychip",
                title: "Bellek baskısı yüksek",
                detail: "Boş bellek %" + String(Int(stats.memFree)) + ", takas " + Fmt.size(Int64(stats.swapUsedMB * 1024)) + ". En çok bellek kullanan uygulamaları kapatmak en hızlı çözüm.",
                level: stats.memFree < 10 ? 2 : 1, action: .showApps, actionTitle: "Uygulamalar"))
        }
        if stats.thermal >= 2 {
            recs.append(Recommendation(
                id: "thermal", icon: "thermometer",
                title: "Mac ısınıyor, işlemci yavaşlatılıyor",
                detail: "Ağır uygulamaları kapat; Mac'i havalandırması açık, düz bir yüzeye koy.",
                level: 2, action: .showApps, actionTitle: "Uygulamalar"))
        }
        if let hog = apps.first(where: { $0.cpu >= 60 && !$0.isSystem }) {
            recs.append(Recommendation(
                id: "hog", icon: "flame.fill",
                title: "\(hog.name) işlemciyi %" + String(Int(hog.cpu)) + " kullanıyor",
                detail: "Sürekli yüksek işlemci kullanımı pili tüketir, fanı çalıştırır ve diğer uygulamaları yavaşlatır.",
                level: 1, action: .showApps, actionTitle: "Göster"))
        }
        let active = agents.filter { $0.enabled }.count
        if active >= 5 {
            recs.append(Recommendation(
                id: "agents", icon: "bolt.horizontal.circle.fill",
                title: "\(active) arka plan öğesi her açılışta çalışıyor",
                detail: "Gereksiz olanları kapatmak açılışı ve arka planı hafifletir. Kapattığını istediğin an geri açabilirsin.",
                level: 0, action: .showAgents, actionTitle: "İncele"))
        }
        if recs.isEmpty && stats.loaded {
            recs.append(Recommendation(
                id: "ok", icon: "checkmark.shield.fill",
                title: "Sistem iyi durumda",
                detail: "Belirgin bir yavaşlık sebebi görünmüyor.",
                level: 0, action: nil, actionTitle: ""))
        }
        recommendations = recs
    }

    // MARK: Uygulama kapatma (⌘Q ile aynı)

    func quit(_ app: AppUsage) {
        let targets = Self.runningApps(for: app)
        guard !targets.isEmpty else {
            apps.removeAll { $0.id == app.id }
            appMessage = "\(app.name) zaten kapalı."
            return
        }
        appMessage = ""
        quitting.insert(app.id)
        for running in targets { _ = running.terminate() }
        Task {
            // Kibar kapanış: kaydedilmemiş iş varsa uygulama sorar. 10 sn'ye kadar bekle.
            for _ in 0..<20 {
                if targets.allSatisfy({ $0.isTerminated }) { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            quitting.remove(app.id)
            if targets.allSatisfy({ $0.isTerminated }) {
                apps.removeAll { $0.id == app.id }
                appMessage = "\(app.name) kapatıldı."
            } else {
                appMessage = "\(app.name) henüz kapanmadı; kaydedilmemiş bir iş için sana soruyor olabilir."
            }
            await refresh()
        }
    }

    private static func runningApps(for app: AppUsage) -> [NSRunningApplication] {
        if let pid = app.appPID, let running = NSRunningApplication(processIdentifier: pid),
           !running.isTerminated, running.activationPolicy == .regular {
            return [running]
        }
        guard let path = app.appPath else { return [] }
        return NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == path && !$0.isTerminated }
    }

    // MARK: Arka plan öğeleri (~/Library/LaunchAgents) — geri alınabilir

    func loadAgents() async {
        let list = await Shell.run("/bin/launchctl", ["list"])
        var loadedLabels = Set<String>()
        for line in list.output.split(separator: "\n") {
            let cols = line.split(separator: "\t")
            if cols.count >= 3 { loadedLabels.insert(String(cols[2])) }
        }
        var result: [LaunchAgent] = []
        let fm = FileManager.default
        for (dir, enabled) in [(Self.agentsDir, true), (Self.disabledDir, false)] {
            let files = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            for file in files where file.hasSuffix(".plist") {
                let path = dir.appendingPathComponent(file).path
                let dict = NSDictionary(contentsOfFile: path) as? [String: Any] ?? [:]
                let label = dict["Label"] as? String ?? (file as NSString).deletingPathExtension
                var program = dict["Program"] as? String ?? ""
                if program.isEmpty, let args = dict["ProgramArguments"] as? [String], let first = args.first {
                    program = first
                }
                result.append(LaunchAgent(path: path, label: label, program: program,
                                          enabled: enabled, loaded: loadedLabels.contains(label)))
            }
        }
        agents = result.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        var systemCount = 0
        for dir in ["/Library/LaunchAgents", "/Library/LaunchDaemons"] {
            systemCount += ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".plist") }.count
        }
        systemAgentCount = systemCount
        buildRecommendations()
    }

    func setAgent(_ agent: LaunchAgent, enabled: Bool) async {
        let fm = FileManager.default
        let uid = getuid()
        let name = (agent.path as NSString).lastPathComponent
        do {
            if enabled {
                try fm.createDirectory(at: Self.agentsDir, withIntermediateDirectories: true)
                let dest = Self.agentsDir.appendingPathComponent(name)
                try fm.moveItem(atPath: agent.path, toPath: dest.path)
                _ = await Shell.run("/bin/launchctl", ["bootstrap", "gui/\(uid)", dest.path])
                agentMessage = "\(agent.displayName) yeniden etkin."
            } else {
                _ = await Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)", agent.path])
                try fm.createDirectory(at: Self.disabledDir, withIntermediateDirectories: true)
                let dest = Self.disabledDir.appendingPathComponent(name)
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.moveItem(atPath: agent.path, toPath: dest.path)
                agentMessage = "\(agent.displayName) devre dışı. İstediğin an buradan geri açabilirsin."
            }
        } catch {
            agentMessage = "Değiştirilemedi: \(error.localizedDescription)"
        }
        await loadAgents()
    }

    func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Hızlı optimizasyon ve yeniden başlatma

    func optimize() async {
        guard !isOptimizing else { return }
        isOptimizing = true
        optimizeMessage = ""
        let before = stats.memFree
        let result = await Engine.runAdmin(
            ["temizle", "maint"],
            prompt: "CyberClean belleği boşaltmak ve DNS önbelleğini yenilemek için izin istiyor.")
        if result.ok {
            isRefreshing = false
            await refresh()
            optimizeMessage = "Bellek boşaltıldı, DNS ve QuickLook önbelleği yenilendi. Boş bellek %"
                + String(Int(before)) + " → %" + String(Int(stats.memFree))
        } else {
            optimizeMessage = "Şifre girilmedi, yapılmadı."
        }
        isOptimizing = false
    }

    /// macOS'un kendi "Yeniden başlatılsın mı?" penceresini açar (açık işler için uygulamalar yine sorar).
    func restartMac() {
        let script = NSAppleScript(source: "tell application \"loginwindow\" to «event aevtrrst»")
        var error: NSDictionary?
        _ = script?.executeAndReturnError(&error)
    }
}
