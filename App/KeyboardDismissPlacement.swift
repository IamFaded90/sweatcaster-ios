import Foundation

/// Placement for editors (such as WebKit) that own their accessory view.
/// Coordinates have already been converted from the keyboard's screen space.
enum KeyboardDismissPlacement {
    static func frame(keyboard: CGRect, bounds: CGRect, safeBounds: CGRect,
                      size: CGSize = CGSize(width: 152, height: 44)) -> CGRect? {
        let values = [keyboard.minX, keyboard.minY, keyboard.width, keyboard.height,
                      bounds.minX, bounds.minY, bounds.width, bounds.height,
                      safeBounds.minX, safeBounds.minY, safeBounds.width, safeBounds.height,
                      size.width, size.height]
        guard values.allSatisfy(\.isFinite), keyboard.width > 0, keyboard.height > 0,
              bounds.width > 0, bounds.height > 0, size.width >= 44, size.height >= 44 else { return nil }
        let visible = keyboard.intersection(bounds)
        let safe = safeBounds.intersection(bounds)
        guard !visible.isNull, visible.width >= 44, visible.height > 1,
              !safe.isNull, safe.width >= 60, visible.minY < safe.maxY, visible.maxY > safe.minY else { return nil }

        let width = min(size.width, safe.width - 16)
        let right = min(safe.maxX - 8, visible.maxX - 8)
        let x = max(safe.minX + 8, right - width)
        let roomAbove = visible.minY - safe.minY
        if roomAbove >= 44 {
            let height = min(size.height, roomAbove)
            return CGRect(x: x, y: visible.minY - height, width: width, height: height)
        }
        // A floating keyboard near the top can leave room only below its keys.
        let roomBelow = safe.maxY - visible.maxY
        guard visible.width < safe.width * 0.85, roomBelow >= 44 else { return nil }
        return CGRect(x: x, y: visible.maxY, width: width, height: min(size.height, roomBelow))
    }
}
