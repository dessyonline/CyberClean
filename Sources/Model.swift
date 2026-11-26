import SwiftUI
import AppKit
import ServiceManagement

struct CleanCategory: Identifiable, Equatable {
    let id: String
    var name: String
    var desc: String
    var quick: Bool
    var needsAdmin: Bool
    var kb: Int64          // -1: boyutu ölçülemiyor, `label` gösterilir
    var label: String
    var selected: Bool
    var measured: Bool

    var needsConfirm: Bool { id == "trash" || id == "dl" }

    /// Kullanıcı verisi: hiçbir hazır ayar bunu kendiliğinden seçmez
    var isUserData: Bool { id == "dl" }

    /// İçindekiler listelenip tek tek hariç tutulabilen kategoriler
    var canShowDetail: Bool {
        ["caches", "browsers", "apps", "pkg", "dev", "xcarch", "mail", "logs", "system", "dl"].contains(id)
    }

    var displaySize: String { kb >= 0 ? Fmt.size(kb) : label }

    var symbol: String {
        switch id {
        case "caches": return "archivebox.fill"
        case "browsers": return "globe"
        case "apps": return "bubble.left.and.bubble.right.fill"
        case "pkg": return "shippingbox.fill"
        case "dev": return "hammer.fill"
        case "logs": return "doc.text.fill"
        case "docker": return "cube.fill"
        case "system": return "gearshape.2.fill"
        case "snapshots": return "clock.arrow.circlepath"
        case "maint": return "wrench.and.screwdriver.fill"
        case "trash": return "trash.fill"
        case "xcarch": return "archivebox"
        case "mail": return "paperclip"
        case "dl": return "arrow.down.circle.fill"
        default: return "circle.fill"
        }
    }

    /// Tema rengi: bütün kategoriler aynı yumuşak vurgu rengini kullanır
    var neon: Color { Cyber.cyan }

    var color: Color {
        switch id {
        case "caches": return .blue
        case "browsers": return .indigo
        case "apps": return .purple
        case "pkg": return .brown
        case "dev": return .cyan
        case "logs": return .gray
        case "docker": return .teal
        case "system": return .orange
        case "snapshots": return .green
        case "maint": return .mint
        case "trash": return .red
        default: return .gray
        }
    }
}

enum StepState: Equatable { case waiting, running, done, skipped }

struct CleanStep: Identifiable, Equatable {
    let id: String
    let name: String
    var state: StepState = .waiting
    var freedKB: Int64 = 0
    var ok = 0
    var prot = 0
    var busy = 0
    var note = ""
}

struct CleanSummary: Equatable {
    var freedKB: Int64
    var ok: Int
    var prot: Int
    var busy: Int
    var beforeKB: Int64
    var afterKB: Int64
}

struct BusyApp: Identifiable, Hashable {
    let name: String
    let bundleID: String
    var id: String { name + "|" + bundleID }
}

struct BigFile: Identifiable, Equatable {
    let kb: Int64
    let path: String
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var displayPath: String { (path as NSString).abbreviatingWithTildeInPath }
}

struct DetailItem: Identifiable, Equatable {
    let path: String
    var kb: Int64
    var excluded: Bool
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var parent: String { ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath }
}

struct HistoryItem: Identifiable {
    let id = UUID()
    let date: String
    let mode: String
    let kb: Int64
    var shortDate: String { String(date.prefix(5)) }
}

enum Preset: String, CaseIterable, Identifiable {
    case quick = "Hızlı"
    case deep = "Derin"
    case custom = "Özel"
    var id: String { rawValue }
}

enum BusyChoice { case quit, skip, cancel }

enum Keys {
    static let showMenuBar = "showMenuBar"
    static let lowDiskGB = "lowDiskGB"
    static let lastLowDiskWarning = "lastLowDiskWarning"
    static let autoCleanDays = "autoCleanDays"
    static let lastAutoClean = "lastAutoClean"
    static let appearance = "appearance"
}

@MainActor
final class CleanerModel: ObservableObject {
    static let shared = CleanerModel()

