import AppKit
import SwiftUI

/// Native selectable, read-only text with efficient layout for whole books.
struct ExtractedTextView: NSViewRepresentable {
    let text: String
    let identity: String
    @Environment(\.colorScheme) private var colorScheme

    final class Coordinator { var identity: String?; var dark = false }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        view.isEditable = false; view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 24, height: 24)
        view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.setAccessibilityLabel("Extracted book text")
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let changedSection = context.coordinator.identity != identity
        let dark = colorScheme == .dark
        // The identity names the text, so large books are never compared character by character.
        guard context.coordinator.dark != dark || changedSection else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.45
        paragraph.paragraphSpacing = 10
        view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont(name: "Georgia", size: 16) ?? NSFont.systemFont(ofSize: 16),
            .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
        ]))
        if changedSection { view.scrollRangeToVisible(NSRange(location: 0, length: 0)) }
        context.coordinator.identity = identity; context.coordinator.dark = dark
    }
}
