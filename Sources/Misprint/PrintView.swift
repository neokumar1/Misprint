import AppKit
import MetalKit
import MisprintPress
import SwiftUI

/// What the GPU draws: a photo's print or the wordmark of the empty window.
struct Impression {
    var stencils: Press.Stencils, look: Look, sheet: Sheet
    var frame = Loop.Frame.still
    var highlight: Highlight?
    var caption: Caption?
    var title: Title?
}

/// What someone does with the pointer or the keyboard on a print.
enum Touch {
    case begin
    /// Measured against the long side of the paper.
    case drag(x: Double, y: Double)
    case zoom(Double)
    case end
    case doubleClick
    case key(NSEvent.SpecialKey?, String, isLarge: Bool)
}

/// The print itself. It's only drawn again when something changes.
struct PrintView: NSViewRepresentable {
    let press: Press
    let impression: Impression
    let label: String
    /// Returns whether a key was used.
    let onTouch: (Touch) -> Bool

    func makeNSView(context: Context) -> Canvas {
        let view = Canvas(frame: .zero, device: press.device)
        view.press = press
        view.colorPixelFormat = Press.format
        view.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        // The print and its frame change in the same moment. Otherwise the old print is stretched into a new shape first.
        view.presentsWithTransaction = true
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        return view
    }

    func updateNSView(_ view: Canvas, context: Context) {
        view.impression = impression
        view.onTouch = onTouch
        view.setAccessibilityLabel(label)
        view.needsDisplay = true
    }

    final class Canvas: MTKView {
        var press: Press?, impression: Impression?
        private var words: Lettering?
        private var headline: Headline?
        var onTouch: (Touch) -> Bool = { _ in false }

        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let press, let impression, let target = currentRenderPassDescriptor, let drawable = currentDrawable, let commands = press.commands() else { return }
            words = (try? press.label(impression.caption, impression.look, on: impression.sheet, width: Int(drawableSize.width), reusing: words)) ?? nil
            headline = (try? press.headline(impression.title, impression.look, impression.stencils, on: impression.sheet, width: Int(drawableSize.width), label: words, reusing: headline)) ?? nil
            press.print(impression.stencils, impression.look, on: impression.sheet, frame: impression.frame, highlight: impression.highlight, label: words, headline: headline, into: target, commands)
            commands.commit()
            commands.waitUntilScheduled()
            drawable.present()
        }

        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            if event.clickCount == 2 { _ = onTouch(.doubleClick) }
            _ = onTouch(.begin)
            NSCursor.closedHand.push()
        }

        override func mouseDragged(with event: NSEvent) {
            let long = max(bounds.width, bounds.height)
            guard long > 0 else { return }
            _ = onTouch(.drag(x: event.deltaX / long, y: event.deltaY / long))
        }

        override func mouseUp(with event: NSEvent) {
            NSCursor.pop()
            _ = onTouch(.end)
        }

        override func magnify(with event: NSEvent) {
            if event.phase == .began { _ = onTouch(.begin) }
            _ = onTouch(.zoom(event.magnification))
            if event.phase == .ended || event.phase == .cancelled { _ = onTouch(.end) }
        }

        override func keyDown(with event: NSEvent) {
            if !onTouch(.key(event.specialKey, event.charactersIgnoringModifiers ?? "", isLarge: event.modifierFlags.contains(.shift))) { super.keyDown(with: event) }
        }
    }
}
