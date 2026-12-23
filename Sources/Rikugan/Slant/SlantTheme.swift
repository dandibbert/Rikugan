import SwiftUI
import UIKit

private struct SlantStyleKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var slant: Bool { get { self[SlantStyleKey.self] } set { self[SlantStyleKey.self] = newValue } }
}

enum Slant {
    static let paper = color(0xf1f1ed, 0x191b1c)
    static let ink = color(0x151515, 0xe2e3df)
    static let uiRed = UIColor { $0.userInterfaceStyle == .dark ? rgb(0xb93e2f) : rgb(0xd0301f) }
    static let red = Color(uiColor: uiRed)
    static let gray = color(0xd3d6d4, 0x3a3f40)
    static let card = color(0xffffff, 0x25292a)
    static let soft = color(0x555a5a, 0xa7acaa)
    /// Solid black blocks. They stay darker than the page at night.
    static let block = color(0x151515, 0x0b0c0c)
    static let edge = color(0x151515, 0x5a6061)
    static let onBlock = Color(red: 0.95, green: 0.95, blue: 0.93)
    static let onBlockSoft = Color(red: 0.79, green: 0.80, blue: 0.80)
    static let night = Color(red: 0.082, green: 0.082, blue: 0.082)
    static let paperFixed = Color(red: 0.945, green: 0.945, blue: 0.929)

    static let fontName = "WDXLLubrifontSC-Regular"
    /// Display lettering for titles and switch names. Missing glyphs fall back to the system font.
    static func display(_ size: CGFloat) -> Font { .custom(fontName, size: size, relativeTo: .title2) }
    static let lean: CGFloat = 0.2126 // tan 12°

