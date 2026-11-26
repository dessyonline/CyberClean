import SwiftUI
import AppKit

/// CyberClean görsel dili: koyu grafit zemin, tek ve yumuşak bir vurgu rengi, sade yazılar.
/// (Eski adlar korunuyor; `cyan`, `magenta` ve `violet` artık aynı yumuşak mavi.)
enum Cyber {
    /// Açık ve koyu görünüme göre kendiliğinden değişen renk
    private static func dyn(_ light: (Double, Double, Double, Double), _ dark: (Double, Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: CGFloat(c.0), green: CGFloat(c.1), blue: CGFloat(c.2), alpha: CGFloat(c.3))
        })
    }

    static let bg0 = dyn((0.925, 0.933, 0.945, 1), (0.086, 0.094, 0.114, 1))
    static let bg1 = dyn((0.965, 0.969, 0.976, 1), (0.110, 0.122, 0.145, 1))
    static let panel = dyn((1, 1, 1, 0.92), (0.137, 0.149, 0.176, 0.92))

    static let cyan = dyn((0.25, 0.50, 0.64, 1), (0.54, 0.71, 0.81, 1))     // tek vurgu rengi
    static let magenta = cyan
    static let violet = cyan
    static let green = dyn((0.24, 0.56, 0.37, 1), (0.58, 0.76, 0.64, 1))    // başarı
    static let amber = dyn((0.66, 0.48, 0.17, 1), (0.84, 0.73, 0.54, 1))    // uyarı
    static let red = dyn((0.71, 0.32, 0.31, 1), (0.84, 0.58, 0.58, 1))      // tehlike

    static let text = dyn((0.12, 0.14, 0.16, 1), (0.89, 0.91, 0.93, 1))
    static let dim = dyn((0.42, 0.45, 0.50, 1), (0.56, 0.59, 0.64, 1))
    static let line = dyn((0, 0, 0, 0.08), (1, 1, 1, 0.07))
    /// Vurgu renginin üstündeki yazı
    static let onAccent = dyn((1, 1, 1, 1), (0.086, 0.094, 0.114, 1))

    static var accent: Color { cyan }

    /// Sade sistem yazısı; rakamlar hizalı dursun diye eşit genişlikte.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let soft: Font.Weight = (weight == .heavy || weight == .black || weight == .bold) ? .semibold : weight
        // küçük yazılar bir punto büyütülür (okunaklılık)
        return .system(size: size < 12 ? size + 1 : size, weight: soft).monospacedDigit()
    }

    /// Doluluk / yük oranına göre renk
    static func level(_ value: Double) -> Color {
        value >= 0.9 ? red : (value >= 0.75 ? amber : cyan)
    }
}

// MARK: Arka plan

struct CyberBackground: View {
    var body: some View {
        LinearGradient(colors: [Cyber.bg1, Cyber.bg0], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

// MARK: Paneller

struct CyberPanel: ViewModifier {
    var glow: Color = Cyber.cyan
    var highlighted = false
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Cyber.panel))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(highlighted ? Cyber.cyan.opacity(0.45) : Cyber.line, lineWidth: 1)
            )
    }
}

extension View {
    func cyberPanel(glow: Color = Cyber.cyan, highlighted: Bool = false, padding: CGFloat = 14) -> some View {
        modifier(CyberPanel(glow: glow, highlighted: highlighted, padding: padding))
    }
}

/// Küçük, sade bölüm başlığı
struct SectionLabel: View {
    let text: String
    var color: Color = Cyber.dim

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(Cyber.dim)
    }
}

// MARK: Düğmeler

struct NeonButtonStyle: ButtonStyle {
    var prominent = true
    var color: Color = Cyber.cyan
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundColor(prominent ? Cyber.onAccent : color)
            .padding(.horizontal, compact ? 10 : 16)
            .padding(.vertical, compact ? 5 : 9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(prominent ? color : color.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(color.opacity(prominent ? 0 : 0.25), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

struct NeonCheckStyle: ToggleStyle {
    var color: Color = Cyber.cyan

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(configuration.isOn ? color : Color.clear)
                    .frame(width: 16, height: 16)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(configuration.isOn ? color : Cyber.dim.opacity(0.5), lineWidth: 1.2)
                    .frame(width: 16, height: 16)
                if configuration.isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Cyber.onAccent)
                }
            }
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct NeonSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? Cyber.cyan.opacity(0.85) : Cyber.dim.opacity(0.25))
                    .frame(width: 36, height: 20)
                Circle()
                    .fill(Color.white)
                    .frame(width: 14, height: 14)
                    .padding(3)
            }
            .frame(width: 36, height: 20)
            .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        }
        .buttonStyle(.plain)
    }
}

// MARK: Göstergeler

struct RingGauge: View {
    let value: Double          // 0…1
    let color: Color
    let label: String
    let caption: String
    var size: CGFloat = 78
    var lineWidth: CGFloat = 5

    var body: some View {
        ZStack {
            Circle().stroke(Cyber.line, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.002, min(1, value)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 1) {
                Text(label)
                    .font(Cyber.mono(size * 0.2, .semibold))
                    .foregroundColor(Cyber.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(caption)
                    .font(.system(size: size * 0.115))
                    .foregroundColor(Cyber.dim)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, lineWidth + 4)
        }
        .frame(width: size, height: size)
        .animation(.easeInOut(duration: 0.6), value: value)
    }
}

struct NeonBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Cyber.line)
                Capsule()
                    .fill(color)
                    .frame(width: max(height, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .animation(.easeInOut(duration: 0.6), value: fraction)
    }
}

/// Ölçüm sürerken soldan sağa akan ince çizgi
struct ScanLine: View {
    var color: Color = Cyber.cyan

    var body: some View {
        TimelineView(.animation) { timeline in
            GeometryReader { geo in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let phase = CGFloat((t.truncatingRemainder(dividingBy: 1.8)) / 1.8)
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Rectangle().fill(Cyber.line).frame(height: 2)
                    Capsule()
                        .fill(color.opacity(0.7))
                        .frame(width: w * 0.25, height: 2)
                        .offset(x: -w * 0.25 + phase * (w * 1.25))
                }
            }
        }
        .frame(height: 2)
        .clipped()
    }
}
