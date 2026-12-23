import AppKit
import Combine
import SwiftUI

extension Color {
    init(hex: String) {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) ?? 0x888888
        self.init(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#888888" }
        let p = [c.redComponent, c.greenComponent, c.blueComponent].map { Int((max(0, min(1, $0)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", p[0], p[1], p[2])
    }
    /// Black or white, whichever reads better on this background.
    static func readable(on hex: String) -> Color {
        let c = NSColor(Color(hex: hex)).usingColorSpace(.sRGB) ?? .black
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.58 ? .black : .white
    }
}

@MainActor final class LevelMeter: ObservableObject {
    static let count = 15
    @Published private(set) var levels = [Float](repeating: 0, count: count)
    func push(_ v: Float) { levels.removeFirst(); levels.append(v) }
    @Published private(set) var text = ""
    static let sample = "This is a sample of how your words will look while you speak. Move the slider to show more or fewer of them. "
        + "The newest words always stay in view, and older ones drop off the front. When you let go of the key, Murmur cleans up everything "
        + "you said and puts it in the app you are using, even the parts that no longer fit here."
    func clear() { levels = .init(repeating: 0, count: Self.count); text = "" }
    func show(_ words: String) { text = words }

    /// The last words that fit in the limit, cut between words.
    static func ending(of text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let tail = text.suffix(limit)
        return "…" + (tail.firstIndex(of: " ").map { tail[tail.index(after: $0)...] } ?? tail)
    }
    func fill(_ v: [Float]) { levels = v }
}

struct IndicatorView: View {
    let look: Look
    let phase: Controller.Phase
    var handsFree = false
    @ObservedObject var meter: LevelMeter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var label: String {
        switch phase {
        case .idle: ""
        case .starting: "Starting"
        case .listening: handsFree ? "Listening, hands-free" : "Listening"
        case .working: "Writing"
        case .message(let m): m
        }
    }
    var allowLive = true
    private static let perLine = 42.0
    private var liveSize: CGSize {
        CGSize(width: min(look.liveCharacters, Self.perLine) * 7.9 * look.scale,
               height: (look.liveCharacters / Self.perLine).rounded(.up) * 17 * look.scale)
    }
    private var live: Bool { look.liveText && allowLive && !isMessage }
    private var isMessage: Bool { if case .message = phase { true } else { false } }

    var body: some View {
        let ink = Color.readable(on: look.background)
        HStack(spacing: 10 * look.scale) {
            if !isMessage { meterView.frame(width: 62 * look.scale, height: 22 * look.scale) }
            if live {
                Text(meter.text.isEmpty ? label : LevelMeter.ending(of: meter.text, limit: Int(look.liveCharacters)))
                    .font(.system(size: 13 * look.scale, weight: .medium))
                    .foregroundStyle(ink.opacity(meter.text.isEmpty ? 0.6 : 1))
                    .multilineTextAlignment(.leading).minimumScaleFactor(0.7)
                    // A fixed size keeps the bar from jumping around as words arrive.
                    .frame(width: liveSize.width, height: liveSize.height, alignment: .leading)
            } else if look.showLabel || isMessage {
                Text(label).font(.system(size: 13 * look.scale, weight: .medium)).foregroundStyle(ink).lineLimit(1).fixedSize()
            }
        }
        .padding(.horizontal, 16 * look.scale).padding(.vertical, 11 * look.scale)
        .background(Color(hex: look.background).opacity(look.opacity),
                    in: RoundedRectangle(cornerRadius: look.cornerRadius * look.scale, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: look.cornerRadius * look.scale, style: .continuous).strokeBorder(ink.opacity(0.14)))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        .padding(20)
        .accessibilityElement().accessibilityLabel(label)
    }

    @ViewBuilder private var meterView: some View {
        let accent = Color(hex: look.accent)
        let waiting = phase != .listening
        let loud = CGFloat(meter.levels.suffix(4).max() ?? 0)
        switch look.animation {
        case .bars:
            HStack(alignment: .center, spacing: 2 * look.scale) {
                ForEach(0..<LevelMeter.count, id: \.self) { i in
                    Capsule().fill(accent.opacity(waiting ? 0.45 : 1))
                        .frame(height: (3 + (waiting ? 0 : CGFloat(meter.levels[i])) * 19) * look.scale)
                }
            }.animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: meter.levels)
        case .wave:
            TimelineView(.animation(paused: reduceMotion)) { time in
                Canvas { ctx, size in
                    let t = CGFloat(time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000) * 7)
                    let swing: CGFloat = waiting ? 0.08 : 0.08 + 0.4 * loud
                    var p = Path()
                    p.move(to: CGPoint(x: 0, y: size.height / 2))
                    for x in stride(from: CGFloat(1), through: size.width, by: 1) {
                        let u: CGFloat = x / size.width
                        let offset: CGFloat = sin(u * 11 + t) * swing * sin(u * .pi)
                        p.addLine(to: CGPoint(x: x, y: size.height * (0.5 + offset)))
                    }
                    ctx.stroke(p, with: .color(accent.opacity(waiting ? 0.5 : 1)), style: StrokeStyle(lineWidth: 2.5 * look.scale, lineCap: .round))
                }
            }
        case .pulse:
            Circle().fill(accent.opacity(waiting ? 0.45 : 1))
                .frame(width: (9 + (waiting ? 0 : loud * 13)) * look.scale)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: loud)
        case .still:
            Image(systemName: waiting ? "ellipsis" : "mic.fill").font(.system(size: 15 * look.scale)).foregroundStyle(accent)
        }
    }
}

/// Floats above everything, ignores clicks and never takes the keyboard away from your app.
@MainActor final class IndicatorPanel {
    private let panel: NSPanel
    private let controller: Controller
    private var bag = Set<AnyCancellable>()
    private var previewing = false

