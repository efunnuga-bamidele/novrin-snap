import AppKit
import NovrinUI
import SwiftUI

/// A few words at the bottom of the screen that go away by themselves.
@MainActor final class Toast {
    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?

    func show(_ text: String, symbol: String, button: String? = nil, action: @escaping () -> Void = {}) {
        close()
        let view = NSHostingView(rootView: ToastView(text: text, symbol: symbol, button: button) { [weak self] in self?.close(); action() })
        let size = view.fittingSize
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let p = NSPanel(contentRect: CGRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 60, width: size.width, height: size.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = view
        p.orderFrontRegardless()
        panel = p
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(button == nil ? 2.5 : 6))
            if !Task.isCancelled { self?.close() }
        }
    }

    private func close() {
        hiding?.cancel()
        panel?.close()
        panel = nil
    }
}

private struct ToastView: View {
    let text, symbol: String
    let button: String?
    let action: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.pink.bright).accessibilityHidden(true)
            Text(text).font(.system(size: 14, weight: .medium)).lineLimit(3).frame(maxWidth: 420).fixedSize()
            if let button { Button(button, action: action).buttonStyle(.chip) }
        }
        .foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color(hex: 0x35071F).opacity(0.96), in: .capsule).overlay(Capsule().strokeBorder(Tone.edge)).environment(\.colorScheme, .dark)
    }
}