    static func curve(_ duration: Double) -> Animation { .timingCurve(0.18, 0.9, 0.25, 1, duration: duration) }
    static func motion(_ duration: Double, reduced: Bool, delay: Double = 0) -> Animation? { reduced ? nil : curve(duration).delay(delay) }

    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }
    private static func rgb(_ value: UInt32) -> UIColor {
        UIColor(red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}

/// A parallelogram leaning 12° to the right, kept inside its own frame.
struct SlantShape: Shape {
    var maxLean: CGFloat = 20
    func path(in rect: CGRect) -> Path {
        let shift = min(rect.height * Slant.lean, maxLean, rect.width / 2)
        return Path { path in
            path.move(to: CGPoint(x: rect.minX + shift, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - shift, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

struct SlantBox: View {
    var fill: Color
    var stroke: Color? = nil
    var shadow: Color? = nil
    var width: CGFloat = 2
    var body: some View {
        ZStack {
            if let shadow { SlantShape().fill(shadow).offset(x: 6, y: 6) }
            SlantShape().fill(fill)
            if let stroke { SlantShape().stroke(stroke, lineWidth: width) }
        }.accessibilityHidden(true)
    }
}

struct SlantPolygon: Shape {
    /// Points in unit space.
    var points: [CGPoint]
    func path(in rect: CGRect) -> Path {
        Path { path in
            for (index, point) in points.enumerated() {
                let target = CGPoint(x: rect.minX + point.x * rect.width, y: rect.minY + point.y * rect.height)
                if index == 0 { path.move(to: target) } else { path.addLine(to: target) }
            }
            path.closeSubpath()
        }
    }
}

/// Page titles only: every character is its own cut-out block.
struct CutTitle: View {
    let text: String
    var size: CGFloat = 44
    var onDark = false
    var stamped = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    private static let angles: [Double] = [-5, 4, -3, 3, -4]
    private static let scales: [CGFloat] = [1, 0.86, 1.02, 0.88, 0.96]
    var body: some View {
        HStack(spacing: -3) {
            ForEach(Array(text.enumerated()), id: \.offset) { index, character in
                let step = index % 5, scale = Self.scales[step]
                let white = step == 2, red = step == 1 || step == 4
                Text(String(character)).font(.custom(Slant.fontName, fixedSize: size * scale))
                    .foregroundStyle(white ? Slant.night : Slant.onBlock)
                    .frame(width: size * scale * 1.12, height: size * scale * 1.22)
                    .background(white ? Color.white : (red ? Slant.red : (onDark ? Color(white: 0.23) : Slant.block)))
                    .overlay { if white { Rectangle().strokeBorder(Slant.night, lineWidth: size > 30 ? 3 : 2) } }
                    .rotationEffect(.degrees(Self.angles[step]))
                    .scaleEffect(stamped ? 1 : 1.7).opacity(stamped ? 1 : 0)
                    .animation(Slant.motion(0.18, reduced: reduced, delay: Double(index) * 0.06), value: stamped)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore).accessibilityLabel(text).accessibilityAddTraits(.isHeader)
    }
}

/// Section heading: a black (or red) block running off the left edge, on a thick rule.
struct SlantHeading<Trailing: View>: View {
    let title: String
    var red = false
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 0) {
            Text(title).font(Slant.display(25)).foregroundStyle(Slant.onBlock).lineLimit(1)
                .padding(.leading, 30).padding(.trailing, 22).frame(minHeight: 42)
                .background { SlantBox(fill: red ? Slant.red : Slant.block) }
                .padding(.leading, -30).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing.font(.footnote).foregroundStyle(Slant.soft)
        }.overlay(alignment: .bottom) { Rectangle().fill(Slant.edge).frame(height: 4).offset(y: 2) }.padding(.bottom, 2)
    }
}
extension SlantHeading where Trailing == EmptyView {
    init(title: String, red: Bool = false) { self.init(title: title, red: red) { EmptyView() } }
}

struct SlantPress: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.35)
            .offset(x: configuration.isPressed && !reduced ? 2 : 0, y: configuration.isPressed && !reduced ? 2 : 0)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// A small slanted switch that replaces the system toggle in this interface.
struct SlantToggleStyle: ToggleStyle {
    var showsLabel = true
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            if showsLabel { configuration.label; Spacer(minLength: 8) }
            SlantSwitchMark(on: configuration.isOn)
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}
struct SlantSwitchMark: View {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        ZStack(alignment: on ? .trailing : .leading) {
            SlantShape().fill(on ? Slant.block : Slant.card)
            SlantShape().stroke(Slant.edge, lineWidth: 2)
            SlantShape().fill(on ? Slant.red : Slant.soft).frame(width: 25, height: 19).padding(.horizontal, 5)
        }.frame(width: 54, height: 29).frame(minHeight: 44).animation(Slant.motion(0.16, reduced: reduced), value: on)
    }
}

/// Page chrome shared by every secondary screen. Classic keeps the plain system title.
/// The interface cannot change while a sheet is open (see SheetContent), so the branch is stable.
private struct PageTitleModifier: ViewModifier {
    @Environment(\.slant) private var slant
    let title: String
    func body(content: Content) -> some View {
        if slant {
            content
                .listStyle(.grouped)
                .scrollContentBackground(.hidden)
                .background(Slant.paper.ignoresSafeArea())
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text(title).font(.custom(Slant.fontName, fixedSize: 21)).foregroundStyle(Slant.onBlock).lineLimit(1)
                            .padding(.horizontal, 16).frame(height: 32).background { SlantBox(fill: Slant.block) }
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                .toolbarBackground(Slant.paper, for: .navigationBar)
                .toggleStyle(SlantToggleStyle())
        } else { content.navigationTitle(title) }
    }
}
/// A switch without its label, in the current interface's style.
private struct BareToggleModifier: ViewModifier {
    @Environment(\.slant) private var slant
    func body(content: Content) -> some View {
        if slant { content.toggleStyle(SlantToggleStyle(showsLabel: false)) } else { content.labelsHidden() }
    }
}
extension View {
    func pageTitle(_ title: String) -> some View { modifier(PageTitleModifier(title: title)) }
    func bareToggle() -> some View { modifier(BareToggleModifier()) }
    func slantCover<Cover: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Cover) -> some View {
        modifier(SlantCover(shown: isPresented, cover: content))
    }
}

/// Full-screen change: red and black slabs sweep across and the page is swapped while they cover it.
struct SlantCover<Cover: View>: ViewModifier {
    @Binding var shown: Bool
    @ViewBuilder var cover: () -> Cover
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var mounted = false
    @State private var sweeping = false
    @State private var travel: CGFloat = 0
    @State private var run = 0
    static var duration: Double { 0.44 }
    func body(content: Content) -> some View {
        content.accessibilityHidden(mounted)
            .overlay { if mounted { cover().transition(.identity) } }
            .overlay { if sweeping { SlantSweep(travel: travel).ignoresSafeArea().allowsHitTesting(true).accessibilityHidden(true) } }
            .onAppear { if shown { mounted = true } }
            .onChange(of: shown) { _, value in change(to: value) }
    }
    private func change(to value: Bool) {
        run += 1
        let current = run
        guard !reduced else { sweeping = false; mounted = value; return }
        travel = 0; sweeping = true
        Task { @MainActor in
            // One pass so the slabs exist off screen before they start moving.
            try? await Task.sleep(nanoseconds: 16_000_000)
            guard run == current else { return }
            withAnimation(.easeInOut(duration: Self.duration)) { travel = 1 }
            try? await Task.sleep(nanoseconds: UInt64(Self.duration * 500_000_000))
            guard run == current else { return }
            mounted = shown
            try? await Task.sleep(nanoseconds: UInt64(Self.duration * 520_000_000))
            guard run == current else { return }
            sweeping = false
        }
    }
}
struct SlantSweep: View, Animatable {
    var travel: CGFloat
    var animatableData: CGFloat { get { travel } set { travel = newValue } }
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let red = size.width + size.height * Slant.lean * 2 + 400
            let shift = (travel * 2 - 1) * (red / 2 + size.width / 2)
            ZStack {
                SlantShape(maxLean: .infinity).fill(Slant.red).frame(width: red)
                SlantShape(maxLean: .infinity).fill(Slant.night).frame(width: red - 120)
            }.frame(width: size.width, height: size.height).offset(x: shift)
        }
    }
}

