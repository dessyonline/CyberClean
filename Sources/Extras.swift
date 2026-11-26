import SwiftUI
import AppKit
import Charts
import UserNotifications

// MARK: Bildirimler

enum Notifier {
    static func send(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(request, withCompletionHandler: nil)
        }
    }
}

// MARK: Temizlenebilir alanın dağılımı

struct SpaceBreakdownBar: View {
    let cats: [CleanCategory]

    private var total: Int64 { max(1, cats.reduce(0) { $0 + $1.kb }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel(text: "Temizlenebilir alan")
                Spacer()
                Text(Fmt.size(total))
                    .font(Cyber.mono(12, .bold))
                    .foregroundColor(Cyber.text)
            }
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(cats.enumerated()), id: \.element.id) { index, cat in
                        Rectangle()
                            .fill(Cyber.cyan.opacity(shade(index)))
                            .frame(width: segmentWidth(cat, in: geo.size.width))
                            .help("\(cat.name): \(Fmt.size(cat.kb))")
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            HStack(spacing: 14) {
                ForEach(Array(cats.prefix(4).enumerated()), id: \.element.id) { index, cat in
                    HStack(spacing: 5) {
                        Circle().fill(Cyber.cyan.opacity(shade(index))).frame(width: 7, height: 7)
                        Text(cat.name).foregroundColor(Cyber.text).lineLimit(1)
                        Text(Fmt.size(cat.kb)).foregroundColor(Cyber.dim)
                    }
                    .font(Cyber.mono(10))
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// Tek renk, sıraya göre açılan tonlar
    private func shade(_ index: Int) -> Double {
        max(0.25, 0.95 - Double(index) * 0.17)
    }

    private func segmentWidth(_ cat: CleanCategory, in width: CGFloat) -> CGFloat {
        let usable = width - CGFloat(max(0, cats.count - 1)) * 2
        return max(3, usable * CGFloat(Double(cat.kb) / Double(total)))
    }
}

// MARK: Geçmiş grafiği

struct HistoryChart: View {
    let items: [HistoryItem]

    var body: some View {
        Chart(items) { item in
            BarMark(
                x: .value("Tarih", item.shortDate),
                y: .value("GB", Double(item.kb) / 1_048_576)
            )
            .foregroundStyle(Cyber.cyan.opacity(0.85))
            .cornerRadius(4)
        }
        .chartYAxisLabel("GB")
        .frame(height: 160)
    }
}

// MARK: Kategori detayı

struct DetailSheet: View {
    @EnvironmentObject var model: CleanerModel
    let category: CleanCategory

    private var summary: String {
        let included = model.detailItems.filter { !$0.excluded }
        let kb = included.reduce(0) { $0 + $1.kb }
        let skipped = model.detailItems.count - included.count
        var text = "\(included.count) öğe · \(Fmt.size(kb)) temizlenecek"
        if skipped > 0 { text += " · \(skipped) hariç" }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                NeonIcon(symbol: category.symbol, color: category.neon, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(category.name)
                        .font(Cyber.mono(16, .bold))
                        .foregroundColor(Cyber.text)
                    Text("İşaretini kaldırdığın öğe bu ve sonraki bütün temizliklerde atlanır.")
                        .font(.system(size: 12))
                        .foregroundColor(Cyber.dim)
                }
                Spacer()
            }

            if model.isLoadingDetail && model.detailItems.isEmpty {
                VStack(spacing: 10) {
                    ScanLine()
                    Text("İçerik ölçülüyor…").font(Cyber.mono(11, .semibold)).foregroundColor(Cyber.cyan)
                }
                .frame(maxWidth: .infinity, minHeight: 340)
            } else if model.detailItems.isEmpty {
                Text("Burada temizlenecek bir şey yok.")
                    .font(Cyber.mono(12))
                    .foregroundColor(Cyber.dim)
                    .frame(maxWidth: .infinity, minHeight: 340)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(model.detailItems) { item in
                            detailRow(item)
                        }
                    }
                    .padding(2)
                }
                .frame(minHeight: 340)
            }

            HStack {
                Text(summary).font(Cyber.mono(11)).foregroundColor(Cyber.dim)
                Spacer()
                Button("Tamam") { model.detailCategory = nil }
                    .buttonStyle(NeonButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 680)
        .background(CyberBackground())
        .preferredColorScheme(model.colorScheme)
        .onDisappear {
            Task { await model.refresh() }
        }
    }

    private func detailRow(_ item: DetailItem) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { !item.excluded }, set: { model.setExcluded(item.path, !$0) }))
                .toggleStyle(NeonCheckStyle(color: category.neon))
                .labelsHidden()
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                .resizable()
                .frame(width: 22, height: 22)
                .opacity(item.excluded ? 0.4 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(item.excluded ? Cyber.dim : Cyber.text)
                    .lineLimit(1)
                Text(item.parent)
                    .font(Cyber.mono(9.5))
                    .foregroundColor(Cyber.dim)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if item.excluded {
                Text("Hariç")
                    .font(Cyber.mono(9, .bold))
                    .foregroundColor(Cyber.amber)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay(Capsule().stroke(Cyber.amber.opacity(0.6), lineWidth: 1))
            }
            Text(Fmt.size(item.kb))
                .font(Cyber.mono(12, .bold))
                .foregroundColor(item.excluded ? Cyber.dim : Cyber.text)
            Button {
                model.reveal(item.path)
            } label: {
                Image(systemName: "arrow.up.forward.app")
            }
            .buttonStyle(NeonButtonStyle(prominent: false, compact: true))
            .help("Finder'da göster")
        }
        .cyberPanel(glow: category.neon, highlighted: false, padding: 9)
    }
}

