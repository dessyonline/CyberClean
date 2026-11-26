import SwiftUI
import AppKit

struct InstalledApp: Identifiable, Equatable {
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    var id: String { url.path }
    /// SIP korumalı, kaldırılamayan uygulamalar
    var isProtected: Bool { bundleID == "com.apple.Safari" }
}

struct Leftover: Identifiable, Equatable {
    let path: String
    let kind: String
    var kb: Int64
    var selected: Bool
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var displayPath: String { (path as NSString).abbreviatingWithTildeInPath }
}

/// Uygulama kaldırıcı: uygulamayı ve ~/Library'deki artıklarını onayla Çöp Kutusu'na taşır (geri alınabilir).
@MainActor
final class UninstallModel: ObservableObject {
    static let shared = UninstallModel()

    @Published var apps: [InstalledApp] = []
    @Published var query = ""
    @Published var selectedApp: InstalledApp?
    @Published var appKB: Int64 = 0
    @Published var leftovers: [Leftover] = []
    @Published var isLoading = false
    @Published var isScanning = false
    @Published var isRemoving = false
    @Published var askConfirm = false
    @Published var message = ""

    var filtered: [InstalledApp] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return apps }
        return apps.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var totalKB: Int64 {
        appKB + leftovers.filter { $0.selected }.reduce(0) { $0 + $1.kb }
    }

    func isRunning(_ app: InstalledApp) -> Bool {
        !runningInstances(of: app).isEmpty
    }

    /// Yol tutmasa da (farklı yoldan açılmış kopya) paket kimliği aynıysa açık sayılır.
    private func runningInstances(of app: InstalledApp) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { running in
            guard !running.isTerminated else { return false }
            if !app.bundleID.isEmpty && running.bundleIdentifier == app.bundleID { return true }
            return running.bundleURL?.path == app.url.path
        }
    }

    // MARK: Uygulama listesi

    func loadApps() {
        isLoading = true
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let me = Bundle.main.bundleIdentifier ?? ""
        var result: [InstalledApp] = []
        for dir in ["/Applications", "/Applications/Utilities", home + "/Applications"] {
            let items = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            for item in items where item.hasSuffix(".app") {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(item)
                guard let bundle = Bundle(url: url) else { continue }
                let bid = bundle.bundleIdentifier ?? ""
                if !me.isEmpty && bid == me { continue }
                var name = (item as NSString).deletingPathExtension
                if let display = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !display.isEmpty {
                    name = display
                }
                let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                result.append(InstalledApp(url: url, name: name, bundleID: bid, version: version))
            }
        }
        apps = result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        isLoading = false
    }

    // MARK: Artık dosyalar

    func select(_ app: InstalledApp) async {
        selectedApp = app
        leftovers = []
        appKB = 0
        message = ""
        isScanning = true

        let fm = FileManager.default
        let lib = fm.homeDirectoryForCurrentUser.path + "/Library"
        let fileName = app.url.deletingPathExtension().lastPathComponent
        var keys: [String] = []
        if !app.bundleID.isEmpty { keys.append(app.bundleID) }
        for k in [app.name, fileName] where k.count >= 3 && !k.contains("/") && !keys.contains(k) {
            keys.append(k)
        }

        var candidates: [(String, String)] = []
        for k in keys {
            candidates.append((lib + "/Application Support/" + k, "Uygulama verisi"))
            candidates.append((lib + "/Caches/" + k, "Önbellek"))
            candidates.append((lib + "/Logs/" + k, "Log"))
            candidates.append((lib + "/HTTPStorages/" + k, "Web verisi"))
            candidates.append((lib + "/WebKit/" + k, "Web verisi"))
            candidates.append((lib + "/Saved Application State/" + k + ".savedState", "Pencere durumu"))
            candidates.append((lib + "/Preferences/" + k + ".plist", "Ayarlar"))
            candidates.append((lib + "/Cookies/" + k + ".binarycookies", "Çerezler"))
            candidates.append((lib + "/Containers/" + k, "Uygulama kabı"))
            candidates.append((lib + "/Application Scripts/" + k, "Betikler"))
        }
        if !app.bundleID.isEmpty {
            let agents = lib + "/LaunchAgents"
            for f in (try? fm.contentsOfDirectory(atPath: agents)) ?? []
            where f.hasPrefix(app.bundleID) && f.hasSuffix(".plist") {
                candidates.append((agents + "/" + f, "Açılış öğesi"))
            }
            let groups = lib + "/Group Containers"
            for f in (try? fm.contentsOfDirectory(atPath: groups)) ?? [] where f.hasSuffix("." + app.bundleID) {
                candidates.append((groups + "/" + f, "Paylaşılan veri"))
            }
        }

        var seen = Set<String>()
        var found: [Leftover] = []
        for (path, kind) in candidates where !seen.contains(path) {
            seen.insert(path)
            if fm.fileExists(atPath: path) {
                found.append(Leftover(path: path, kind: kind, kb: 0, selected: true))
            }
        }

        let paths = [app.url.path] + found.map(\.path)
        let out = await Shell.run("/usr/bin/du", ["-sk"] + paths).output
        var sizes: [String: Int64] = [:]
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            if parts.count == 2 { sizes[String(parts[1])] = Int64(parts[0]) ?? 0 }
        }
        guard selectedApp == app else { return }   // bu arada başka uygulama seçildiyse
        appKB = sizes[app.url.path] ?? 0
        for i in found.indices { found[i].kb = sizes[found[i].path] ?? 0 }
        leftovers = found.sorted { $0.kb > $1.kb }
        isScanning = false
    }

    func setLeftover(_ id: String, _ value: Bool) {
        if let i = leftovers.firstIndex(where: { $0.id == id }) { leftovers[i].selected = value }
    }

    func quit(_ app: InstalledApp) {
        let targets = runningInstances(of: app)
        message = ""
        for running in targets { _ = running.terminate() }
        Task {
            // Eskiden 1,5 sn sonra bir kez bakılıyordu; geç kapanan uygulama "açık" görünmeye devam ediyordu.
            for _ in 0..<20 {
                if targets.allSatisfy({ $0.isTerminated }) { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            objectWillChange.send()
            if !targets.allSatisfy({ $0.isTerminated }) {
                message = "\(app.name) henüz kapanmadı; kaydedilmemiş bir iş için sana soruyor olabilir."
            }
        }
    }

    // MARK: Kaldırma (Kural 1: yalnızca onayla, geri alınabilir şekilde)

    func uninstall() async {
        guard let app = selectedApp, !isRemoving else { return }
        if app.isProtected { message = "\(app.name) macOS tarafından korunuyor, kaldırılamaz."; return }
        if isRunning(app) { message = "\(app.name) açık. Önce kapat."; return }
        isRemoving = true
        let chosen = leftovers.filter { $0.selected }
        let urls = [app.url] + chosen.map { URL(fileURLWithPath: $0.path) }
        let total = totalKB
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            NSWorkspace.shared.recycle(urls) { _, _ in c.resume() }
        }
        // Kural 3: gerçekten taşındı mı?
        let fm = FileManager.default
        let left = urls.filter { fm.fileExists(atPath: $0.path) }
        if left.isEmpty {
            message = "\(app.name) ve \(chosen.count) artık dosyası Çöp Kutusu'na taşındı (\(Fmt.size(total))). Geri almak için Çöp Kutusu'ndan geri koyabilirsin."
        } else if left.contains(app.url) {
            message = "\(app.name) taşınamadı: macOS izin vermedi, zorlanmadı. App Store uygulamalarını Launchpad'den silebilirsin."
        } else {
            message = "\(app.name) taşındı; \(left.count) artık dosya korumalı olduğu için atlandı."
        }
        if !fm.fileExists(atPath: app.url.path) {
            apps.removeAll { $0 == app }
            selectedApp = nil
            leftovers = []
            appKB = 0
        }
        isRemoving = false
        _ = await CleanerModel.shared.updateDisk()
    }
}

