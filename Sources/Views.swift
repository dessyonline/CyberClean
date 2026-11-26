import SwiftUI
import AppKit

private let trLocale = Locale(identifier: "tr_TR")

struct ContentView: View {
    @EnvironmentObject var model: CleanerModel

    var body: some View {
        ZStack {
            CyberBackground()
            VStack(spacing: 0) {
                HeaderView()
                CyberTabs()
                    .padding(.top, 6)
                    .padding(.bottom, 14)
                Group {
                    switch model.tab {
                    case 0: CleanView()
                    case 1: SpeedView()
                    case 2: UninstallView()
                    case 3: BigFilesView()
                    default: HistoryView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .preferredColorScheme(model.colorScheme)
        .sheet(isPresented: $model.showSheet) {
            CleaningSheet().environmentObject(model)
        }
    }
}

// MARK: Başlık

struct HeaderView: View {
    @EnvironmentObject var model: CleanerModel

    private var lastText: String {
        guard let last = model.history.first else { return "Henüz temizlik yapılmadı" }
        return "Son temizlik \(last.date) · \(Fmt.size(last.kb)) · toplam \(Fmt.size(model.historyTotalKB))"
    }

    var body: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 5) {
                Text("CyberClean")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(Cyber.text)
                Text(lastText)
                    .font(Cyber.mono(11))
                    .foregroundColor(Cyber.dim)
                    .lineLimit(1)
            }
            Spacer()
            RingGauge(value: model.usedFraction,
                      color: Cyber.level(model.usedFraction),
                      label: "%" + String(Int((model.usedFraction * 100).rounded())),
                      caption: "Disk",
                      size: 76)
            VStack(alignment: .leading, spacing: 4) {
                Text(Fmt.size(model.diskAvailKB))
                    .font(Cyber.mono(19, .bold))
                    .foregroundColor(Cyber.text)
                Text("boş / " + Fmt.size(model.diskTotalKB))
                    .font(Cyber.mono(10, .medium))
                    .foregroundColor(Cyber.dim)
                if model.quickKB > 0 {
                    Text("+" + Fmt.size(model.quickKB) + " açılabilir")
                        .font(Cyber.mono(10, .semibold))
                        .foregroundColor(Cyber.green)
                }
            }
            .frame(minWidth: 120, alignment: .leading)
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }
}

struct CyberTabs: View {
    @EnvironmentObject var model: CleanerModel

    private let titles = ["Temizlik", "Hızlandır", "Kaldırıcı", "Büyük dosyalar", "Geçmiş"]
    private let icons = ["sparkles", "bolt.fill", "xmark.bin", "doc.text.magnifyingglass", "chart.bar.fill"]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<titles.count, id: \.self) { i in
                let selected = model.tab == i
                Button {
                    model.tab = i
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: icons[i])
                        Text(titles[i])
                        Text("⌘\(i + 1)")
                            .font(.system(size: 10.5))
                            .foregroundColor(Cyber.dim.opacity(0.8))
                    }
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundColor(selected ? Cyber.text : Cyber.dim)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selected ? Cyber.cyan.opacity(0.12) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
                .help("\(titles[i]) (⌘\(i + 1))")
            }
        }
    }
}

struct NeonIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(color.opacity(0.10))
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .regular))
                .foregroundColor(color)
        }
        .frame(width: size, height: size)
    }
}

// MARK: Temizlik sekmesi

