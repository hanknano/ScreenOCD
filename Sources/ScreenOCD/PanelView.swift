import ScreenOCDCore
import SwiftUI

/// What the panel shows besides the sliders.
struct PanelState {
    struct Choice: Identifiable { let id: Int; let parts: [(name: String, size: String)]; let detail: String; let modes: [String: Mode] }
    enum KeysNote { case none, permission, crisp }

    var picture: [CGRect] = []
    var sizes: [CGDirectDisplayID: String] = [:]
    var isMatched = false, canMatch = false
    var crosses = false, canFollow = false, follows = false
    var keys = false, keysNote = KeysNote.none, keeps = false, needsPermission = false
    var difference: String?
    var choices: [Choice] = []
    var canHear = false
    var canUndoSizes = false, canUndoLevels = false, canUndoWallpaper = false
    var opensAtLogin = false
}

@MainActor
final class PanelModel: ObservableObject {
    enum Action { case align, cross, follow, keep, keys, allowKeys, wallpaper, undoWallpaper, level, undoLevels, listen, size([String: Mode]), undoSizes, login, quit }
    @Published var state = PanelState()
    @Published var showsSizes = false
    var act: (Action) -> Void = { _ in }
}

/// The looks follow Crisp's panel (MIT), which follows Control Center.
struct PanelView: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var controls: Controls
    let resized: (CGSize) -> Void
    static let width: CGFloat = 308

    private var s: PanelState { model.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Desk(state: s) { model.act(.align) }
                .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 6)
            ForEach(controls.rows) { r in DisplayRow(row: r, size: s.sizes[r.id], controls: controls) }
            tiles
            if s.needsPermission { Row(icon: "hand.raised.fill", tint: .orange, title: tr("keys.permission")) { model.act(.allowKeys) } }
            if s.canHear { Row(icon: "speaker.wave.2.fill", title: tr("sound")) { model.act(.listen) } }
            if s.canMatch || s.isMatched {
                Row(icon: "circle.lefthalf.filled", title: tr("level"), undo: s.canUndoLevels ? { model.act(.undoLevels) } : nil) { model.act(.level) }
                Row(icon: "textformat.size", title: tr("sizes"), detail: s.difference, open: model.showsSizes, undo: s.canUndoSizes ? { model.act(.undoSizes) } : nil) {
                    withAnimation(.smooth(duration: 0.18)) { model.showsSizes.toggle() }
                }
                if model.showsSizes { choices }
                if s.isMatched {
                    Row(icon: "photo.on.rectangle", title: tr("spread"), undo: s.canUndoWallpaper ? { model.act(.undoWallpaper) } : nil) { model.act(.wallpaper) }
                }
                Line()
            }
            HStack(spacing: 8) {
                Chip(icon: "power", tint: s.opensAtLogin ? .green : nil)
                Text(tr("login"))
                Spacer()
                Toggle("", isOn: Binding(get: { s.opensAtLogin }, set: { _ in model.act(.login) })).toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            Line()
            Row(title: tr("quit")) { model.act(.quit) }
        }
        .padding(.bottom, 6)
        .frame(width: Self.width)
        .fixedSize()
        .environment(\.controlActiveState, .key)
        // Bright windows behind the glass would make the text hard to read.
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.55))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { resized($0) }
    }

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
            if s.isMatched { Tile(icon: "arrow.left.and.right", title: tr("tile.cross"), on: s.crosses) { model.act(.cross) } }
            if s.canFollow { Tile(icon: "sun.max.fill", title: tr("tile.follow"), on: s.follows, tint: .orange) { model.act(.follow) } }
            Tile(icon: "macwindow.on.rectangle", title: tr("tile.keep"), on: s.keeps, tint: .indigo) { model.act(.keep) }
            Tile(icon: "keyboard.fill", title: tr("tile.keys"), on: s.keys, note: s.keysNote == .crisp ? tr("keys.crisp") : nil) { model.act(.keys) }
        }
        .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 8)
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(s.choices) { c in
                Row(title: "", parts: c.parts, detail: c.detail) { model.act(.size(c.modes)) }
            }
            if s.choices.isEmpty { Text(tr(s.isMatched ? "sizes.none" : "sizes.unknown")).font(.caption).foregroundStyle(.secondary).padding(.vertical, 4).padding(.horizontal, 14) }
        }
        .padding(.leading, 34)
    }
}