// MARK: Menü çubuğu

struct MenuBarLabel: View {
    @EnvironmentObject var model: CleanerModel

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "bolt.fill")
            Text(model.menuBarTitle)
        }
    }
}

struct MenuBarView: View {
    @EnvironmentObject var model: CleanerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("CyberClean")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Cyber.text)
                    Text(Fmt.size(model.diskAvailKB) + " boş / " + Fmt.size(model.diskTotalKB))
                        .font(Cyber.mono(10))
                        .foregroundColor(Cyber.dim)
                }
                Spacer()
            }
            NeonBar(fraction: model.usedFraction, color: Cyber.level(model.usedFraction))
            if model.isCleaning {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(model.statusText).font(Cyber.mono(10)).foregroundColor(Cyber.text).lineLimit(1)
                }
            } else if model.quickKB > 0 {
                Text("Hızlı temizlik ~" + Fmt.size(model.quickKB) + " açabilir")
                    .font(Cyber.mono(10.5))
                    .foregroundColor(Cyber.green)
            }
            Button {
                model.quickCleanFromMenuBar()
            } label: {
                Label("Hızlı temizlik", systemImage: "bolt.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(NeonButtonStyle())
            .disabled(model.isCleaning)
            .opacity(model.isCleaning ? 0.5 : 1)
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath").foregroundColor(Cyber.dim)
                Text("Otomatik temizlik").font(.system(size: 12)).foregroundColor(Cyber.text)
                Spacer()
                Picker("", selection: Binding(get: { model.autoCleanDays }, set: { model.autoCleanDays = $0 })) {
                    Text("Kapalı").tag(0)
                    Text("Haftalık").tag(7)
                    Text("Aylık").tag(30)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 100)
            }
            HStack(spacing: 10) {
                Button("Pencere") { model.openMainWindow() }
                    .buttonStyle(NeonButtonStyle(prominent: false, compact: true))
                Spacer()
                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(NeonButtonStyle(prominent: false, compact: true))
                .help("Yeniden tara")
                .disabled(model.isMeasuring || model.isCleaning)
                Button("Çık") { NSApp.terminate(nil) }
                    .buttonStyle(NeonButtonStyle(prominent: false, color: Cyber.red, compact: true))
            }
        }
        .padding(16)
        .frame(width: 300)
        .background(CyberBackground())
        .preferredColorScheme(model.colorScheme)
    }
}

// MARK: Ayarlar

struct SettingsView: View {
    @EnvironmentObject var model: CleanerModel

    var body: some View {
        Form {
            Section("Menü çubuğu ve uyarılar") {
                Toggle("Menü çubuğunda göster", isOn: Binding(
                    get: { model.showMenuBarSetting },
                    set: { model.showMenuBarSetting = $0 }))
                if model.showMenuBarSetting != model.menuBarAtLaunch {
                    HStack {
                        Text("Değişiklik uygulama yeniden açılınca geçerli.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Yeniden Başlat") { model.relaunch() }
                    }
                }
                Picker("Düşük disk uyarısı", selection: Binding(
                    get: { model.lowDiskGB },
                    set: { model.lowDiskGB = $0 })) {
                    Text("Kapalı").tag(0)
                    Text("10 GB altına inince").tag(10)
                    Text("20 GB altına inince").tag(20)
                    Text("30 GB altına inince").tag(30)
                    Text("50 GB altına inince").tag(50)
                }
            }
            Section("Görünüm") {
                Picker("Tema", selection: Binding(get: { model.appearance }, set: { model.appearance = $0 })) {
                    Text("Sistemle aynı").tag(0)
                    Text("Açık").tag(1)
                    Text("Koyu").tag(2)
                }
                .pickerStyle(.segmented)
            }
            Section("Otomatik temizlik") {
                Picker("Sıklık", selection: Binding(get: { model.autoCleanDays }, set: { model.autoCleanDays = $0 })) {
                    Text("Kapalı").tag(0)
                    Text("Haftalık").tag(7)
                    Text("Aylık").tag(30)
                }
                if model.autoCleanDays > 0 {
                    HStack {
                        Text("Sonraki: \(model.nextAutoCleanText)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Şimdi çalıştır") { Task { await model.runAutoClean() } }
                            .disabled(model.isCleaning)
                    }
                }
                Text("Yalnızca hızlı temizlik kategorileri; şifre istemez, uygulama kapatmaz, açık uygulamaların dosyalarını atlar. Çöp Kutusu'na ve İndirilenler'e dokunmaz. Uygulama (ya da menü çubuğu simgesi) açıkken çalışır.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Başlangıç") {
                Toggle("Mac açılınca otomatik başlat", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }))
                if !model.settingsMessage.isEmpty {
                    Text(model.settingsMessage).font(.caption).foregroundStyle(.red)
                }
            }
            Section("Hariç tutulanlar") {
                if model.excluded.isEmpty {
                    Text("Yok. Bir kategorinin yanındaki › düğmesinden istediğin klasörü hariç tutabilirsin.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.excluded, id: \.self) { path in
                        HStack {
                            Text((path as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                model.setExcluded(path, false)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .help("Tekrar temizlensin")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 640)
        .preferredColorScheme(model.colorScheme)
        .tint(Cyber.cyan)
        .onAppear {
            model.refreshLoginStatus()
            model.loadExcluded()
        }
    }
}
