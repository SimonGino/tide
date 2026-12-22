import AppKit
import CoreText
import TideCore

@MainActor
enum MenuBarStatusImageRenderer {
    typealias HitRange = (range: ClosedRange<CGFloat>, cell: MenuBarQuotaCell)

    private struct Column {
        let cell: MenuBarQuotaCell
        let x: CGFloat
        let right: CGFloat
        let logo: NSImage?
        let font: NSFont
    }

    static func render(
        cells: [MenuBarQuotaCell], showLogos: Bool, showAppIcon: Bool
    ) -> (image: NSImage, cellHitRanges: [HitRange]) {
        let wave = showAppIcon || cells.isEmpty ? MenuBarPanelController.loadMenuBarIcon() : nil
        var x: CGFloat = wave == nil ? 0 : 19
        var ranges: [HitRange] = []
        var columns: [Column] = []
        for cell in cells {
            if x > 0 { x += 9 }
            let stacked = cell.rows.count > 1
            let font = NSFont.monospacedDigitSystemFont(ofSize: stacked ? 9.5 : 11.5, weight: stacked ? .semibold : .medium)
            let width = cell.rows.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 0
            let logo = showLogos ? providerLogo(cell.provider) : nil
            let right = x + (logo == nil ? 0 : 17) + width
            columns.append(Column(cell: cell, x: x, right: right, logo: logo, font: font))
            ranges.append((max(0, x - 4)...(right + 4), cell))
            x = right
        }
        let layout = columns
        let image = NSImage(size: NSSize(width: x, height: 22), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            if let wave { drawTemplate(wave, x: 0, size: 19, in: context) }
            for (index, column) in layout.enumerated() {
                if let logo = column.logo {
                    drawTemplate(logo, x: column.x, size: 14, in: context)
                } else if index > 0 && !showLogos {
                    NSColor.labelColor.withAlphaComponent(0.32).setFill()
                    NSRect(x: column.x - 5, y: 4.5, width: 1, height: 13).fill()
                }
                let font = column.font
                let step = font.capHeight + 2.5
                let top = 11 - font.capHeight / 2 + CGFloat(column.cell.rows.count - 1) * step / 2
                for (row, text) in column.cell.rows.enumerated() {
                    let rowLow = row < column.cell.rowIsLow.count ? column.cell.rowIsLow[row] : column.cell.isLow
                    let color: NSColor = rowLow ? .systemRed : .labelColor
                    let line = CTLineCreateWithAttributedString(NSAttributedString(
                        string: text, attributes: [.font: font, .foregroundColor: color]
                    ))
                    let width = CTLineGetTypographicBounds(line, nil, nil, nil)
                    context.textMatrix = .identity
                    context.textPosition = CGPoint(x: column.right - width, y: (2 * (top - CGFloat(row) * step)).rounded() / 2)
                    CTLineDraw(line, context)
                }
            }
            return true
        }
        image.cacheMode = .never
        image.accessibilityDescription = cells.map(\.tooltipBlock).joined(separator: "\n")
        return (image, ranges)
    }

    private static func providerLogo(_ provider: ProviderID?) -> NSImage? {
        if let provider, let image = ProviderIconView.loadSVGImage(for: provider) { return image }
        return NSImage(systemSymbolName: "gauge.with.dots.needle.33percent", accessibilityDescription: nil)
    }

    private static func drawTemplate(_ image: NSImage, x: CGFloat, size: CGFloat, in context: CGContext) {
        let frame = CGRect(x: x, y: (22 - size) / 2, width: size, height: size)
        // Isolate the alpha mask from the status bar background and neighboring digits.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        image.draw(in: frame)
        NSColor.labelColor.setFill()
        frame.fill(using: .sourceIn)
        context.endTransparencyLayer()
    }

    static func renderPNGData(
        cells: [MenuBarQuotaCell], showLogos: Bool = true, showAppIcon: Bool = true, dark: Bool
    ) -> Data? {
        let image = render(cells: cells, showLogos: showLogos, showAppIcon: showAppIcon).image
        let size = NSSize(width: image.size.width + 20, height: 22)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) else { return nil }
        bitmap.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        appearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            NSColor(white: dark ? 0.14 : 0.97, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            image.draw(at: NSPoint(x: 10, y: 0), from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }
        return bitmap.representation(using: .png, properties: [:])
    }
}