/// Slanted-edge reveal used when home leaves for a page and comes back.
struct SlantReveal: ViewModifier, Animatable {
    var amount: CGFloat
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func body(content: Content) -> some View {
        content.clipShape(SlantCurtain(amount: amount)).overlay {
            if amount > 0 && amount < 1 { SlantCurtain(amount: amount, band: 12).fill(Slant.red).allowsHitTesting(false) }
        }
    }
}
struct SlantCurtain: Shape {
    var amount: CGFloat
    var band: CGFloat? = nil
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func path(in rect: CGRect) -> Path {
        let lean = rect.height * Slant.lean
        let edge = rect.minX + (rect.width + lean) * amount
        let left = band.map { edge - $0 }
        // Reach above the safe area so artwork under the status bar is revealed too.
        let above: CGFloat = 140, extra = above * Slant.lean
        return Path { path in
            path.move(to: CGPoint(x: left.map { $0 + extra } ?? rect.minX, y: rect.minY - above))
            path.addLine(to: CGPoint(x: edge + extra, y: rect.minY - above))
            path.addLine(to: CGPoint(x: edge - lean, y: rect.maxY))
            path.addLine(to: CGPoint(x: left.map { $0 - lean } ?? rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
extension AnyTransition {
    static func slantReveal(reduced: Bool) -> AnyTransition {
        reduced ? .identity : .modifier(active: SlantReveal(amount: 0), identity: SlantReveal(amount: 1))
    }
}

struct SlantRule: ViewModifier {
    func body(content: Content) -> some View { content.overlay(alignment: .bottom) { Rectangle().fill(Slant.gray).frame(height: 2) } }
}
