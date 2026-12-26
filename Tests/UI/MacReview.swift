import AppKit
import SwiftUI

/// Real menu and share-extension views, hosted in this test process only.
@main @MainActor
struct MacReview {
    static let enforceBudgets = !CommandLine.arguments.contains("--push")
    static var now: Double { ProcessInfo.processInfo.systemUptime }

    static func flush(_ window: NSWindow) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.06))
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    // SwiftUI nodes expose the AppKit accessibility selectors, but do not all
    // declare NSAccessibilityProtocol conformance. Values can be attributed.
    static func elements(_ view: NSObject) -> [NSObject] {
        // The system scroller's virtual page controls have no visual frame.
        if view is NSScroller { return [] }
        let children = (view as? NSAccessibilityProtocol)?.accessibilityChildren() ?? []
        return children.compactMap { $0 as? NSObject }.flatMap { [$0] + elements($0) }
    }

    static func name(_ node: NSObject) -> String {
        for key in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"] {
            guard node.responds(to: NSSelectorFromString(key)) else { continue }
            let value = node.value(forKey: key)
            if let title = value as? NSAttributedString { return title.string }
            if let title = value as? String, !title.isEmpty { return title }
        }
        return ""
    }

    static func audit(_ view: NSView, required: [String]) {
        let buttons = elements(view).filter {
            $0.value(forKey: "accessibilityRole") as? String == "AXButton" &&
                !($0 is NSCell) && $0.responds(to: #selector(NSAccessibilityButton.accessibilityPerformPress))
        }
        let labels = buttons.map(name)
        for title in required {
            guard let index = labels.firstIndex(of: title) else {
                fatalError("Missing accessible button: \(title), found \(labels.prefix(12))")
            }
            let button: AnyObject = buttons[index]
            precondition(button.isAccessibilityEnabled?() == true, "Unexpected disabled button: \(title)")
        }
        for (button, title) in zip(buttons, labels) {
            precondition(!title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Unnamed button")
            let frame = (button.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero
            precondition(frame.width > 0 && frame.height > 0, "Empty hit area for \(title)")
            if title.hasPrefix("Remove ") {
                precondition(frame.width >= 44 && frame.height >= 44)
            }
        }
        print("Mac accessibility audit: \(buttons.count) buttons")
    }

    // Sample only the app's own rendered text, without capturing the desktop.
    static func auditFilename(_ filename: String, in view: NSView, window: NSWindow) {
        guard let label = elements(view).first(where: {
            ($0.value(forKey: "accessibilityRole") as? String) == "AXStaticText" && name($0) == filename
        }), let screen = (label.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue else {
            fatalError("Filename missing from accessibility tree: \(filename)")
        }
        let rect = view.convert(window.convertFromScreen(screen), from: nil).integral
        precondition(view.visibleRect.contains(rect) && rect.height > 0, "Clipped filename: \(filename)")
        guard let image = view.bitmapImageRepForCachingDisplay(in: rect) else {
            fatalError("Unable to render filename")
        }
        view.cacheDisplay(in: rect, to: image)
        var samples = [CGFloat]()
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            let bg = NSColor.windowBackgroundColor.usingColorSpace(.sRGB)!
            for y in 0..<image.pixelsHigh {
                for x in 0..<image.pixelsWide {
                    let pixel = image.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                    func linear(_ color: CGFloat, _ background: CGFloat) -> CGFloat {
                        let c = color * pixel.alphaComponent + background * (1 - pixel.alphaComponent)
                        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
                    }
                    let r = linear(pixel.redComponent, bg.redComponent)
                    let g = linear(pixel.greenComponent, bg.greenComponent)
                    let b = linear(pixel.blueComponent, bg.blueComponent)
                    samples.append(0.2126 * r + 0.7152 * g + 0.0722 * b)
                }
            }
        }
        samples.sort()
        let ratio = (samples[samples.count * 98 / 100] + 0.05) / (samples[samples.count / 50] + 0.05)
        print("Mac filename contrast \(filename) = \(ratio)")
        precondition(ratio >= 4.5, "Insufficient contrast: \(filename)")
    }

    static func press(_ title: String, in view: NSView, window: NSWindow) {
        guard let target = elements(view).first(where: { name($0) == title }) else {
            fatalError("Control missing: \(title)")
        }
        let button: AnyObject = target
        precondition(button.accessibilityPerformPress?() == true, "Cannot press \(title)")
        flush(window)
    }

    static func exerciseScroll(_ view: NSView, window: NSWindow) {
        guard let scroll = elements(view).compactMap({ $0 as? NSScrollView }).first,
              let document = scroll.documentView else { fatalError("Queue missing") }
        let bottom = document.bounds.height - scroll.contentSize.height
        precondition(bottom > 500, "Expected a long queue")
        for pass in 1...3 {
            let start = now
            for y in [bottom, 0] {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
                flush(window)
                precondition(abs(scroll.contentView.bounds.minY - y) < 2, "Queue did not scroll")
            }
            let elapsed = now - start
            print("Mac scroll \(pass) took \(elapsed) s including settling")
            if enforceBudgets { precondition(elapsed < 1.0, "Slow queue") }
        }
    }

    static func main() {
        let start = now
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DispatchQueue.main.async {
            run(start)
            NSApplication.shared.terminate(nil)
        }
        app.run()
    }

    static func run(_ start: Double) {
        // Enable the accessibility tree in our own ephemeral app only.
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 530),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let store = OfflineFixture.makeStore()
        let view = NSHostingView(rootView: MenuBarPopoverView(store: store))
        window.contentView = view
        window.orderBack(nil)
        flush(window)
        audit(view, required: ["New Album", "Refresh Albums", "Clear Done", "Remove Sample 1.jpg", "Upload 48 Photos"])
        let launch = now - start
        print("Menu ready after \(launch) s")
        if enforceBudgets { precondition(launch < 3, "Launch to usable menu") }
        auditFilename(store.queue[0].filename, in: view, window: window)
        exerciseScroll(view, window: window)

        var seed: UInt64 = 20261224
        print("Mac queue actions seed \(seed)")
        for _ in 0..<4 {
            seed = seed &* 6364136223846793005 &+ 1
            let item = store.queue[Int((seed >> 32) % 2)]
            print("Mac remove \(item.filename)")
            press("Remove " + item.filename, in: view, window: window)
            precondition(!store.queue.contains { $0.id == item.id }, "Removal failed for \(item.filename)")
        }
        press("Clear Done", in: view, window: window)
        precondition(store.completedCount == 0 && !store.queue.isEmpty)
        var cancelled = false
        let share = NSHostingView(rootView: ShareExtensionView(store: store, onCancel: { cancelled = true },
                                                               onComplete: { fatalError("Unexpected upload") }))
        window.contentView = share
        window.setContentSize(NSSize(width: 400, height: 500))
        flush(window)
        audit(share, required: ["New Album", "Refresh Albums", "Cancel", "Upload \(store.uploadableCount) Photos to Studio"])
        auditFilename(store.queue[0].filename, in: share, window: window)
        press("Cancel", in: share, window: window)
        precondition(cancelled)
        var usage = rusage()
        precondition(getrusage(RUSAGE_SELF, &usage) == 0)
        print("Mac peak RSS \(usage.ru_maxrss) bytes, seed 20261224")
        if enforceBudgets { precondition(usage.ru_maxrss > 0 && usage.ru_maxrss < 256_000_000) }
        print("PASS: menu and share interface")
    }
}
