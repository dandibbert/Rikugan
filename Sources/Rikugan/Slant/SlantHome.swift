import SwiftUI

/// Start page of the slanted interface: favourites, frequently visited sites and recent pages.
struct SlantHome: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject private var services: AppServices
    @EnvironmentObject private var profile: ProfileContext
    @EnvironmentObject private var manager: TabManager
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The opening animation belongs to a cold start only.
    @MainActor private static var opened = false
    @State private var arrived = SlantHome.opened

    private struct Site: Identifiable { let title: String; let url: String; var bookmark: BookmarkNode?; var id: String { url } }

    var body: some View {
        Group {
            if services.prefs.homepageMode == .blank { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) } else { page }
        }
        .buttonStyle(SlantPress()).foregroundStyle(Slant.ink)
        .background(alignment: .top) { backdrop }
        .onAppear { SlantHome.opened = true; arrived = true }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    CutTitle(text: tab.isPrivate ? "无痕" : "六眼", size: 50, stamped: arrived)
                    Spacer()
                    identity
                }.padding(.top, 12).padding(.bottom, 26)
                if tab.isPrivate {
                    Text("关闭无痕标签页后，不会保留浏览记录、Cookie、缓存和搜索记录。扩展在无痕中不运行。")
                        .font(.subheadline).foregroundStyle(Slant.soft).padding(.bottom, 22)
                }
                SlantHeading(title: "常用") { link("全部书签") { open(.bookmarks) } }
                let sites = self.sites
                if sites.isEmpty {
                    Text("加到个人收藏的网站会显示在这里。").font(.subheadline).foregroundStyle(Slant.soft).padding(.vertical, 18)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 12)], spacing: 14) {
                    ForEach(Array(sites.enumerated()), id: \.element.id) { index, site in
                        tile(site, index).offset(x: arrived ? 0 : -46).opacity(arrived ? 1 : 0)
                            .animation(Slant.motion(0.2, reduced: reduced, delay: 0.1 + Double(index) * 0.02), value: arrived)
                    }
                }.padding(.top, sites.isEmpty ? 0 : 14).padding(.bottom, 20).padding(.horizontal, 4)
                if !tab.isPrivate { continueReading }
                HStack(spacing: 0) {
                    direct("书签", "book") { open(.bookmarks) }
                    direct("历史", "clock") { open(.history) }
                    direct("下载", "arrow.down.circle") { open(.downloads) }
                    direct("脚本", "curlybraces") { open(.userscripts) }
                    direct("扩展", "puzzlepiece.extension") { open(.extensions) }
                    direct("设置", "gearshape") { open(.settings) }
                }.padding(.top, 12)
            }.padding(.horizontal, 20).padding(.bottom, 20).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
    }

    private var identity: some View {
        Menu {
            ForEach(services.profiles.profiles) { info in
                Button { services.profiles.switchTo(info.id) } label: { Label(info.name, icon: info.id == profile.id ? "checkmark" : info.symbol) }
            }
            Divider()
            Button { open(.profiles) } label: { Label("管理身份", icon: "gearshape") }
        } label: {
            HStack(spacing: 7) {
                Image(icon: profile.info.symbol)
                Text(profile.info.name).lineLimit(1)
                Image(icon: "chevron.down").font(.system(size: 11, weight: .black))
            }.font(.system(size: 15, weight: .bold)).foregroundStyle(Slant.night).padding(.horizontal, 18).frame(height: 46)
                .background { SlantBox(fill: .white, stroke: Slant.night, width: 3) }.contentShape(Rectangle())
        }.accessibilityLabel("当前身份：\(profile.info.name)，点按切换").accessibilityIdentifier("home.profiles")
    }

    @ViewBuilder private var continueReading: some View {
        let recent = self.recent
        SlantHeading(title: "接着看", red: true) { link("全部标签") { NotificationCenter.default.post(name: .rikuganShowTabs, object: manager) } }
        if recent.isEmpty {
            Text("看过的网页会留在这里，方便接着看。").font(.subheadline).foregroundStyle(Slant.soft).padding(.vertical, 18)
        }
        ForEach(Array(recent.enumerated()), id: \.element.id) { index, entry in
            Button { resume(entry) } label: { if index == 0 { lead(entry) } else { line(entry) } }
                .offset(x: arrived ? 0 : 60).opacity(arrived ? 1 : 0)
                .animation(Slant.motion(0.2, reduced: reduced, delay: 0.12 + Double(index) * 0.03), value: arrived)
        }
    }

    /// With the address bar above the page the slabs start lower, so they are cut shorter to stay
    /// clear of the first heading's link.
    private var barOnTop: Bool { sizeClass == .regular || services.prefs.toolbarPosition == .top }

    private var backdrop: some View {
        ZStack(alignment: .topTrailing) {
            Slant.paper
            if let image = wallpaper {
                GeometryReader { proxy in
                    Image(uiImage: image).resizable().scaledToFill().frame(width: proxy.size.width, height: proxy.size.height).clipped()
                        .overlay(Slant.paper.opacity(services.prefs.immersiveWallpaper ? 0.55 : 0.82))
                }
            }
            if services.prefs.homepageMode != .blank {
                ZStack {
                    SlantPolygon(points: [CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 0.73), CGPoint(x: 0, y: 1), CGPoint(x: 0.21, y: 0)]).fill(Slant.red)
                    SlantPolygon(points: [CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 0.59), CGPoint(x: 0.28, y: 0.78), CGPoint(x: 0.45, y: 0)]).fill(Slant.block)
                }.frame(width: 178, height: barOnTop ? 82 : 128)
            }
        }.ignoresSafeArea().accessibilityHidden(true)
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) { Text(title); Image(icon: "chevron.forward").font(.system(size: 11, weight: .bold)) }
                .font(.system(size: 14)).foregroundStyle(Slant.ink).frame(minHeight: 42)
        }
    }
    private func tile(_ site: Site, _ index: Int) -> some View {
        let style = [1, 0, 2, 0, 2, 0, 1, 2][index % 8]
        return Button { if let url = URL(string: site.url) { tab.load(url) } } label: {
            VStack(spacing: 7) {
                SiteMark(title: site.title, urlString: site.url, isPrivate: tab.isPrivate)
                    .foregroundStyle(style == 2 ? Slant.ink : Slant.onBlock).frame(maxWidth: .infinity).frame(height: 54)
                    .background { SlantBox(fill: [Slant.block, Slant.red, Slant.card][style], stroke: style == 1 ? nil : Slant.edge) }
                Text(site.title).font(.system(size: 13)).lineLimit(1)
            }
        }
        .accessibilityLabel(site.title)
        .contextMenu { if let node = site.bookmark { Button("从个人收藏删除", role: .destructive) { profile.bookmarks.delete(node) } } }
    }
    private func lead(_ entry: HistoryEntry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title(entry)).font(.system(size: 17, weight: .bold)).lineLimit(1)
                Text(SlantText.host(entry.url)).font(.system(size: 13)).foregroundStyle(Slant.onBlockSoft).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(SlantText.ago(entry.visitedAt)).font(.system(size: 13)).foregroundStyle(Slant.onBlockSoft)
        }.foregroundStyle(Slant.onBlock).padding(.horizontal, 22).frame(minHeight: 62)
            .background { SlantBox(fill: Slant.block, stroke: Slant.edge, shadow: Slant.red, width: 1) }.padding(.top, 14).padding(.bottom, 10).padding(.trailing, 8)
    }
    private func line(_ entry: HistoryEntry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title(entry)).font(.system(size: 16, weight: .bold)).lineLimit(1)
                Text(SlantText.host(entry.url)).font(.system(size: 13)).foregroundStyle(Slant.soft).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(SlantText.ago(entry.visitedAt)).font(.system(size: 13)).foregroundStyle(Slant.soft)
        }.frame(minHeight: 56).modifier(SlantRule())
    }
    private func direct(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) { Image(icon: symbol).font(.system(size: 21, weight: .semibold)).frame(height: 24); Text(title).font(.system(size: 13, weight: .medium)) }
                .frame(maxWidth: .infinity).frame(height: 62)
        }.accessibilityIdentifier("home." + title)
    }

    private func open(_ sheet: BrowserSheet) {
        NotificationCenter.default.post(name: .rikuganOpenSheet, object: manager, userInfo: ["sheet": sheet])
    }
    private func title(_ entry: HistoryEntry) -> String { entry.title.isEmpty ? SlantText.host(entry.url) : entry.title }
    private func resume(_ entry: HistoryEntry) {
        if let existing = manager.tabs.first(where: { !$0.isPrivate && !$0.isHome && $0.url?.absoluteString == entry.url }) { manager.select(existing) }
        else if let url = URL(string: entry.url) { tab.load(url) }
    }
    private var recent: [HistoryEntry] { Array(profile.history.entries.prefix(3)) }
    private var sites: [Site] {
        var result: [Site] = [], hosts = Set<String>()
        for node in profile.bookmarks.favorites {
            guard let url = node.url, let parsed = URL(string: url) else { continue }
            result.append(Site(title: node.title, url: url, bookmark: node))
            if let host = parsed.host { hosts.insert(host) }
        }
        guard services.prefs.showFrequentlyVisited, !tab.isPrivate else { return result }
        for entry in profile.history.frequentlyVisited(limit: 8) where result.count < 12 {
            guard let host = URL(string: entry.url)?.host, hosts.insert(host).inserted else { continue }
            result.append(Site(title: title(entry), url: entry.url))
        }
        return result
    }
    private var wallpaper: UIImage? {
        services.prefs.wallpaperFileName.flatMap { UIImage(contentsOfFile: AppPaths.wallpapers.appendingPathComponent($0).path) }
    }
}

/// A site's icon, or its first letter until (or unless) there is one.
private struct SiteMark: View {
    let title: String
    let urlString: String
    let isPrivate: Bool
    @State private var icon: UIImage?
    var body: some View {
        Group {
            if let icon { Image(uiImage: icon).resizable().scaledToFit().frame(width: 32, height: 32) }
            else { Text(String(title.prefix(1)).uppercased()).font(.custom(Slant.fontName, fixedSize: 32)) }
        }
        .task(id: urlString) { icon = await (isPrivate ? FaviconCache.privateSession : .shared).siteIcon(for: urlString) }
    }
}
