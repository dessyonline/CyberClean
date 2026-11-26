import SwiftUI

enum CorePhase { case idle, working, done }

/// Sakin temizlik göstergesi: yumuşak bir ilerleme halkası, çalışırken içte yavaşça dönen ince bir yay.
struct CyberCore: View {
    let phase: CorePhase
    let progress: Double
    let doneAt: Date?
    var size: CGFloat = 260

    private var color: Color { phase == .done ? Cyber.green : Cyber.cyan }
    private var shown: Double { phase == .done ? 1 : max(0, min(1, progress)) }

    var body: some View {
        ZStack {
            Circle().stroke(Cyber.line, lineWidth: 10)
            Circle()
                .trim(from: 0, to: max(0.001, shown))
                .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.6), value: shown)
            if phase == .working {
                TimelineView(.animation) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    Circle()
                        .trim(from: 0, to: 0.16)
                        .stroke(Cyber.cyan.opacity(0.35), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 2.4) / 2.4 * 360))
                        .padding(20)
                }
            }
        }
        .padding(6)
        .frame(width: size, height: size)
    }
}

/// Bitişte gösterilen sade onay satırı
struct DoneBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(color)
    }
}

// MARK: Temizlik penceresi

struct CleaningSheet: View {
    @EnvironmentObject var model: CleanerModel

    private var trashBinding: Binding<Bool> {
        Binding(get: { model.askTrash }, set: { if !$0 { model.answerTrash(false) } })
    }

    private var busyBinding: Binding<Bool> {
        Binding(get: { model.askBusy }, set: { if !$0 { model.answerBusy(.cancel) } })
    }

    private var downloadsBinding: Binding<Bool> {
        Binding(get: { model.askDownloads }, set: { if !$0 { model.answerDownloads(false) } })
    }

    private var phase: CorePhase {
        if model.isCleaning { return .working }
        return model.summary == nil ? .idle : .done
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                SectionLabel(text: "Temizlik")
                Spacer()
                Text(model.statusText)
                    .font(.system(size: 12))
                    .foregroundColor(Cyber.dim)
                    .lineLimit(1)
            }

            HStack(alignment: .center, spacing: 24) {
                ZStack {
                    CyberCore(phase: phase, progress: model.progress, doneAt: model.doneAt, size: 260)
                    coreReadout
                }
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(model.steps) { step in
                            StepRow(step: step)
                        }
                    }
                }
                .frame(height: 260)
            }

            if let summary = model.summary {
                SummaryCard(summary: summary)
            }

            HStack {
                if phase == .done {
                    DoneBadge(text: "Sistem temiz", color: Cyber.green)
                }
                Spacer()
                Button(model.isCleaning ? "Çalışıyor…" : "Kapat") {
                    model.showSheet = false
                }
                .buttonStyle(NeonButtonStyle(prominent: !model.isCleaning))
                .keyboardShortcut(.defaultAction)
                .disabled(model.isCleaning)
                .opacity(model.isCleaning ? 0.5 : 1)
            }
        }
        .padding(26)
        .frame(width: 780)
        .background(CyberBackground())
        .preferredColorScheme(model.colorScheme)
        .interactiveDismissDisabled(model.isCleaning)
        .alert("Çöp Kutusu kalıcı olarak boşaltılsın mı?", isPresented: trashBinding) {
            Button("Kalıcı Olarak Sil", role: .destructive) { model.answerTrash(true) }
            Button("Dokunma", role: .cancel) { model.answerTrash(false) }
        } message: {
            Text("\(model.trashLabel) · Bunlar senin attığın dosyalar; silinince geri alınamaz. Diğer her şeyden sonra, en son silinir.")
        }
        .alert("Eski indirilenler Çöp Kutusu'na taşınsın mı?", isPresented: downloadsBinding) {
            Button("Çöp Kutusu'na Taşı") { model.answerDownloads(true) }
            Button("Dokunma", role: .cancel) { model.answerDownloads(false) }
        } message: {
            Text("İndirilenler'de 90 günden önce gelmiş öğeler (\(model.downloadsLabel)). Kalıcı silinmez; Çöp Kutusu'ndan geri koyabilirsin. Çöp Kutusu'nu boşaltırsan bunlar boşaltmadan sonra taşınır.")
        }
        .alert("Açık uygulamalar var", isPresented: busyBinding) {
            Button("Kapat (⌘Q) ve Devam Et") { model.answerBusy(.quit) }
            Button("Bunları Atla") { model.answerBusy(.skip) }
            Button("Vazgeç", role: .cancel) { model.answerBusy(.cancel) }
        } message: {
            Text("\(model.busyNames) açık. Açıkken dosyalarını silmek bozulmaya ya da dosyaların hemen geri oluşmasına yol açar. Kapatılırsa iş bitince yeniden açılırlar.")
        }
    }

    private var coreReadout: some View {
        TimelineView(.animation) { timeline in
            VStack(spacing: 4) {
                Text(Fmt.size(model.displayedCounter(at: timeline.date)))
                    .font(Cyber.mono(26, .semibold))
                    .foregroundColor(Cyber.text)
                Text(phase == .done ? "temizlendi" : (phase == .working ? "temizleniyor" : "hazır"))
                    .font(.system(size: 12))
                    .foregroundColor(Cyber.dim)
                Text(verbatim: "%" + String(Int(((phase == .done ? 1 : model.progress) * 100).rounded())))
                    .font(Cyber.mono(12, .medium))
                    .foregroundColor(phase == .done ? Cyber.green : Cyber.cyan)
            }
        }
    }
}

