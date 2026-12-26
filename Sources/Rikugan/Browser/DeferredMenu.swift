import SwiftUI
import UIKit

/// A toolbar button whose UIKit menu is built only at the moment it opens.
///
/// A SwiftUI `Menu` re-evaluates its content every time the view that owns it updates, and the
/// page menu's owner updates constantly while a page is open: userscripts start and register
/// commands, extensions change badges, media is sniffed, loading progresses. Each update while
/// the menu is on screen makes UIKit replace and re-measure the visible menu, which is what showed
/// up as rows wrapping, jumping or the menu scrolling so its top row was cut off. Here the button
/// owns one `UIMenu` that is never replaced; its only child is an *uncached* deferred element, so
/// every open takes a fresh snapshot and a menu already on screen is left alone. Submenus are
/// deferred the same way, so they read their contents (script commands, extension entries) when
/// they are opened rather than when the top level was.
struct DeferredMenuButton: UIViewRepresentable {
    var icon: String
    var pointSize: CGFloat = 19
    var accessibilityLabel: String
    var accessibilityIdentifier: String?
    var content: @MainActor () -> [UIMenuElement]

    func makeCoordinator() -> Coordinator { Coordinator(content: content) }

    func makeUIView(context: Context) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = Icons.uiImage(icon, configuration: UIImage.SymbolConfiguration(pointSize: pointSize))
        configuration.contentInsets = .zero
        // Tint is inherited from the window (Theme.applyToWindows), like the SwiftUI buttons beside it.
        let button = UIButton(configuration: configuration)
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityIdentifier = accessibilityIdentifier
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.menu = UIMenu(children: [MenuBuilder.deferred { [weak coordinator = context.coordinator] in coordinator?.content() ?? [] }])
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        // Only the provider changes; a presented menu is never touched.
        context.coordinator.content = content
        button.accessibilityLabel = accessibilityLabel
    }

    @MainActor final class Coordinator {
        var content: @MainActor () -> [UIMenuElement]
        init(content: @escaping @MainActor () -> [UIMenuElement]) { self.content = content }
    }
}

/// The same open-time menu as an invisible button laid over a SwiftUI label. With `tap`, a tap
/// runs it and the menu opens on a long press.
struct DeferredMenuArea: UIViewRepresentable {
    var accessibilityLabel: String
    var accessibilityIdentifier: String
    var accessibilityValue: String?
    var tap: (@MainActor () -> Void)?
    var content: @MainActor () -> [UIMenuElement]

    @MainActor final class Coordinator {
        var content: @MainActor () -> [UIMenuElement]
        var tap: (@MainActor () -> Void)?
        init(content: @escaping @MainActor () -> [UIMenuElement]) { self.content = content }
    }

    func makeCoordinator() -> Coordinator { Coordinator(content: content) }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .custom)
        button.showsMenuAsPrimaryAction = tap == nil
        if tap != nil { button.addAction(UIAction { [weak coordinator = context.coordinator] _ in coordinator?.tap?() }, for: .touchUpInside) }
        button.accessibilityIdentifier = accessibilityIdentifier
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] { button.setContentHuggingPriority(.defaultLow, for: axis) }
        button.menu = UIMenu(children: [MenuBuilder.deferred { [weak coordinator = context.coordinator] in coordinator?.content() ?? [] }])
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.content = content
        context.coordinator.tap = tap
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityValue = accessibilityValue
        button.isEnabled = context.environment.isEnabled
    }
}

/// UIKit menu helpers that read like the SwiftUI menu code they replace.
@MainActor enum MenuBuilder {
    static func item(_ title: String, icon: String? = nil, image: UIImage? = nil, checked: Bool = false, disabled: Bool = false,
                     destructive: Bool = false, _ handler: @escaping () -> Void) -> UIAction {
        var attributes: UIMenuElement.Attributes = []
        if disabled { attributes.insert(.disabled) }
        if destructive { attributes.insert(.destructive) }
        let action = UIAction(title: title, image: image ?? icon.flatMap { Icons.uiImage($0) }, attributes: attributes) { _ in
            // Let the menu finish dismissing before a sheet or alert is presented.
            DispatchQueue.main.async(execute: handler)
        }
        action.state = checked ? .on : .off
        return action
    }
    /// A disabled row used as an explanation ("此页面没有脚本命令").
    static func note(_ title: String) -> UIAction {
        UIAction(title: title, attributes: .disabled) { _ in }
    }
    static func section(_ children: [UIMenuElement]) -> UIMenu {
        UIMenu(options: .displayInline, children: children)
    }
    /// A submenu whose children are built when it opens.
    static func submenu(_ title: String, icon: String? = nil, image: UIImage? = nil, _ children: @escaping @MainActor () -> [UIMenuElement]) -> UIMenu {
        UIMenu(title: title, image: image ?? icon.flatMap { Icons.uiImage($0) }, children: [deferred(children)])
    }
    static func deferred(_ children: @escaping @MainActor () -> [UIMenuElement]) -> UIDeferredMenuElement {
        UIDeferredMenuElement.uncached { completion in
            MainActor.assumeIsolated { completion(children()) }
        }
    }
}
