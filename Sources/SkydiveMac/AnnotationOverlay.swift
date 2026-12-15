import AppKit
import SwiftUI

@MainActor
final class AnnotationOverlay {
    private var panel: NSPanel?

    func show(point: CGPoint, screenFrame: CGRect, label: String) {
        guard screenFrame != .zero else { return }
        let panel = self.panel ?? {
            let panel = NSPanel(
                contentRect: screenFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = .floating
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            self.panel = panel
            return panel
        }()
        panel.setFrame(screenFrame, display: true)
        panel.contentView = NSHostingView(
            rootView: AnnotationView(point: point, height: screenFrame.height, label: String(label.prefix(120)))
        )
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

private struct AnnotationView: View {
    let point: CGPoint
    let height: CGFloat
    let label: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle()
                .stroke(.red, lineWidth: 3)
                .frame(width: 32, height: 32)
                .position(x: point.x, y: height - point.y)
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.black.opacity(0.78), in: Capsule())
                .position(x: point.x + 82, y: height - point.y - 26)
        }
        .allowsHitTesting(false)
    }
}