    /// Menü çubuğu simgesi uygulama açılırken okunur; değişiklik yeniden başlatınca geçerli olur.
    static let menuBarEnabledAtLaunch: Bool =
        UserDefaults.standard.object(forKey: Keys.showMenuBar) as? Bool ?? true

    static var dataDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cyberclean")
    }

    static var excludeFile: URL { dataDir.appendingPathComponent("haric.txt") }

    @Published var tab = 0
    @Published var categories: [CleanCategory] = []
    @Published var diskTotalKB: Int64 = 0
    @Published var diskAvailKB: Int64 = 0
    @Published var isMeasuring = false
    @Published var preset: Preset = .quick

    // Temizlik akışı
    @Published var showSheet = false
    @Published var isCleaning = false
    @Published var statusText = ""
    @Published var steps: [CleanStep] = []
    @Published var summary: CleanSummary?

    // Animasyon: temizlenen miktar sayacı ve bitiş anı
    @Published var counterFromKB: Int64 = 0
    @Published var counterToKB: Int64 = 0
    @Published var counterStart = Date()
    @Published var doneAt: Date?

    // Onaylar (kural 1 ve 2)
    @Published var askTrash = false
    @Published var askBusy = false
    @Published var askDownloads = false
    private var downloadsContinuation: CheckedContinuation<Bool, Never>?
    @Published var busyApps: [BusyApp] = []
    private var trashContinuation: CheckedContinuation<Bool, Never>?
    private var busyContinuation: CheckedContinuation<BusyChoice, Never>?

    // Kategori detayı ve hariç tutulanlar
    @Published var detailCategory: CleanCategory?
    @Published var detailItems: [DetailItem] = []
    @Published var isLoadingDetail = false
    @Published var excluded: [String] = []

    // Büyük dosyalar
    @Published var bigFiles: [BigFile] = []
    @Published var isScanningBig = false
    @Published var bigScanned = false
    @Published var pendingRecycle: BigFile?
    @Published var bigMessage = ""

    // Geçmiş
    @Published var history: [HistoryItem] = []

    // Ayarlar
    let menuBarAtLaunch: Bool
    @Published var showMenuBarSetting = true {
        didSet { UserDefaults.standard.set(showMenuBarSetting, forKey: Keys.showMenuBar) }
    }
    @Published var lowDiskGB = 20 {
        didSet { UserDefaults.standard.set(lowDiskGB, forKey: Keys.lowDiskGB) }
    }
    /// 0 kapalı, 7 haftalık, 30 aylık
    @Published var autoCleanDays = 0 {
        didSet {
            UserDefaults.standard.set(autoCleanDays, forKey: Keys.autoCleanDays)
            // yeni açıldıysa ilk otomatik temizlik bir periyot sonra
            if oldValue == 0 && autoCleanDays > 0 {
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Keys.lastAutoClean)
            }
        }
    }
    /// 0 sistem, 1 açık, 2 koyu
    @Published var appearance = 0 {
        didSet { UserDefaults.standard.set(appearance, forKey: Keys.appearance) }
    }
    private var autoFreedKB: Int64 = 0
    @Published var launchAtLogin = false
    @Published var settingsMessage = ""

    init() {
        menuBarAtLaunch = Self.menuBarEnabledAtLaunch
        let defaults = UserDefaults.standard
        showMenuBarSetting = defaults.object(forKey: Keys.showMenuBar) as? Bool ?? true
        lowDiskGB = defaults.object(forKey: Keys.lowDiskGB) as? Int ?? 20
        autoCleanDays = defaults.object(forKey: Keys.autoCleanDays) as? Int ?? 0
        appearance = defaults.object(forKey: Keys.appearance) as? Int ?? 0
        loadExcluded()
        refreshLoginStatus()
        Task {
            await refresh()
            await loadHistory()
            checkLowDisk()
            await checkAutoClean()
        }
        startMonitor()
    }

    // MARK: Hesaplananlar

    var selectedKB: Int64 {
        categories.filter { $0.selected && $0.kb > 0 }.reduce(0) { $0 + $1.kb }
    }

    var quickKB: Int64 {
        categories.filter { $0.quick && $0.kb > 0 }.reduce(0) { $0 + $1.kb }
    }

    var hasSelection: Bool { categories.contains { $0.selected } }

    var historyTotalKB: Int64 { history.reduce(0) { $0 + $1.kb } }

    var usedFraction: Double {
        guard diskTotalKB > 0 else { return 0 }
        return Double(diskTotalKB - diskAvailKB) / Double(diskTotalKB)
    }

    var diskColor: Color {
        usedFraction >= 0.9 ? .red : (usedFraction >= 0.75 ? .orange : .teal)
    }

    var menuBarTitle: String {
        guard diskTotalKB > 0 else { return "" }
        return "\(Int((Double(diskAvailKB) / 1_048_576).rounded())) GB"
    }

    var progress: Double {
        guard !steps.isEmpty else { return 0 }
        let finished = steps.filter { $0.state == .done || $0.state == .skipped }.count
        return Double(finished) / Double(steps.count)
    }

    var trashLabel: String {
        categories.first { $0.id == "trash" }?.displaySize ?? ""
    }

    var colorScheme: ColorScheme? {
        appearance == 1 ? .light : (appearance == 2 ? .dark : nil)
    }

    var downloadsLabel: String {
        categories.first { $0.id == "dl" }?.displaySize ?? ""
    }

    var autoCleanText: String {
        switch autoCleanDays {
        case 7: return "haftalık"
        case 30: return "aylık"
        default: return "kapalı"
        }
    }

    var busyNames: String { busyApps.map(\.name).joined(separator: ", ") }

    /// Temizlenebilir alanın kategorilere dağılımı (büyükten küçüğe)
    var breakdown: [CleanCategory] {
        categories.filter { $0.kb > 0 }.sorted { $0.kb > $1.kb }
    }

    // MARK: Seçim

    func apply(_ newPreset: Preset) {
        preset = newPreset
        switch newPreset {
        case .quick:
            for i in categories.indices { categories[i].selected = categories[i].quick }
        case .deep:
            for i in categories.indices { categories[i].selected = !categories[i].isUserData }
        case .custom:
            break
        }
    }

    func setSelected(_ id: String, _ value: Bool) {
        guard let i = categories.firstIndex(where: { $0.id == id }) else { return }
        categories[i].selected = value
        preset = .custom
    }

    // MARK: Ölçüm

    func refresh() async {
        guard !isMeasuring else { return }
        isMeasuring = true
        for i in categories.indices { categories[i].measured = false }
        await Engine.run(["olc"]) { fields in
            self.handleMeasure(fields)
        }
        isMeasuring = false
    }

    private func handleMeasure(_ f: [String]) {
        switch f.first {
        case "DISK" where f.count >= 3:
            diskTotalKB = Int64(f[1]) ?? 0
            diskAvailKB = Int64(f[2]) ?? 0
        case "CAT" where f.count >= 8:
            var cat = CleanCategory(
                id: f[1], name: f[2], desc: f[3],
                quick: f[4] == "1", needsAdmin: f[5] == "1",
                kb: Int64(f[6]) ?? -1, label: f[7],
                selected: false, measured: true)
            if let i = categories.firstIndex(where: { $0.id == cat.id }) {
                cat.selected = categories[i].selected
                categories[i] = cat
            } else {
                cat.selected = preset == .deep ? !cat.isUserData : cat.quick
                categories.append(cat)
            }
        default:
            break
        }
    }

    @discardableResult
    func updateDisk() async -> Int64 {
        await Engine.run(["disk"]) { fields in
            self.handleMeasure(fields)
        }
        return diskAvailKB
    }

    // MARK: Disk izleme ve uyarı

    private func startMonitor() {
        Task { [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: 300 * 1_000_000_000)
                guard let self else { return }
                if !self.isCleaning {
                    await self.updateDisk()
                    self.checkLowDisk()
                    await self.checkAutoClean()
                }
            }
        }
    }

    private func checkLowDisk() {
        guard lowDiskGB > 0, diskTotalKB > 0 else { return }
        let availGB = Double(diskAvailKB) / 1_048_576
        guard availGB < Double(lowDiskGB) else { return }
        let now = Date().timeIntervalSince1970
        let last = UserDefaults.standard.double(forKey: Keys.lastLowDiskWarning)
        guard now - last > 12 * 3600 else { return }
        UserDefaults.standard.set(now, forKey: Keys.lastLowDiskWarning)
        var body = "\(Fmt.size(diskAvailKB)) boş kaldı."
        if quickKB > 0 { body += " Hızlı temizlik yaklaşık \(Fmt.size(quickKB)) açabilir." }
        Notifier.send(title: "Disk dolmak üzere", body: body)
    }

    // MARK: Menü çubuğu

    func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        // Açık pencere yoksa macOS "yeniden aç" der, SwiftUI pencereyi oluşturur
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL,
                                           configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    func quickCleanFromMenuBar() {
        openMainWindow()
        tab = 0
        Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            while isMeasuring { try? await Task.sleep(nanoseconds: 200_000_000) }
            apply(.quick)
            startCleaning()
        }
    }

    // MARK: Temizlik

    func startCleaning() {
        guard !isCleaning, hasSelection else { return }
        Task { await runCleaning() }
    }

    private func runCleaning() async {
        let selected = categories.filter { $0.selected }
        let modeName: String
        switch preset {
        case .quick: modeName = "hızlı"
        case .deep: modeName = "derin"
        case .custom: modeName = "seçmeli"
        }
        isCleaning = true
        summary = nil
        doneAt = nil
        counterFromKB = 0
        counterToKB = 0
        counterStart = Date()
        steps = selected.map { CleanStep(id: $0.id, name: $0.name) }
        statusText = "Hazırlanıyor…"
        showSheet = true

        // Kural 1: kullanıcı verisi (Çöp Kutusu) yalnızca açık onayla, en son
        var trashApproved = false
        if let trash = selected.first(where: { $0.id == "trash" }) {
            if trash.kb == 0 || trash.label == "boş" {
                markSkipped("trash", "zaten boş")
            } else {
                trashApproved = await confirmTrash()
                if !trashApproved { markSkipped("trash", "onay verilmedi, dokunulmadı") }
            }
        }

        // Kural 1: İndirilenler de kullanıcı verisi — ayrı onayla, Çöp Kutusu'na (geri alınabilir)
        var downloadsApproved = false
        if let dl = selected.first(where: { $0.id == "dl" }) {
            if dl.kb == 0 {
                markSkipped("dl", "eski indirilen yok")
            } else {
                downloadsApproved = await confirmDownloads()
                if !downloadsApproved { markSkipped("dl", "onay verilmedi, dokunulmadı") }
            }
        }

        // Kural 2: açık uygulamaların dosyalarına dokunma — önce ⌘Q, olmazsa atla
        let userIDs = selected.filter { !$0.needsAdmin && $0.id != "trash" && $0.id != "dl" }.map(\.id)
        let adminIDs = selected.filter { $0.needsAdmin }.map(\.id)
        var reopen: [URL] = []
        if !userIDs.isEmpty {
            statusText = "Açık uygulamalar ve kullanımdaki dosyalar kontrol ediliyor…"
            busyApps = []
            await Engine.run(["mesgul"] + userIDs) { f in
                if f.first == "APP", f.count >= 2 {
                    self.busyApps.append(BusyApp(name: f[1], bundleID: f.count >= 3 ? f[2] : ""))
                }
            }
            let apps = busyApps
            if !apps.isEmpty {
                switch await confirmBusy() {
                case .cancel:
                    for i in steps.indices where steps[i].state == .waiting {
                        steps[i].state = .skipped
                        steps[i].note = "vazgeçildi"
                    }
                    statusText = "Vazgeçildi — hiçbir şey silinmedi."
                    isCleaning = false
                    return
                case .quit:
                    statusText = "Uygulamalar kapatılıyor (⌘Q)…"
                    reopen = await quitApps(apps)
                case .skip:
                    break
                }
            }
        }

        let before = await updateDisk()

        // Önbellekler → loglar (kullanıcı düzeyi)
        if !userIDs.isEmpty {
            statusText = "Temizleniyor…"
            await Engine.run(["temizle"] + userIDs) { f in
                self.handleEvent(f)
            }
        }

        // Sistem bölümleri: macOS'un kendi şifre penceresi
        if !adminIDs.isEmpty {
            statusText = "Yönetici izni bekleniyor…"
            for id in adminIDs { setState(id, .running) }
            let result = await Engine.runAdmin(
                ["temizle"] + adminIDs,
                prompt: "CyberClean, sistem önbelleklerini ve Time Machine yerel kopyalarını temizlemek için izin istiyor.")
            if result.ok {
                for line in result.lines { handleEvent(line) }
                for id in adminIDs where stepState(id) == .running { markSkipped(id, "sonuç alınamadı") }
            } else {
                for id in adminIDs { markSkipped(id, "şifre girilmedi, atlandı") }
            }
        }

        // Çöp Kutusu en son
        if trashApproved {
            statusText = "Çöp Kutusu boşaltılıyor…"
            await Engine.run(["temizle", "trash", "--cop-onay"]) { f in
                self.handleEvent(f)
            }
        }

        // İndirilenler Çöp Kutusu boşaltıldıktan SONRA taşınır; böylece geri alınabilir kalır
        if downloadsApproved {
            statusText = "Eski indirilenler Çöp Kutusu'na taşınıyor…"
            await Engine.run(["temizle", "dl", "--dl-onay"]) { f in
                self.handleEvent(f)
            }
        }

        let after = await updateDisk()
        reopenApps(reopen)

        var s = CleanSummary(freedKB: 0, ok: 0, prot: 0, busy: 0, beforeKB: before, afterKB: after)
        for step in steps {
            s.freedKB += step.freedKB
            s.ok += step.ok
            s.prot += step.prot
            s.busy += step.busy
        }
        s.freedKB = max(s.freedKB, after - before)
        summary = s
        bumpCounter(to: s.freedKB)
        statusText = "Doğrulandı · boş alan df ile ölçüldü"
        isCleaning = false
        doneAt = Date()
        NSSound(named: "Glass")?.play()
        if !NSApp.isActive {
            Notifier.send(title: "Temizlik bitti", body: "\(Fmt.size(s.freedKB)) yer açıldı.")
        }

        await Engine.run(["kaydet", modeName, String(s.freedKB)]) { _ in }
        await loadHistory()
        await refresh()
    }

    private func handleEvent(_ f: [String]) {
        switch f.first {
        case "START" where f.count >= 2:
            setState(f[1], .running)
            if let step = steps.first(where: { $0.id == f[1] }) {
                statusText = step.name + " temizleniyor…"
            }
        case "DONE" where f.count >= 6:
            guard let i = steps.firstIndex(where: { $0.id == f[1] }) else { return }
            steps[i].freedKB = Int64(f[2]) ?? 0
            steps[i].ok = Int(f[3]) ?? 0
            steps[i].prot = Int(f[4]) ?? 0
            steps[i].busy = Int(f[5]) ?? 0
            steps[i].note = f.count >= 7 ? f[6] : ""
            steps[i].state = steps[i].note.contains("onay verilmedi") ? .skipped : .done
            bumpCounter(to: steps.reduce(0) { $0 + $1.freedKB })
        default:
            break
        }
    }

    /// Sayaç animasyonu: şu anki görünen değerden yeni hedefe akar
    private func bumpCounter(to target: Int64) {
        counterFromKB = displayedCounter(at: Date())
        counterToKB = target
        counterStart = Date()
    }

    func displayedCounter(at now: Date) -> Int64 {
        let t = min(1, max(0, now.timeIntervalSince(counterStart) / 0.9))
        let eased = 1 - pow(1 - t, 3)
        return counterFromKB + Int64(Double(counterToKB - counterFromKB) * eased)
    }

    private func setState(_ id: String, _ state: StepState) {
        if let i = steps.firstIndex(where: { $0.id == id }) { steps[i].state = state }
    }

    private func stepState(_ id: String) -> StepState? {
        steps.first { $0.id == id }?.state
    }

    private func markSkipped(_ id: String, _ note: String) {
        guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[i].state = .skipped
        steps[i].note = note
    }

    // MARK: Onaylar

    private func confirmTrash() async -> Bool {
        await withCheckedContinuation { continuation in
            trashContinuation = continuation
            askTrash = true
        }
    }

    func answerTrash(_ approved: Bool) {
        askTrash = false
        trashContinuation?.resume(returning: approved)
        trashContinuation = nil
    }

    private func confirmBusy() async -> BusyChoice {
        await withCheckedContinuation { continuation in
            busyContinuation = continuation
            askBusy = true
        }
    }

    func answerBusy(_ choice: BusyChoice) {
        askBusy = false
        busyContinuation?.resume(returning: choice)
        busyContinuation = nil
    }

    private func confirmDownloads() async -> Bool {
        await withCheckedContinuation { continuation in
            downloadsContinuation = continuation
            askDownloads = true
        }
    }

    func answerDownloads(_ approved: Bool) {
        askDownloads = false
        downloadsContinuation?.resume(returning: approved)
        downloadsContinuation = nil
    }

    /// Temizlik penceresi bir soru açıkken kapanırsa bekleyen soruları "hayır / vazgeç" ile kapatır
    /// (yoksa temizlik takılı kalırdı). Cevaplanmış sorular için etkisizdir.
    func answerPendingAsNo() {
        answerTrash(false)
        answerDownloads(false)
        answerBusy(.cancel)
    }

    // MARK: Otomatik temizlik
    // Sessiz çalışır: yalnızca hızlı, şifresiz, onaysız kategoriler; açık uygulamaların dosyaları atlanır,
    // hiçbir uygulama kapatılmaz. Çöp Kutusu ve İndirilenler'e asla dokunmaz.

    func checkAutoClean() async {
        guard autoCleanDays > 0, !isCleaning, !isMeasuring, !categories.isEmpty else { return }
        let last = UserDefaults.standard.double(forKey: Keys.lastAutoClean)
        let now = Date().timeIntervalSince1970
        if last == 0 {
            // ilk açılışta hemen değil, bir periyot sonra başlasın
            UserDefaults.standard.set(now, forKey: Keys.lastAutoClean)
            return
        }
        guard now - last >= Double(autoCleanDays) * 86_400 else { return }
        await runAutoClean()
    }

    var nextAutoCleanText: String {
        guard autoCleanDays > 0 else { return "kapalı" }
        let last = UserDefaults.standard.double(forKey: Keys.lastAutoClean)
        guard last > 0 else { return "bir periyot sonra" }
        let next = Date(timeIntervalSince1970: last + Double(autoCleanDays) * 86_400)
        let f = DateFormatter()
        f.locale = Locale(identifier: "tr_TR")
        f.dateFormat = "d MMMM"
        return f.string(from: next)
    }

    func runAutoClean() async {
        guard !isCleaning else { return }
        let ids = categories.filter { $0.quick && !$0.needsAdmin && !$0.needsConfirm && !$0.isUserData }.map(\.id)
        guard !ids.isEmpty else { return }
        isCleaning = true
        statusText = "Otomatik temizlik…"
        autoFreedKB = 0
        let before = await updateDisk()
        await Engine.run(["temizle"] + ids) { f in
            if f.first == "DONE", f.count >= 3 {
                self.autoFreedKB += Int64(f[2]) ?? 0
            }
        }
        let after = await updateDisk()
        let total = max(autoFreedKB, after - before)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Keys.lastAutoClean)
        isCleaning = false
        statusText = ""
        await Engine.run(["kaydet", "otomatik", String(total)]) { _ in }
        Notifier.send(title: "Otomatik temizlik bitti", body: "\(Fmt.size(total)) yer açıldı. Açık uygulamaların dosyalarına dokunulmadı.")
        await loadHistory()
        await refresh()
    }

    // MARK: Uygulama kapatma / yeniden açma (⌘Q ile aynı: kibar kapanış)

    private func quitApps(_ apps: [BusyApp]) async -> [URL] {
        let me = ProcessInfo.processInfo.processIdentifier
        var targets: [NSRunningApplication] = []
        for app in apps {
            for running in NSWorkspace.shared.runningApplications {
                guard running.processIdentifier != me,
                      running.bundleIdentifier != "com.apple.finder" else { continue }
                let byID = !app.bundleID.isEmpty && running.bundleIdentifier == app.bundleID
                let byName = running.localizedName == app.name
                if (byID || byName) && !targets.contains(running) { targets.append(running) }
            }
        }
        let pairs = targets.map { ($0, $0.bundleURL) }
        for app in targets { _ = app.terminate() }
        for _ in 0..<30 {
            if targets.allSatisfy({ $0.isTerminated }) { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return pairs.compactMap { pair in pair.0.isTerminated ? pair.1 : nil }
    }

    private func reopenApps(_ urls: [URL]) {
        for url in urls {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        }
    }

    // MARK: Kategori detayı ve hariç tutma

    func openDetail(_ cat: CleanCategory) {
        detailItems = []
        isLoadingDetail = true
        detailCategory = cat
        Task {
            await Engine.run(["detay", cat.id]) { f in
                if f.first == "ITEM", f.count >= 4 {
                    self.detailItems.append(DetailItem(path: f[2], kb: Int64(f[1]) ?? 0, excluded: f[3] == "1"))
                }
            }
            isLoadingDetail = false
        }
    }

    func loadExcluded() {
        let text = (try? String(contentsOf: Self.excludeFile, encoding: .utf8)) ?? ""
        excluded = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    func setExcluded(_ path: String, _ value: Bool) {
        if value {
            if !excluded.contains(path) { excluded.append(path) }
        } else {
            excluded.removeAll { $0 == path }
        }
        try? FileManager.default.createDirectory(at: Self.dataDir, withIntermediateDirectories: true)
        let text = excluded.isEmpty ? "" : excluded.joined(separator: "\n") + "\n"
        try? text.write(to: Self.excludeFile, atomically: true, encoding: .utf8)
        if let i = detailItems.firstIndex(where: { $0.path == path }) { detailItems[i].excluded = value }
    }

    // MARK: Büyük dosyalar

    func scanBig() async {
        guard !isScanningBig else { return }
        isScanningBig = true
        bigFiles = []
        bigMessage = ""
        await Engine.run(["buyuk"]) { f in
            if f.first == "BIG", f.count >= 3 {
                self.bigFiles.append(BigFile(kb: Int64(f[1]) ?? 0, path: f[2]))
            }
        }
        isScanningBig = false
        bigScanned = true
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// Kural 1: kullanıcı verisi — yalnızca onayla ve geri alınabilir şekilde (Çöp Kutusu'na)
    func recycle(_ file: BigFile) async {
        pendingRecycle = nil
        let url = URL(fileURLWithPath: file.path)
        let ok: Bool = await withCheckedContinuation { continuation in
            NSWorkspace.shared.recycle([url]) { _, error in
                continuation.resume(returning: error == nil)
            }
        }
        if ok && !FileManager.default.fileExists(atPath: file.path) {
            bigFiles.removeAll { $0.path == file.path }
            bigMessage = "\(file.name) Çöp Kutusu'na taşındı (\(Fmt.size(file.kb))). Geri almak için Çöp Kutusu'ndan geri koyabilirsin."
            await updateDisk()
        } else {
            bigMessage = "\(file.name) taşınamadı — macOS izin vermedi, zorlanmadı."
        }
    }

    // MARK: Geçmiş

    func loadHistory() async {
        history = []
        await Engine.run(["gecmis"]) { f in
            if f.first == "H", f.count >= 4 {
                // en yenisi en üstte
                self.history.insert(HistoryItem(date: f[1], mode: f[2], kb: Int64(f[3]) ?? 0), at: 0)
            }
        }
    }

    // MARK: Ayarlar

    func refreshLoginStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            settingsMessage = ""
        } catch {
            settingsMessage = "Ayarlanamadı: \(error.localizedDescription)"
        }
        refreshLoginStatus()
    }

    func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }
}