struct StepRow: View {
    let step: CleanStep

    private var detail: String {
        var parts: [String] = []
        if step.ok > 0 { parts.append("\(step.ok) silindi") }
        if step.prot > 0 { parts.append("\(step.prot) korumalı, atlandı") }
        if step.busy > 0 { parts.append("\(step.busy) kullanımda, atlandı") }
        if !step.note.isEmpty { parts.append(step.note) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Group {
                switch step.state {
                case .waiting:
                    Image(systemName: "circle").foregroundColor(Cyber.dim.opacity(0.6))
                case .running:
                    ProgressView().controlSize(.small)
                case .done:
                    Image(systemName: "checkmark.circle.fill").foregroundColor(Cyber.green)
                case .skipped:
                    Image(systemName: "minus.circle").foregroundColor(Cyber.amber)
                }
            }
            .font(.system(size: 14))
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(step.state == .waiting ? Cyber.dim : Cyber.text)
                    .lineLimit(1)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 11)).foregroundColor(Cyber.dim).lineLimit(2)
                }
            }
            Spacer(minLength: 6)
            if step.state == .done && step.freedKB > 0 {
                Text(Fmt.size(step.freedKB))
                    .font(Cyber.mono(12, .medium))
                    .foregroundColor(Cyber.text)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(step.state == .running ? Cyber.cyan.opacity(0.07) : Cyber.panel.opacity(0.6))
        )
    }
}

struct SummaryCard: View {
    let summary: CleanSummary

    private var verify: String {
        var parts = ["\(summary.ok) öğe silindi"]
        if summary.prot > 0 { parts.append("\(summary.prot) korumalı (zorlanmadı)") }
        if summary.busy > 0 { parts.append("\(summary.busy) kullanımda (atlandı)") }
        return "Doğrulama · " + parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 24))
                .foregroundColor(Cyber.green)
            VStack(alignment: .leading, spacing: 4) {
                Text(summary.freedKB >= 1024 ? "\(Fmt.size(summary.freedKB)) temizlendi" : "Zaten tertemizdi")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Cyber.text)
                Text(verify).font(.system(size: 11)).foregroundColor(Cyber.dim)
                Text("Boş alan (df) · \(Fmt.size(summary.beforeKB)) → \(Fmt.size(summary.afterKB))")
                    .font(Cyber.mono(11))
                    .foregroundColor(Cyber.dim)
            }
            Spacer()
        }
        .cyberPanel()
    }
}