struct CleanView: View {
    @EnvironmentObject var model: CleanerModel

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                ForEach(Preset.allCases) { preset in
                    Button(preset.rawValue) { model.apply(preset) }
                        .buttonStyle(NeonButtonStyle(prominent: model.preset == preset, compact: true))
                }
                Spacer()
                if model.isMeasuring {
                    Text("Taranıyor…")
                        .font(Cyber.mono(11, .semibold))
                        .foregroundColor(Cyber.cyan)
                }
                Button {
                    Task { await model.refresh() }
                } label: {
                    Label("Yeniden tara", systemImage: "arrow.clockwise")
                }
                .help("Yeniden tara (⌘R)")
                .buttonStyle(NeonButtonStyle(prominent: false, compact: true))
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.isMeasuring || model.isCleaning)
            }

            if model.isMeasuring {
                ScanLine()
            }

            if !model.breakdown.isEmpty {
                SpaceBreakdownBar(cats: model.breakdown)
                    .cyberPanel(padding: 12)
            }

            if model.categories.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                    Text("Disk taranıyor…")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Cyber.text)
                    Text("Önbellekler, loglar ve artık dosyalar ölçülüyor. Hiçbir şey silinmez.")
                        .font(.system(size: 12))
                        .foregroundColor(Cyber.dim)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.categories) { cat in
                            CategoryCard(cat: cat)
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 2)
                }
            }

            footer
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
        .sheet(item: $model.detailCategory) { cat in
            DetailSheet(category: cat).environmentObject(model)
        }
    }

    private var footer: some View {
        let disabled = !model.hasSelection || model.isMeasuring || model.isCleaning
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Seçili")
                    .font(Cyber.mono(10, .semibold))
                    .foregroundColor(Cyber.dim)
                Text(Fmt.size(model.selectedKB))
                    .font(Cyber.mono(24, .heavy))
                    .foregroundStyle(Cyber.accent)
            }
            Spacer()
            HStack(spacing: 12) {
                Label("şifre ister", systemImage: "lock.fill")
                Label("ayrı onay", systemImage: "hand.raised.fill")
            }
            .font(Cyber.mono(10))
            .foregroundColor(Cyber.dim)
            Button {
                model.startCleaning()
            } label: {
                HStack(spacing: 8) {
                    Label("Temizle", systemImage: "bolt.fill")
                    Text("⌘⏎").font(.system(size: 11)).opacity(0.7)
                }
                .frame(minWidth: 130)
            }
            .help("Seçilenleri temizle (⌘⏎)")
            .buttonStyle(NeonButtonStyle())
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(disabled)
            .opacity(disabled ? 0.45 : 1)
        }
        .cyberPanel(padding: 14)
    }
}

struct CategoryCard: View {
    @EnvironmentObject var model: CleanerModel
    let cat: CleanCategory

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { cat.selected }, set: { model.setSelected(cat.id, $0) }))
                .toggleStyle(NeonCheckStyle(color: cat.neon))
                .labelsHidden()
            NeonIcon(symbol: cat.symbol, color: cat.neon)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(cat.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Cyber.text)
                    if cat.needsAdmin {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9))
                            .foregroundColor(Cyber.dim)
                            .help("Yönetici şifresi ister")
                    }
                    if cat.needsConfirm {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 9))
                            .foregroundColor(Cyber.amber)
                            .help("Ayrıca onay ister, en son silinir")
                    }
                }
                Text(cat.desc)
                    .font(.system(size: 11))
                    .foregroundColor(Cyber.dim)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if cat.measured {
                Text(cat.displaySize)
                    .font(Cyber.mono(13, cat.kb > 0 ? .bold : .regular))
                    .foregroundColor(cat.kb > 0 ? Cyber.text : Cyber.dim)
            } else {
                ProgressView().controlSize(.small)
            }
            if cat.canShowDetail {
                Button {
                    model.openDetail(cat)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Cyber.cyan)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Cyber.cyan.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .help("İçindekileri gör, istemediğini hariç tut")
            } else {
                Color.clear.frame(width: 22, height: 22)
            }
        }
        .cyberPanel(glow: cat.neon, highlighted: cat.selected, padding: 11)
        .contentShape(Rectangle())
        .onTapGesture { model.setSelected(cat.id, !cat.selected) }
    }
}

// MARK: Büyük dosyalar

struct BigFilesView: View {
    @EnvironmentObject var model: CleanerModel