// MARK: Görünüm

struct UninstallView: View {
    @ObservedObject private var u = UninstallModel.shared

    private var confirmText: String {
        guard let app = u.selectedApp else { return "" }
        let n = u.leftovers.filter { $0.selected }.count
        return "\(app.name) ve \(n) artık dosyası (\(Fmt.size(u.totalKB))) Çöp Kutusu'na taşınır. Kalıcı silinmez; Çöp Kutusu'ndan geri koyabilirsin."
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            appList
                .frame(width: 290)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
        .onAppear { if u.apps.isEmpty { u.loadApps() } }
        .alert("Uygulama kaldırılsın mı?", isPresented: $u.askConfirm) {
            Button("Çöp Kutusu'na Taşı", role: .destructive) { Task { await u.uninstall() } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text(confirmText)
        }
    }

    private var appList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(text: "Uygulamalar")
                Spacer()
                Text("\(u.apps.count)").font(Cyber.mono(11)).foregroundColor(Cyber.dim)
            }
            TextField("Ara", text: $u.query)
                .textFieldStyle(.roundedBorder)
            if u.isLoading {
                ProgressView().frame(maxWidth: .infinity)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(u.filtered) { app in
                        appRow(app)
                    }
                }
            }
        }
        .cyberPanel(padding: 12)
    }

    private func appRow(_ app: InstalledApp) -> some View {
        let selected = u.selectedApp == app
        return Button {
            Task { await u.select(app) }
        } label: {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                    .resizable()
                    .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                        .foregroundColor(Cyber.text)
                        .lineLimit(1)
                    if !app.version.isEmpty {
                        Text(app.version).font(.system(size: 10.5)).foregroundColor(Cyber.dim).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Cyber.cyan.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detail: some View {
        if let app = u.selectedApp {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                        .resizable()
                        .frame(width: 54, height: 54)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.system(size: 17, weight: .semibold)).foregroundColor(Cyber.text)
                        Text(app.bundleID.isEmpty ? app.url.path : app.bundleID)
                            .font(.system(size: 11.5)).foregroundColor(Cyber.dim).lineLimit(1)
                        Text("Uygulama \(Fmt.size(u.appKB)) · toplam \(Fmt.size(u.totalKB))")
                            .font(Cyber.mono(12)).foregroundColor(Cyber.dim)
                    }
                    Spacer()
                }

                if u.isRunning(app) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.circle").foregroundColor(Cyber.amber)
                        Text("\(app.name) açık. Kaldırmadan önce kapatılmalı.")
                            .font(.system(size: 12)).foregroundColor(Cyber.text)
                        Spacer()
                        Button("Kapat (⌘Q)") { u.quit(app) }
                            .buttonStyle(NeonButtonStyle(prominent: false, compact: true))
                    }
                    .cyberPanel(padding: 10)
                }

                SectionLabel(text: "Artık dosyalar")
                if u.isScanning {
                    ScanLine()
                } else if u.leftovers.isEmpty {
                    Text("~/Library içinde bu uygulamaya ait artık dosya bulunmadı.")
                        .font(.system(size: 12)).foregroundColor(Cyber.dim)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(u.leftovers) { item in
                                leftoverRow(item)
                            }
                        }
                        .padding(2)
                    }
                }

                if !u.message.isEmpty {
                    Text(u.message).font(.system(size: 12)).foregroundColor(Cyber.dim)
                }
                Spacer(minLength: 0)
                HStack {
                    Text("Silinmez: Çöp Kutusu'na taşınır, geri alınabilir.")
                        .font(.system(size: 11.5)).foregroundColor(Cyber.dim)
                    Spacer()
                    Button(u.isRemoving ? "Taşınıyor…" : "Kaldır") { u.askConfirm = true }
                        .buttonStyle(NeonButtonStyle(color: Cyber.red))
                        .disabled(u.isScanning || u.isRemoving || app.isProtected || u.isRunning(app))
                        .opacity(u.isScanning || u.isRemoving || app.isProtected || u.isRunning(app) ? 0.45 : 1)
                }
            }
            .cyberPanel(padding: 16)
        } else {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "xmark.bin")
                    .font(.system(size: 40))
                    .foregroundColor(Cyber.cyan.opacity(0.6))
                Text("Soldan bir uygulama seç")
                    .font(.system(size: 14, weight: .medium)).foregroundColor(Cyber.text)
                Text("Uygulama, ayarları, önbellekleri ve diğer artıklarıyla birlikte Çöp Kutusu'na taşınır.")
                    .font(.system(size: 12)).foregroundColor(Cyber.dim)
                    .multilineTextAlignment(.center)
                if !u.message.isEmpty {
                    Text(u.message).font(.system(size: 12)).foregroundColor(Cyber.green)
                        .multilineTextAlignment(.center)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
            .cyberPanel()
        }
    }

    private func leftoverRow(_ item: Leftover) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { item.selected }, set: { u.setLeftover(item.id, $0) }))
                .toggleStyle(NeonCheckStyle())
                .labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
                Text(item.kind).font(.system(size: 12.5, weight: .medium)).foregroundColor(Cyber.text)
                Text(item.displayPath)
                    .font(.system(size: 10.5)).foregroundColor(Cyber.dim)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(Fmt.size(item.kb)).font(Cyber.mono(12, .medium)).foregroundColor(Cyber.text)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "arrow.up.forward.app")
            }
            .buttonStyle(NeonButtonStyle(prominent: false, compact: true))
            .help("Finder'da göster")
        }
        .cyberPanel(padding: 8)
    }
}
