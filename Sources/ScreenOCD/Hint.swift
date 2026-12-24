import AppKit
import SwiftUI

/// What to do now, on the display where it is to be done.
struct Hint: Equatable {
    struct Key: Equatable { let key: String, does: String }
    var title: String
    var lines: [String] = []
    var keys: [Key] = []
    var step = 0, steps = 0

    init(_ title: String, _ lines: [String] = [], keys: [(String, String)] = [], step: Int = 0, of steps: Int = 0) {
        self.title = title
        self.lines = lines
        self.keys = keys.map { Key(key: $0.0, does: $0.1) }
        self.step = step
        self.steps = steps
    }
}

private struct HintView: View {
    let hint: Hint
    var body: some View {
        VStack(spacing: 14) {
            if hint.steps > 1 {
                HStack(spacing: 6) {
                    ForEach(1...hint.steps, id: \.self) { Capsule().fill($0 <= hint.step ? Color.accentColor : Color.primary.opacity(0.2)).frame(width: 26, height: 4) }
                }
                .accessibilityLabel("\(hint.step) / \(hint.steps)")
            }
            VStack(spacing: 6) {
                Text(hint.title).font(.system(size: 24, weight: .semibold)).fixedSize()
                ForEach(hint.lines, id: \.self) { Text($0).font(.system(size: 16)).foregroundStyle(.secondary).fixedSize() }
            }
            .multilineTextAlignment(.center)
            if !hint.keys.isEmpty {
                HStack(spacing: 16) {
                    ForEach(hint.keys, id: \.key) { k in
                        HStack(spacing: 6) {
                            Text(k.key).font(.system(size: 14, weight: .medium, design: .rounded)).fixedSize()
                                .padding(.horizontal, 8).frame(minWidth: 26, minHeight: 24)
                                .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            Text(k.does).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize()
                        }
                        .fixedSize()
                    }
                }
            }
        }
        .padding(.horizontal, 26).padding(.vertical, 20)
        .fixedSize()
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.35))
        .environment(\.colorScheme, .dark)
    }
}

/// Lets clicks through to the view it lies on.
final class HintCard: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var hint: Hint? {
        didSet {
            guard hint != oldValue else { return }
            subviews.forEach { $0.removeFromSuperview() }
            guard let hint else { return setFrameSize(.zero) }
            let v = NSHostingView(rootView: HintView(hint: hint))
            v.frame = NSRect(origin: .zero, size: v.fittingSize)
            setFrameSize(v.frame.size)
            appearance = NSAppearance(named: .darkAqua)
            addSubview(glass(v, radius: 20))
        }
    }
}
