import AppKit
import AVFoundation

enum FallbackCoverStyle: String, CaseIterable, Codable, Identifiable {
    case automatic, teal, slate, moss

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Local cover composition; the canonical converter still owns M4B packaging.
@MainActor
enum AudiobookArtwork {
    static func png(title: String, author: String? = nil,
                    style: FallbackCoverStyle = .automatic,
                    brand: NSImage? = NSImage(named: "BrandIcon")) throws -> Data {
        let side = 1200
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap), let brand else {
            throw CocoaError(.fileWriteUnknown)
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let canvas = NSRect(x: 0, y: 0, width: CGFloat(side), height: CGFloat(side))
        let cleanTitle = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let displayTitle = cleanTitle.isEmpty ? "Untitled text" : cleanTitle
        // The automatic choice remains stable across launches and workflows.
        let automaticIndex = Int(displayTitle.utf8.reduce(UInt64(14695981039346656037)) {
            ($0 ^ UInt64($1)) &* 1099511628211
        } % 3)
        let paletteIndex: Int
        switch style {
        case .automatic: paletteIndex = automaticIndex
        case .teal: paletteIndex = 0
        case .slate: paletteIndex = 1
        case .moss: paletteIndex = 2
        }
        let palettes: [(NSColor, NSColor)] = [
            (NSColor(srgbRed: 0.025, green: 0.17, blue: 0.19, alpha: 1),
             NSColor(srgbRed: 0.10, green: 0.32, blue: 0.34, alpha: 1)),
            (NSColor(srgbRed: 0.11, green: 0.16, blue: 0.19, alpha: 1),
             NSColor(srgbRed: 0.22, green: 0.29, blue: 0.32, alpha: 1)),
            (NSColor(srgbRed: 0.12, green: 0.19, blue: 0.16, alpha: 1),
             NSColor(srgbRed: 0.28, green: 0.34, blue: 0.26, alpha: 1))
        ]
        NSGradient(starting: palettes[paletteIndex].0, ending: palettes[paletteIndex].1)!.draw(in: canvas, angle: 65)
        let ivory = NSColor(srgbRed: 0.98, green: 0.95, blue: 0.87, alpha: 1)
        ivory.withAlphaComponent(0.18).setStroke()
        let border = NSBezierPath(roundedRect: canvas.insetBy(dx: 55, dy: 55), xRadius: 18, yRadius: 18)
        border.lineWidth = 2
        border.stroke()

        draw("BOOKVOICED", in: NSRect(x: 100, y: 1090, width: 1000, height: 44),
             size: 27, color: ivory.withAlphaComponent(0.85), tracking: 5)
        let mark = NSRect(x: 390, y: 645, width: 420, height: 420)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: mark, xRadius: 78, yRadius: 78).addClip()
        brand.draw(in: mark, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        let titleArea = NSRect(x: 100, y: 235, width: 1000, height: 340)
        var size: CGFloat = 94
        var attributes = textAttributes(size: size, color: ivory, weight: .semibold)
        var bounds = (displayTitle as NSString).boundingRect(with: NSSize(width: titleArea.width, height: .greatestFiniteMagnitude),
                        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes)
        while bounds.height > titleArea.height && size > 34 {
            size -= 2
            attributes = textAttributes(size: size, color: ivory, weight: .semibold)
            bounds = (displayTitle as NSString).boundingRect(with: NSSize(width: titleArea.width, height: .greatestFiniteMagnitude),
                        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes)
        }
        let height = min(titleArea.height, ceil(bounds.height))
        let titleRect = NSRect(x: titleArea.minX, y: titleArea.midY - height / 2, width: titleArea.width, height: height)
        (displayTitle as NSString).draw(with: titleRect,
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], attributes: attributes)
        if let author, !author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draw(author, in: NSRect(x: 100, y: 155, width: 1000, height: 48),
                 size: 30, color: ivory.withAlphaComponent(0.85))
        }
        draw("AUDIOBOOK", in: NSRect(x: 100, y: 80, width: 1000, height: 36),
             size: 21, color: ivory.withAlphaComponent(0.65), tracking: 4)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }

    private static func textAttributes(size: CGFloat, color: NSColor,
                                        weight: NSFont.Weight = .medium, tracking: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        return [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
                .paragraphStyle: paragraph, .kern: tracking]
    }

    private static func draw(_ text: String, in rect: NSRect, size: CGFloat, color: NSColor, tracking: CGFloat = 0) {
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                               attributes: textAttributes(size: size, color: color, tracking: tracking))
    }

    /// Writes the fallback cover passed to the converter beside an imported book.
    /// The same bytes are returned so previews always match the embedded artwork.
    static func writeFallbackCover(for book: ConverterEvent, defaultTitle: String,
                                   style: FallbackCoverStyle, beside imported: URL) throws -> (url: URL, data: Data) {
        let data = try png(title: book.title ?? defaultTitle, author: book.author, style: style)
        let url = imported.deletingLastPathComponent().appendingPathComponent("fallback-cover.png")
        try data.write(to: url, options: .atomic)
        return (url, data)
    }

    static func embeddedCover(in url: URL) async throws -> Data? {
        let metadata = try await AVURLAsset(url: url).load(.commonMetadata)
        guard let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork).first else {
            return nil
        }
        return try await item.load(.dataValue)
    }

    /// Finder icons are optional filesystem metadata; the portable cover is in the M4B itself.
    @discardableResult
    static func applyFinderIcon(to url: URL) async -> Bool {
        guard let data = try? await embeddedCover(in: url), let image = NSImage(data: data) else { return false }
        return NSWorkspace.shared.setIcon(image, forFile: url.path, options: [])
    }
}
