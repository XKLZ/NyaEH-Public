import AppKit

/// Menu items use the same template artwork as the compact pull-down button.
enum SearchScopeIcon {
    static func image(for scope: BookSearchScope,
                      symbol: (String) -> NSImage? = { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }) -> NSImage? {
        let fallback: String? = switch scope {
        case .continueReading: "bookmark"
        case .metadataPending: "cube"
        default: nil
        }
        guard let base = symbol(scope.systemImage) ?? fallback.flatMap(symbol) else { return nil }
        let badge = scope == .broken ? symbol("xmark") : nil
        return template(width: 18, height: 18) {
            NSGraphicsContext.saveGraphicsState()
            if scope == .completed {
                let mirror = NSAffineTransform()
                mirror.translateX(by: 18, yBy: 0)
                mirror.scaleX(by: -1, yBy: 1)
                mirror.concat()
            }
            draw(base, in: NSRect(x: 1, y: 1, width: 16, height: 16))
            NSGraphicsContext.restoreGraphicsState()
            if let badge {
                NSColor.clear.setFill()
                NSRect(x: 10, y: 0, width: 8, height: 8).fill(using: .clear)
                draw(badge, in: NSRect(x: 11, y: 0, width: 7, height: 7))
            }
        }
    }

    static func buttonFace(_ icon: NSImage) -> NSImage {
        let chevrons = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)
        return template(width: 32, height: 18) {
            draw(icon, in: NSRect(x: 0, y: 0, width: 18, height: 18))
            if let chevrons { draw(chevrons, in: NSRect(x: 23, y: 3, width: 9, height: 12)) }
        }
    }

    private static func template(width: CGFloat, height: CGFloat, draw: @escaping () -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            draw()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func draw(_ image: NSImage, in box: NSRect) {
        let scale = min(box.width / image.size.width, box.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2,
                              width: size.width, height: size.height))
    }
}
