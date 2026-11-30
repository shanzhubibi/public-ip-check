import AppKit
import SwiftUI

@MainActor
final class StatusPanel: NSPanel {
    private let hosting: NSHostingView<AddressPanel>
    private weak var anchor: NSStatusBarButton?
    private var anchorOnScreen: NSRect?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var dismissalSession: UUID?

    override var canBecomeKey: Bool { true }

    init(content: AddressPanel) {
        hosting = NSHostingView(rootView: content)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)

        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let glass = FrostedBackdrop(frame: .zero)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: glass.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: glass.bottomAnchor)
        ])
        contentView = glass
    }

    func show(below button: NSStatusBarButton) {
        anchor = button
        anchorOnScreen = fallbackAnchor(for: button)
        guard reposition() else { return }
        makeKeyAndOrderFront(nil)
        monitorDismissal()
    }

    private func fallbackAnchor(for button: NSStatusBarButton) -> NSRect? {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) })
            ?? button.window?.screen ?? NSScreen.main else { return nil }

        let top = screen.frame.maxY
        let bottom = min(screen.visibleFrame.maxY, top - NSStatusBar.system.thickness)
        let width = button.bounds.width
        var centerX = screen.visibleFrame.maxX - width / 2 - 8
        if pointer.y >= bottom - 4 {
            centerX = pointer.x
            if let event = NSApp.currentEvent, event.window === button.window {
                let localPoint = button.convert(event.locationInWindow, from: nil)
                if button.bounds.contains(localPoint) {
                    centerX += button.bounds.midX - localPoint.x
                }
            }
        }
        return NSRect(x: centerX - width / 2, y: bottom, width: width, height: top - bottom)
    }

    @discardableResult
    func reposition() -> Bool {
        if let button = anchor, let window = button.window {
            let candidate = window.convertToScreen(button.convert(button.bounds, to: nil))
            let center = NSPoint(x: candidate.midX, y: candidate.midY)
            // Status items hosted by the system can report a placeholder screen position.
            if NSScreen.screens.contains(where: { screen in
                screen.frame.contains(center)
                    && center.y >= min(screen.visibleFrame.maxY, screen.frame.maxY - NSStatusBar.system.thickness) - 4
            }) {
                anchorOnScreen = candidate
            }
        }
        guard let anchorRect = anchorOnScreen else { return false }
        let center = NSPoint(x: anchorRect.midX, y: anchorRect.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) else { return false }

        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        guard size.width > 0, size.height > 0 else { return false }

        let usable = screen.visibleFrame
        let minX = usable.minX + 8
        let maxX = max(minX, usable.maxX - size.width - 8)
        let x = min(max(anchorRect.midX - size.width / 2, minX), maxX)
        let y = max(usable.minY, anchorRect.minY - 3 - size.height)
        setFrame(NSRect(origin: NSPoint(x: x.rounded(), y: y.rounded()), size: size), display: true)
        return true
    }

    func dismiss() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        dismissalSession = nil
        anchor = nil
        anchorOnScreen = nil
        orderOut(nil)
    }

    private func monitorDismissal() {
        let session = UUID()
        dismissalSession = session
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseDown) { @Sendable [weak self] event in
            let windowNumber = event.windowNumber
            let location = event.locationInWindow
            DispatchQueue.main.async { [weak self] in
                guard let self, self.dismissalSession == session,
                      windowNumber != self.windowNumber,
                      windowNumber != self.anchor?.window?.windowNumber else { return }
                let point = NSApp.window(withWindowNumber: windowNumber)?.convertPoint(toScreen: location) ?? location
                self.dismissIfOutside(at: point)
            }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { @Sendable [weak self] event in
            let location = event.locationInWindow
            DispatchQueue.main.async { [weak self] in
                guard let self, self.dismissalSession == session else { return }
                self.dismissIfOutside(at: location)
            }
        }
    }

    func dismissIfOutside(at point: NSPoint) {
        if frame.contains(point) { return }
        if anchorOnScreen?.contains(point) == true { return }
        dismiss()
    }
}


@MainActor
private final class FrostedBackdrop: NSView {
    private let blur = NSVisualEffectView()
    private let tint = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1

        blur.material = .menu
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.alphaValue = 0.90
        tint.wantsLayer = true

        for surface in [blur, tint] {
            surface.translatesAutoresizingMaskIntoConstraints = false
            addSubview(surface)
            NSLayoutConstraint.activate([
                surface.leadingAnchor.constraint(equalTo: leadingAnchor),
                surface.trailingAnchor.constraint(equalTo: trailingAnchor),
                surface.topAnchor.constraint(equalTo: topAnchor),
                surface.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(updateFinish),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        updateFinish()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFinish()
    }

    @objc private func updateFinish() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        blur.isHidden = solid

        // Tint the background only. Text and controls retain their full opacity.
        tint.layer?.backgroundColor = NSColor(
            calibratedWhite: dark ? 0.11 : 1,
            alpha: solid ? 1 : (dark ? 0.30 : 0.24)
        ).cgColor
        layer?.borderColor = NSColor(calibratedWhite: dark ? 1 : 0.16, alpha: dark ? 0.20 : 0.12).cgColor
    }
}
