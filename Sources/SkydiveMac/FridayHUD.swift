import AppKit
import Combine
import SwiftUI

enum FridayHUDStatus: String {
    case listening = "Listening"
    case thinking = "Thinking"
    case acting = "Acting"
    case speaking = "Speaking"
}

@MainActor
final class FridayHUDModel: ObservableObject {
    @Published var isVisible = false
    @Published var status: FridayHUDStatus = .listening
    @Published var transcript = ""
    @Published var voiceLevel = 0.0

    var onStop: (() -> Void)?
}

@MainActor
final class FridayHUDController {
    let model: FridayHUDModel
    private var panel: NSPanel?

    init(model: FridayHUDModel) {
        self.model = model
    }

    func show() {
        model.isVisible = true
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let panel = self.panel ?? {
            let panel = NSPanel(
                contentRect: CGRect(x: 0, y: 0, width: 430, height: 184),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .floating
            panel.ignoresMouseEvents = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: FridayHUDView(model: model))
            self.panel = panel
            return panel
        }()
        let frame = CGRect(x: 0, y: 0, width: 430, height: 184)
        panel.setFrame(frame.offsetBy(
            dx: screen.visibleFrame.midX - frame.midX,
            dy: screen.visibleFrame.minY + 36
        ), display: true)
        panel.orderFrontRegardless()
    }

    func hide(immediately: Bool = false) {
        model.isVisible = false
        guard let panel else { return }
        if immediately {
            panel.orderOut(nil)
        } else {
            Task { @MainActor [weak self, weak panel] in
                try? await Task.sleep(for: .milliseconds(350))
                guard let self, let panel, !self.model.isVisible else { return }
                panel.orderOut(nil)
            }
        }
    }

    func setStatus(_ status: FridayHUDStatus) {
        model.status = status
    }
}

private struct FridayHUDView: View {
    @ObservedObject var model: FridayHUDModel

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.cyan.opacity(0.95), .blue.opacity(0.8), .purple.opacity(0.7), .clear],
                            center: .center,
                            startRadius: 2,
                            endRadius: 42
                        )
                    )
                    .frame(width: 76, height: 76)
                    .blur(radius: 2)
                    .scaleEffect(0.9 + model.voiceLevel * 0.45)
                    .animation(.easeInOut(duration: 0.12), value: model.voiceLevel)
                Circle()
                    .stroke(.white.opacity(0.75), lineWidth: 1.5)
                    .frame(width: 38, height: 38)
                Image(systemName: "sparkle")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Friday")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(model.status.rawValue.uppercased())
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(1)
                        .foregroundStyle(.cyan)
                    Spacer()
                    Button(action: { model.onStop?() }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    .buttonStyle(.plain)
                    .help("Stop Friday and dismiss")
                }
                Text(model.transcript.isEmpty ? "I'm here. What can I help with?" : model.transcript)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                HStack(spacing: 3) {
                    ForEach(0..<18, id: \.self) { index in
                        Capsule()
                            .fill(.cyan.opacity(index.isMultiple(of: 3) ? 0.95 : 0.58))
                            .frame(width: 3, height: waveHeight(index))
                    }
                }
                .frame(height: 18, alignment: .center)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 15)
        .frame(width: 430, height: 150)
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(.white.opacity(0.18), lineWidth: 1)
                }
                .shadow(color: .cyan.opacity(0.16), radius: 25, y: 8)
        }
        .padding(12)
        .opacity(model.isVisible ? 1 : 0)
        .scaleEffect(model.isVisible ? 1 : 0.94)
        .animation(.spring(response: 0.38, dampingFraction: 0.8), value: model.isVisible)
        .animation(.easeInOut(duration: 0.15), value: model.status)
    }

    private func waveHeight(_ index: Int) -> CGFloat {
        let phase: Double = Double(index) * 0.72
        let activity: Double = min(1.0, model.voiceLevel * 1.8)
        let wave: Double = sin(phase) * 0.5 + 0.5
        let height: Double = 3.0 + wave * (4.0 + 12.0 * activity)
        return CGFloat(height)
    }
}