/// The displays in their real proportions, with one line straight through all of them.
private struct Desk: View {
    let state: PanelState
    @Environment(\.colorScheme) private var scheme
    let align: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { g in
                let all = state.picture.reduce(CGRect.null) { $0.union($1) }
                if !all.isEmpty {
                    let k = min(g.size.width / all.width, g.size.height / all.height)
                    let left = (g.size.width - all.width * k) / 2, top = (g.size.height - all.height * k) / 2
                    ForEach(Array(state.picture.enumerated()), id: \.offset) { _, r in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(LinearGradient(colors: [Color.accentColor.opacity(0.55), Color.purple.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.white.opacity(0.75), lineWidth: 1.5) }
                            .frame(width: r.width * k - 3, height: r.height * k)
                            .position(x: left + (r.midX - all.minX) * k, y: top + (r.midY - all.minY) * k)
                    }
                    if state.isMatched, state.picture.count > 1 {
                        Capsule().fill(scheme == .dark ? Color.white : Color.black.opacity(0.8)).frame(width: all.width * k + 28, height: 2)
                            .position(x: g.size.width / 2, y: top + (common(state.picture) - all.minY) * k)
                    }
                }
            }
            .frame(height: 84)
            HStack(spacing: 5) {
                if state.isMatched { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true) }
                Text(tr(state.isMatched ? "desk.matched" : state.canMatch ? "desk.unmatched" : "one.display")).foregroundStyle(.secondary)
                Spacer()
                if state.canMatch || state.isMatched {
                    Button(tr(state.isMatched ? "desk.again" : "align"), action: align).controlSize(.small)
                }
            }
            .font(.callout)
        }
        .padding(12)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    /// The middle of the stretch that all of them have in common.
    private func common(_ r: [CGRect]) -> CGFloat { ((r.map(\.minY).max() ?? 0) + (r.map(\.maxY).min() ?? 0)) / 2 }
}

private struct DisplayRow: View {
    let row: Controls.Row
    let size: String?
    let controls: Controls

    /// As large as in Control Center.
    private var knob: ControlSize { if #available(macOS 27.0, *) { .regular } else { .small } }

    var body: some View {
        if row.brightness != nil || row.volume != nil {
            VStack(alignment: .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name).fontWeight(.semibold).lineLimit(1)
                    if let size { Text(size).font(.caption).foregroundStyle(.secondary) }
                }
                if let b = row.brightness {
                    slider("sun.min.fill", "sun.max.fill", tr("brightness"), b, top: row.top, tint: b > 1.001 ? .orange : .accentColor) { controls.set(brightness: $0, of: row.id) }
                }
                if let v = row.volume {
                    slider("speaker.fill", "speaker.wave.3.fill", tr("volume"), v, top: 1, tint: .accentColor) { controls.set(volume: $0, of: row.id) }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
        }
    }

    private func slider(_ low: String, _ high: String, _ name: String, _ v: Double, top: Double, tint: Color, set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: low).font(.system(size: 11)).frame(width: 18).accessibilityHidden(true)
            Slider(value: Binding(get: { v }, set: set), in: 0...top) { controls.hold(row.id, $0) }
                .tint(tint)
                .controlSize(knob)
                .overlay {
                    if top > 1 {
                        // Right of the mark is the extra brightness.
                        GeometryReader { g in
                            Capsule().fill(Color.primary.opacity(0.45)).frame(width: 1.5, height: 9)
                                .position(x: 10 + (g.size.width - 20) / top, y: g.size.height / 2)
                        }
                        .allowsHitTesting(false)
                    }
                }
                .help(top > 1 ? tr("extra") : "")
                .accessibilityLabel("\(row.name), \(name)")
                .accessibilityValue("\(Int((v * 100).rounded()))%")
            Image(systemName: high).font(.system(size: 13)).frame(width: 20).accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
    }
}

/// A round switch with its state in words beside it, as in Control Center.
private struct Tile: View {
    let icon: String, title: String, on: Bool
    var tint = Color.accentColor
    var note: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(on ? Color.white : Color.primary.opacity(0.85))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(on ? tint : Color.primary.opacity(0.12)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 11, weight: .semibold))
                    Text(note ?? tr(on ? "on" : "off")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(6)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.smooth(duration: 0.18), value: on)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(note ?? tr(on ? "on" : "off"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, action)
    }
}

private struct Chip: View {
    let icon: String
    var tint: Color?
    var body: some View {
        Image(systemName: icon).font(.system(size: 13))
            .foregroundStyle(tint == nil ? Color.primary : .white)
            .frame(width: 26, height: 26)
            .background(Circle().fill(tint ?? Color.primary.opacity(0.10)))
            .accessibilityHidden(true)
    }
}

private struct Row: View {
    var icon: String?
    var tint: Color?
    let title: String
    var parts: [(name: String, size: String)] = []
    var detail: String?
    var open: Bool?
    var undo: (() -> Void)?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: action) {
                HStack(spacing: 8) {
                    if let icon { Chip(icon: icon, tint: tint) }
                    if parts.isEmpty { Text(title).lineLimit(1) }
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(parts, id: \.name) { p in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(p.size).font(.callout)
                                Text(p.name).font(.caption).foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let undo { Button(tr("undo"), action: undo).controlSize(.small) }
            if let open {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, icon == nil ? 6 : 4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hovered ? 0.08 : 0)))
        .padding(.horizontal, 5)
        .onHover { hovered = $0 }
    }
}

private struct Line: View {
    var body: some View { Divider().opacity(0.5).padding(.horizontal, 14).padding(.vertical, 4) }
}
