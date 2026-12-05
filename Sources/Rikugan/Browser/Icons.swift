import SwiftUI
import UIKit

/// Rikugan's icon set. Call sites use SF Symbol names; when the asset catalog has a custom symbol
/// "rk.<name>" (Phosphor icons converted by scripts/gen_icons.py — rounder, softer line icons)
/// that is drawn instead, otherwise the system symbol. Custom symbols behave like SF Symbols:
/// they scale with the font, take the tint / foreground style and work in UIKit menus.
enum Icons {
    private static var cache: [String: Bool] = [:]
    private static let lock = NSLock()

    /// Asset name to use for `name` (the custom one when it exists).
    static func resolved(_ name: String) -> (name: String, custom: Bool) {
        let custom = "rk." + name
        lock.lock(); defer { lock.unlock() }
        if let hit = cache[name] { return hit ? (custom, true) : (name, false) }
        let exists = UIImage(named: custom) != nil
        cache[name] = exists
        return exists ? (custom, true) : (name, false)
    }

    static func uiImage(_ name: String, configuration: UIImage.SymbolConfiguration? = nil) -> UIImage? {
        let (asset, custom) = resolved(name)
        if custom { return UIImage(named: asset, in: nil, with: configuration) }
        return configuration.map { UIImage(systemName: name, withConfiguration: $0) } ?? UIImage(systemName: name)
    }
}

extension Icons {
    /// `name` with a small count badge in its top-right corner, the size of the plain icon, so a
    /// menu row can show a count without a longer (and possibly wrapping) title. The badge and its
    /// knocked-out digits are one template image, so it takes the menu's tint like other icons.
    static func badged(_ name: String, count: Int) -> UIImage? {
        let config = UIImage.SymbolConfiguration(textStyle: .body)
        guard let base = uiImage(name, configuration: config) else { return nil }
        let size = base.size
        let text = (count > 9 ? "9+" : "\(count)") as NSString
        let font = UIFont.systemFont(ofSize: max(8, size.height * 0.45), weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
        let textSize = text.size(withAttributes: attributes)
        let height = ceil(textSize.height)
        let badge = CGRect(x: size.width - max(height, textSize.width + height * 0.4), y: 0,
                           width: max(height, textSize.width + height * 0.4), height: height)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            base.withTintColor(.black, renderingMode: .alwaysOriginal).draw(in: CGRect(origin: .zero, size: size))
            // Gap around the badge, the badge, then the digits cut out of it.
            cg.setBlendMode(.clear)
            UIBezierPath(roundedRect: badge.insetBy(dx: -1.5, dy: -1.5), cornerRadius: height / 2 + 1.5).fill()
            cg.setBlendMode(.normal)
            UIColor.black.setFill()
            UIBezierPath(roundedRect: badge, cornerRadius: height / 2).fill()
            cg.setBlendMode(.destinationOut)
            text.draw(at: CGPoint(x: badge.midX - textSize.width / 2, y: badge.midY - textSize.height / 2), withAttributes: attributes)
        }
        return image.withRenderingMode(.alwaysTemplate)
    }
}

extension Image {
    /// An icon by SF Symbol name, drawn from Rikugan's icon set when it has one.
    init(icon name: String) {
        let (asset, custom) = Icons.resolved(name)
        if custom { self.init(asset) } else { self.init(systemName: name) }
    }
}

extension Label where Title == Text, Icon == Image {
    init<S: StringProtocol>(_ title: S, icon name: String) {
        self.init { Text(title) } icon: { Image(icon: name) }
    }

    init(_ titleKey: LocalizedStringKey, icon name: String) {
        self.init { Text(titleKey) } icon: { Image(icon: name) }
    }
}

extension UIImage {
    /// UIKit counterpart of `Image(icon:)`.
    static func icon(_ name: String) -> UIImage? { Icons.uiImage(name) }
}