    init(controller: Controller) {
        self.controller = controller
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        controller.$phase.combineLatest(controller.$handsFree, controller.store.$settings.map(\.look).removeDuplicates())
            .receive(on: RunLoop.main)
            .sink { [weak self] phase, free, look in self?.update(phase, free, look) }.store(in: &bag)
    }

    func preview() {
        previewing = true
        if controller.phase == .idle {
            controller.level.fill((0..<LevelMeter.count).map { 0.3 + 0.6 * abs(sin(Float($0) * 0.9)) })
            controller.level.show(LevelMeter.sample)
        }
        update(controller.phase, false, controller.settings.look)
        Task { try? await Task.sleep(for: .seconds(3)); previewing = false; update(controller.phase, controller.handsFree, controller.settings.look) }
    }

    private func update(_ phase: Controller.Phase, _ free: Bool, _ look: Look) {
        var shown = phase
        if phase == .idle, previewing { shown = .listening }
        let isMessage = if case .message = shown { true } else { false }
        guard shown != .idle, look.visible || isMessage || previewing else { panel.orderOut(nil); return }
        let host = NSHostingView(rootView: IndicatorView(look: look, phase: shown, handsFree: free, meter: controller.level, allowLive: controller.dictating || previewing))
        let size = host.fittingSize
        let mouse = NSEvent.mouseLocation
        guard let area = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?.visibleFrame else { return }
        // The view has 20 points of clear space around it for the shadow.
        let gap = look.margin - 20
        var origin = CGPoint(x: area.midX - size.width / 2, y: area.minY + gap)
        switch look.position {
        case .topLeft, .bottomLeft: origin.x = area.minX + gap
        case .topRight, .bottomRight: origin.x = area.maxX - size.width - gap
        case .pointer: origin = CGPoint(x: mouse.x, y: mouse.y - size.height)
        case .top, .bottom: break
        }
        if [.topLeft, .top, .topRight].contains(look.position) { origin.y = area.maxY - size.height - gap }
        origin.x = min(max(origin.x, area.minX - 20), area.maxX - size.width + 20)
        origin.y = min(max(origin.y, area.minY - 20), area.maxY - size.height + 20)
        panel.contentView = host
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
    }
}
