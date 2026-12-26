import SwiftUI

/// Scripts, extensions and content blocking side by side. The pages themselves are the full
/// managers of the app; this only adds the switch between them.
struct SlantAddons: View {
    @Binding var importKind: BrowserView.ImportKind?
    @State private var page: Int
    @EnvironmentObject private var userscripts: UserScriptStore
    @EnvironmentObject private var runtime: ExtensionRuntime
    @EnvironmentObject private var adBlock: AdBlockEngine
    @EnvironmentObject private var services: AppServices
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(initial: BrowserSheet, importKind: Binding<BrowserView.ImportKind?>) {
        _importKind = importKind
        _page = State(initialValue: initial == .extensions ? 1 : (initial == .adblock ? 2 : 0))
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case 0: NavigationStack { UserscriptManagerView(importKind: $importKind).modifier(SheetDone()) }
                case 1: NavigationStack { ExtensionManagerView(importKind: $importKind).modifier(SheetDone()) }
                default: NavigationStack { AdBlockSettingsView().modifier(SheetDone()) }
                }
            }
            HStack(spacing: 2) {
                part(0, "脚本", "\(userscripts.scripts.filter(\.enabled).count) 个开着")
                part(1, "扩展", "\(runtime.records.filter(\.enabled).count) 个开着")
                part(2, "拦截", services.prefs.adBlockEnabled ? "已开" : "已关")
            }
            .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 6)
            .frame(maxWidth: 760).frame(maxWidth: .infinity)
            .background(Slant.paper.ignoresSafeArea())
            .overlay(alignment: .top) { Rectangle().fill(Slant.edge).frame(height: 4) }
            .buttonStyle(SlantPress())
        }
    }

    private func part(_ index: Int, _ title: String, _ detail: String) -> some View {
        let on = page == index
        return Button { withAnimation(Slant.motion(0.18, reduced: reduced)) { page = index } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.custom(Slant.fontName, fixedSize: 23))
                Text(detail).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(on ? Color.white : Slant.ink)
            .padding(.horizontal, 14).frame(maxWidth: .infinity).frame(height: 46)
            .background { SlantBox(fill: on ? Slant.red : Slant.gray) }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title).accessibilityValue(detail).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("addons." + title)
    }
}

/// 完成 on the first page of a sheet that would otherwise only close by swiping it down.
struct SheetDone: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.slant) private var slant
    func body(content: Content) -> some View {
        content.toolbar { if slant { ToolbarItem(placement: .topBarLeading) { Button("完成") { dismiss() }.accessibilityIdentifier("sheet.done") } } }
    }
}
