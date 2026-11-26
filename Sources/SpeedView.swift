import SwiftUI
import AppKit

struct SpeedView: View {
    @EnvironmentObject var speed: SpeedModel
    @EnvironmentObject var model: CleanerModel

    private var quitBinding: Binding<Bool> {
        Binding(get: { speed.pendingQuit != nil }, set: { if !$0 { speed.pendingQuit = nil } })
    }

    private var agentBinding: Binding<Bool> {
        Binding(get: { speed.pendingAgent != nil }, set: { if !$0 { speed.pendingAgent = nil } })
    }

    private var restartBinding: Binding<Bool> {
        Binding(get: { speed.askRestart }, set: { speed.askRestart = $0 })
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    gauges
                    recommendationsPanel(proxy)
                    HStack(alignment: .top, spacing: 14) {
                        appsPanel.id("apps")
                        agentsPanel.id("agents")
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 20)
            }
        }
        .onAppear { speed.start() }
        .onDisappear { speed.stop() }
        // Uygulama / öğe `presenting:` ile uyarıya verilir. SwiftUI kapanışta pendingQuit'i düğme eyleminden
        // önce sıfırladığından eskiden "Kapat (⌘Q)" ve "Devre Dışı Bırak" hiçbir şey yapmıyordu.
        .alert("Uygulama kapatılsın mı?", isPresented: quitBinding, presenting: speed.pendingQuit) { app in
            Button("Kapat (⌘Q)") { speed.quit(app) }
            Button("Vazgeç", role: .cancel) {}
        } message: { app in
            Text("\(app.name) normal yoldan kapatılır; kaydedilmemiş işin varsa uygulama sana sorar.")
        }
        .alert("Arka plan öğesi kapatılsın mı?", isPresented: agentBinding, presenting: speed.pendingAgent) { agent in
            Button("Devre Dışı Bırak") {
                Task { await speed.setAgent(agent, enabled: false) }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: { agent in
            Text("\(agent.displayName) artık açılışta çalışmaz. Silinmez; istediğin an buradan geri açabilirsin.")
        }
        .alert("Mac yeniden başlatılsın mı?", isPresented: restartBinding) {
            Button("Yeniden Başlat…") { speed.restartMac() }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("macOS'un kendi yeniden başlatma penceresi açılır; açık işlerin için uygulamalar sana sorar.")
        }
    }

    // MARK: Göstergeler

    private var gauges: some View {
        let s = speed.stats
        let memUsed = max(0, min(1, 1 - s.memFree / 100))
        let swapGB = s.swapUsedMB / 1024
        let thermalNames = ["Normal", "Ilık", "Sıcak", "Kritik"]
        let thermalColors = [Cyber.cyan, Cyber.amber, Cyber.amber, Cyber.red]
        let t = max(0, min(3, s.thermal))
        let days = s.uptime / 86_400
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionLabel(text: "Sistem durumu")
                Spacer()
                if speed.isRefreshing || !s.loaded {
                    Text("Ölçülüyor…").font(Cyber.mono(10, .semibold)).foregroundColor(Cyber.cyan)
                } else {
                    Text("Canlı · 6 sn").font(Cyber.mono(10)).foregroundColor(Cyber.dim)
                }
            }
            HStack(spacing: 0) {
                gauge(RingGauge(value: s.cpu / 100, color: Cyber.level(s.cpu / 100),
                                label: "%" + String(Int(s.cpu.rounded())), caption: "İşlemci"))
                gauge(RingGauge(value: memUsed, color: Cyber.level(memUsed),
                                label: "%" + String(Int((memUsed * 100).rounded())), caption: "Bellek"))
                gauge(RingGauge(value: min(1, swapGB / max(1, s.ramTotalGB)), color: swapGB > 4 ? Cyber.amber : Cyber.violet,
                                label: String(format: "%.1f", swapGB) + " GB", caption: "Takas"))
                gauge(RingGauge(value: Double(t + 1) / 4, color: thermalColors[t],
                                label: thermalNames[t], caption: "Isı"))
                gauge(RingGauge(value: min(1, days / 14), color: days > 7 ? Cyber.amber : Cyber.cyan,
                                label: Fmt.duration(s.uptime), caption: "Açık süre"))
                gauge(RingGauge(value: model.usedFraction, color: Cyber.level(model.usedFraction),
                                label: "%" + String(Int((model.usedFraction * 100).rounded())), caption: "Disk"))
            }
            if s.loaded {
                Text("RAM " + String(format: "%.0f", s.ramTotalGB) + " GB · boş bellek %" + String(Int(s.memFree))
                     + " · takas " + Fmt.size(Int64(s.swapUsedMB * 1024)))
                    .font(Cyber.mono(10))
                    .foregroundColor(Cyber.dim)
            }
        }
        .cyberPanel()
    }

    private func gauge(_ ring: RingGauge) -> some View {
        ring.frame(maxWidth: .infinity)
    }

    // MARK: Öneriler

    private func recommendationsPanel(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(text: "Öneriler", color: Cyber.magenta)
                Spacer()
                Button {
                    Task { await speed.optimize() }
                } label: {
                    Label(speed.isOptimizing ? "Çalışıyor…" : "Belleği ve DNS'i yenile", systemImage: "bolt.circle.fill")
                }
                .buttonStyle(NeonButtonStyle(prominent: true, compact: true))
                .disabled(speed.isOptimizing)
                .opacity(speed.isOptimizing ? 0.5 : 1)
                .help("Etkin olmayan belleği boşaltır, DNS ve QuickLook önbelleğini yeniler (şifre ister). Etkisi geçicidir.")
            }
            if !speed.optimizeMessage.isEmpty {
                Text(speed.optimizeMessage).font(Cyber.mono(10.5)).foregroundColor(Cyber.dim)
            }
            if speed.recommendations.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Sistem analiz ediliyor…").font(Cyber.mono(11)).foregroundColor(Cyber.dim)
                }
            }
            ForEach(speed.recommendations) { rec in
                recRow(rec, proxy)
            }
        }
        .cyberPanel(glow: Cyber.magenta)
    }

    private func recRow(_ rec: Recommendation, _ proxy: ScrollViewProxy) -> some View {
        let color = rec.level == 2 ? Cyber.red : (rec.level == 1 ? Cyber.amber : Cyber.cyan)
        return HStack(alignment: .center, spacing: 12) {
            NeonIcon(symbol: rec.icon, color: color, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(rec.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Cyber.text)
                Text(rec.detail)
                    .font(.system(size: 11))
                    .foregroundColor(Cyber.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let action = rec.action {
                Button(rec.actionTitle) {
                    perform(action, proxy)
                }
                .buttonStyle(NeonButtonStyle(prominent: false, compact: true))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Cyber.line))
    }

    private func perform(_ action: RecAction, _ proxy: ScrollViewProxy) {
        switch action {
        case .clean:
            model.tab = 0
            model.apply(.quick)
            model.startCleaning()
        case .restart:
            speed.askRestart = true
        case .showApps:
            withAnimation { proxy.scrollTo("apps", anchor: .top) }
        case .showAgents:
            withAnimation { proxy.scrollTo("agents", anchor: .top) }
        case .optimize:
            Task { await speed.optimize() }
        }
    }

    // MARK: Kaynak tüketenler

    private var appsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Kaynak tüketenler", color: Cyber.amber)
            Text("İşlemci ve belleği en çok kullananlar. Kapatmak ⌘Q ile aynıdır.")
                .font(.system(size: 11))
                .foregroundColor(Cyber.dim)
            if !speed.appMessage.isEmpty {
                Text(speed.appMessage).font(Cyber.mono(10)).foregroundColor(Cyber.amber)
            }
            if speed.apps.isEmpty {
                Text("Ölçülüyor…").font(Cyber.mono(11)).foregroundColor(Cyber.dim)
            }
            ForEach(speed.apps) { app in
                appRow(app)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cyberPanel(glow: Cyber.amber)
    }

    private func appRow(_ app: AppUsage) -> some View {
        HStack(spacing: 10) {
            if let path = app.appPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .frame(width: 26, height: 26)
            } else {
                NeonIcon(symbol: "gearshape.fill", color: Cyber.dim, size: 26)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(Cyber.text)
                        .lineLimit(1)
                    if app.isSystem {
                        Text("Sistem")
                            .font(Cyber.mono(8.5, .bold))
                            .foregroundColor(Cyber.dim)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .overlay(Capsule().stroke(Cyber.dim.opacity(0.5), lineWidth: 1))
                    }
                }
                HStack(spacing: 8) {
                    NeonBar(fraction: min(1, app.cpu / 100), color: Cyber.level(min(1, app.cpu / 100)), height: 4)
                        .frame(width: 60)
                    Text("%" + String(format: "%.0f", app.cpu) + " CPU")
                        .font(Cyber.mono(9.5))
                        .foregroundColor(Cyber.dim)
                    Text(Fmt.size(app.rssKB) + " RAM")
                        .font(Cyber.mono(9.5))
                        .foregroundColor(Cyber.dim)
                }
            }
            Spacer(minLength: 4)
            if speed.quitting.contains(app.id) {
                Text("Kapanıyor…").font(Cyber.mono(10, .semibold)).foregroundColor(Cyber.dim)
            } else if app.quittable {
                Button("Kapat") { speed.pendingQuit = app }
                    .buttonStyle(NeonButtonStyle(prominent: false, color: Cyber.red, compact: true))
            }
        }
        .padding(.vertical, 3)
    }

    // MARK: Açılışta çalışanlar

    private var agentsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Açılışta çalışanlar", color: Cyber.green)
            Text("~/Library/LaunchAgents içindeki arka plan öğeleri. Kapatılan silinmez, geri açılabilir.")
                .font(.system(size: 11))
                .foregroundColor(Cyber.dim)
            if !speed.agentMessage.isEmpty {
                Text(speed.agentMessage).font(Cyber.mono(10)).foregroundColor(Cyber.green)
            }
            if speed.agents.isEmpty {
                Text("Kullanıcıya ait arka plan öğesi yok.").font(Cyber.mono(11)).foregroundColor(Cyber.dim)
            }
            ForEach(speed.agents) { agent in
                agentRow(agent)
            }
            Divider().overlay(Cyber.line)
            HStack(spacing: 8) {
                Text("Sistem geneli: \(speed.systemAgentCount) öğe (yönetici; dokunulmaz)")
                    .font(Cyber.mono(9.5))
                    .foregroundColor(Cyber.dim)
                Spacer()
                Button("Giriş öğeleri") { speed.openLoginItemsSettings() }
                    .buttonStyle(NeonButtonStyle(prominent: false, compact: true))
                    .help("macOS Ayarları › Genel › Giriş Öğeleri")
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cyberPanel(glow: Cyber.green)
    }

    private func agentRow(_ agent: LaunchAgent) -> some View {
        HStack(spacing: 10) {
            if let app = agent.appPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app))
                    .resizable()
                    .frame(width: 24, height: 24)
                    .opacity(agent.enabled ? 1 : 0.4)
            } else {
                NeonIcon(symbol: "gearshape.2.fill", color: agent.enabled ? Cyber.green : Cyber.dim, size: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(agent.loaded ? Cyber.green : Cyber.dim.opacity(0.5))
                        .frame(width: 6, height: 6)
                    Text(agent.displayName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(agent.enabled ? Cyber.text : Cyber.dim)
                        .lineLimit(1)
                }
                Text(agent.label)
                    .font(Cyber.mono(9))
                    .foregroundColor(Cyber.dim)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(
                get: { agent.enabled },
                set: { newValue in
                    if newValue {
                        Task { await speed.setAgent(agent, enabled: true) }
                    } else {
                        speed.pendingAgent = agent
                    }
                }))
                .toggleStyle(NeonSwitchStyle())
                .labelsHidden()
        }
        .padding(.vertical, 3)
    }
}
