import SwiftUI
import AppKit

extension View {
    /// Standard Liquid Glass card.
    func glassCard(padding: CGFloat = 18, radius: CGFloat = 22, tint: Color? = nil) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular.tint(tint?.opacity(0.18)), in: .rect(cornerRadius: radius))
    }
}

/// Soft, static colour field behind the glass so it has something to refract.
/// Deliberately not animated: a monitor for battery drain shouldn't burn GPU.
struct AmbientBackground: View {
    var tint: Color

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.55, 0], [1, 0],
                    [0, 0.5], [0.45, 0.55], [1, 0.45],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: [
                    tint.opacity(0.38), .teal.opacity(0.16), .indigo.opacity(0.26),
                    .blue.opacity(0.12), .clear, tint.opacity(0.16),
                    .purple.opacity(0.18), tint.opacity(0.12), .cyan.opacity(0.18),
                ]
            )
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 2), value: tint)
    }
}

@MainActor
enum IconCache {
    private static var cache: [String: NSImage] = [:]
    static func icon(_ path: String) -> NSImage {
        if let i = cache[path] { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        cache[path] = i
        return i
    }
}

struct ProcIcon: View {
    let path: String?
    let isSystem: Bool
    var size: CGFloat = 20

    var body: some View {
        if let path, path.hasPrefix("/"), !isSystem || path.contains(".app") {
            Image(nsImage: IconCache.icon(path))
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "gearshape.2.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.secondary)
                .padding(size * 0.14)
                .frame(width: size, height: size)
        }
    }
}

struct SafetyBadge: View {
    let safety: Safety
    var reason: String = ""

    var body: some View {
        Label(safety.short, systemImage: safety.symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(safety == .protected ? AnyShapeStyle(.secondary) : AnyShapeStyle(safety.color))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(safety.color.opacity(safety == .protected ? 0.08 : 0.14), in: Capsule())
            .help(reason)
    }
}

struct QuitButton: View {
    @Environment(Monitor.self) private var m
    let p: ProcInfo

    var body: some View {
        if p.safety == .protected {
            Image(systemName: "lock.fill")
                .foregroundStyle(.tertiary)
                .help(p.reason)
                .accessibilityLabel("Protected")
        } else if m.isStuck(p.pid) {
            Button("Force") { m.requestQuit([p], force: true) }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .controlSize(.small)
                .help("Still running after a normal quit")
        } else if m.quitting[p.pid] != nil {
            ProgressView().controlSize(.small)
        } else {
            Button("Quit") { m.requestQuit([p]) }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help(p.reason)
        }
    }
}

struct UsageBar: View {
    let value: Double
    let max: Double
    var tint: Color = .accentColor

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary.opacity(0.6))
                Capsule()
                    .fill(LinearGradient(colors: [tint.opacity(0.7), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: geo.size.width * min(1, value / Swift.max(max, 0.0001)))
            }
        }
        .frame(height: 6)
        .animation(.smooth, value: value)
    }
}

struct Metric: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

func cpuTint(_ cpu: Double) -> Color {
    switch cpu {
    case ..<20: .green
    case ..<60: .orange
    default: .red
    }
}