    private var recycleBinding: Binding<Bool> {
        Binding(get: { model.pendingRecycle != nil }, set: { if !$0 { model.pendingRecycle = nil } })
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    SectionLabel(text: "500 MB üstü dosyalar")
                    Text("Kendiliğinden hiçbir şey silinmez. İstediğini onayınla Çöp Kutusu'na taşırsın; oradan geri alınabilir.")
                        .font(.system(size: 11))
                        .foregroundColor(Cyber.dim)
                }
                Spacer()
                Button {
                    Task { await model.scanBig() }
                } label: {
                    Label(model.isScanningBig ? "Taranıyor…" : (model.bigScanned ? "Yeniden tara" : "Tara"),
                          systemImage: "magnifyingglass")
                }
                .buttonStyle(NeonButtonStyle(prominent: !model.bigScanned, compact: true))
                .disabled(model.isScanningBig)
            }
            if model.isScanningBig { ScanLine(color: Cyber.magenta) }
            if !model.bigMessage.isEmpty {
                Text(model.bigMessage)
                    .font(Cyber.mono(11))
                    .foregroundColor(Cyber.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if model.bigFiles.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 44))
                        .foregroundColor(Cyber.cyan.opacity(0.5))
                    Text(model.isScanningBig ? "Taranıyor… birkaç dakika sürebilir." :
                            (model.bigScanned ? "500 MB üstü dosya bulunamadı." : "Ana klasörünü taramak için TARA'ya bas."))
                        .font(Cyber.mono(12))
                        .foregroundColor(Cyber.dim)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.bigFiles) { file in
                            bigRow(file)
                        }
                    }
                    .padding(2)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
        // Dosya `presenting:` ile uyarıya verilir: SwiftUI kapanışta pendingRecycle'ı düğme eyleminden
        // önce sıfırladığı için eskiden "Çöp Kutusu'na Taşı" hiçbir şey yapmıyordu.
        .alert("Çöp Kutusu'na taşınsın mı?", isPresented: recycleBinding, presenting: model.pendingRecycle) { file in
            Button("Çöp Kutusu'na Taşı", role: .destructive) {
                Task { await model.recycle(file) }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: { file in
            Text("\(file.displayPath) · \(Fmt.size(file.kb)). Kalıcı silinmez; Çöp Kutusu'ndan geri koyabilirsin.")
        }
    }

    private func bigRow(_ file: BigFile) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                .resizable()
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Cyber.text)
                    .lineLimit(1)
                Text(file.displayPath)
                    .font(Cyber.mono(10))
                    .foregroundColor(Cyber.dim)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text(Fmt.size(file.kb))
                .font(Cyber.mono(13, .bold))
                .foregroundColor(Cyber.text)
            Button {
                model.reveal(file.path)
            } label: {
                Image(systemName: "arrow.up.forward.app")
            }
            .buttonStyle(NeonButtonStyle(prominent: false, compact: true))
            .help("Finder'da göster")
            Button {
                model.pendingRecycle = file
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(NeonButtonStyle(prominent: false, color: Cyber.red, compact: true))
            .help("Çöp Kutusu'na taşı (geri alınabilir)")
        }
        .cyberPanel(padding: 10)
    }
}

// MARK: Geçmiş

struct HistoryView: View {
    @EnvironmentObject var model: CleanerModel

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                SectionLabel(text: "Temizlik geçmişi")
                Spacer()
                Text("Toplam " + Fmt.size(model.historyTotalKB))
                    .font(Cyber.mono(13, .bold))
                    .foregroundStyle(Cyber.accent)
            }
            if model.history.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "clock")
                        .font(.system(size: 44))
                        .foregroundColor(Cyber.cyan.opacity(0.5))
                    Text("Henüz kayıt yok.").font(Cyber.mono(12)).foregroundColor(Cyber.dim)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                HistoryChart(items: Array(model.history.prefix(14).reversed()))
                    .cyberPanel(padding: 14)
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(model.history) { item in
                            HStack(spacing: 12) {
                                Text(item.date).font(Cyber.mono(12)).foregroundColor(Cyber.text)
                                Text(item.mode)
                                    .font(Cyber.mono(10, .semibold))
                                    .foregroundColor(Cyber.dim)
                                Spacer()
                                Text(Fmt.size(item.kb))
                                    .font(Cyber.mono(13, .bold))
                                    .foregroundColor(Cyber.text)
                            }
                            .cyberPanel(padding: 10)
                        }
                    }
                    .padding(2)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
    }
}
