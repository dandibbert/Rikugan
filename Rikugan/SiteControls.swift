import Foundation
import WebKit

/// Per-site switches shared by both interfaces.
extension BrowserSession {
    func updateSite(_ host: String, _ mutate: (inout SiteSettings) -> Void) {
        let key = host.lowercased()
        guard !key.isEmpty else { return }
        // A new record starts from what already applied here (for example a parent domain).
        var site = profile.site(for: key) ?? SiteSettings(host: key)
        site.host = key; mutate(&site)
        model?.updateProfile(profileID) { profile in
            if let index = profile.siteSettings.firstIndex(where: { $0.host.lowercased() == key }) { profile.siteSettings[index] = site }
            else { profile.siteSettings.append(site) }
        }
    }

    // MARK: Extensions on one site

    static func extensionsAllowed(on host: String?, sites: [SiteSettings]) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return true }
        return !sites.contains { $0.extensionsEnabled == false && covers($0.host.lowercased(), host) }
    }
    static func covers(_ parent: String, _ host: String) -> Bool { host == parent || host.hasSuffix("." + parent) }
    func extensionsAllowed(on host: String?) -> Bool { Self.extensionsAllowed(on: host, sites: profile.siteSettings) }

    func setExtensions(allowed: Bool, on host: String) {
        let key = host.lowercased()
        guard !key.isEmpty else { return }
        let before = Self.blockedHosts(profile.siteSettings)
        if allowed {
            // A block on a parent domain also covers this host, so lift every one that applies.
            model?.updateProfile(profileID) { profile in
                for index in profile.siteSettings.indices where Self.covers(profile.siteSettings[index].host.lowercased(), key) {
                    profile.siteSettings[index].extensionsEnabled = nil
                }
            }
        } else { updateSite(key) { $0.extensionsEnabled = false } }
        let after = Self.blockedHosts(profile.siteSettings)
        for record in profile.extensions {
            guard let context = contexts[record.id] else { continue }
            applySitePermissions(to: context, record: record, lifting: before.subtracting(after))
        }
        for tab in tabs { tab.syncExtensionDNR() }
        objectWillChange.send()
    }
    private static func blockedHosts(_ sites: [SiteSettings]) -> Set<String> {
        Set(sites.filter { $0.extensionsEnabled == false }.map { $0.host.lowercased() })
    }
    /// WebKit checks host-specific denials before broader grants, so a denied
    /// pattern keeps content scripts and host access away from this site only.
    func applySitePermissions(to context: WKWebExtensionContext, record: ExtensionRecord, lifting: Set<String> = []) {
        for host in lifting { for match in Self.patterns(for: host) { context.setPermissionStatus(.unknown, for: match) } }
        if !lifting.isEmpty {
            // Restore grants whose pattern text happens to equal a lifted denial.
            for pattern in record.requestedPatterns + record.allowedPatterns {
                guard let match = try? WKWebExtension.MatchPattern(string: pattern) else { continue }
                context.setPermissionStatus(record.allowedPatterns.contains(pattern) ? .grantedExplicitly : .deniedExplicitly, for: match)
            }
        }
        for host in Self.blockedHosts(profile.siteSettings) {
            for match in Self.patterns(for: host) { context.setPermissionStatus(.deniedExplicitly, for: match) }
        }
    }
    private static func patterns(for host: String) -> [WKWebExtension.MatchPattern] {
        ["*://\(host)/*", "*://*.\(host)/*"].compactMap { try? WKWebExtension.MatchPattern(string: $0) }
    }
}

extension BrowserTab {
    var host: String { (existingWebView?.url?.host ?? URL(string: address)?.host ?? "").lowercased() }

    var darkMode: String { session?.profile.site(for: host)?.darkMode ?? session?.profile.settings.darkMode ?? "off" }
    var blockingAllowed: Bool { (session?.profile.settings.contentBlocking ?? true) && (session?.profile.site(for: host)?.contentBlocking ?? true) }
    var extensionsAllowed: Bool { !isPrivate && (session?.extensionsAllowed(on: host) ?? true) }

    func toggleBlocking() {
        guard let session else { return }
        let turnOn = !blockingAllowed
        if isHome || host.isEmpty || (turnOn && !session.profile.settings.contentBlocking) {
            session.model?.updateProfile(session.profileID) { $0.settings.contentBlocking = turnOn }
        }
        if !isHome, !host.isEmpty { session.updateSite(host) { $0.contentBlocking = turnOn ? nil : false } }
        Task { [weak self] in
            await BlockListCoordinator.rebuild(session)
            guard let self else { return }
            self.syncContentRules()
            if !self.isHome { self.existingWebView?.reload() }
        }
    }
    func toggleScripts() {
        guard let session, !host.isEmpty else { return }
        let next = !userscriptsAllowed
        session.updateSite(host) { $0.userScriptsEnabled = next }
        session.refreshScripts(); existingWebView?.reload()
    }
    func toggleExtensions() {
        guard let session, !host.isEmpty, !isPrivate else { return }
        session.setExtensions(allowed: !session.extensionsAllowed(on: host), on: host)
        existingWebView?.reload()
    }
    func restoreOriginalText() {
        translated = false
        guard let webView = existingWebView else { return }
        Task { _ = await PageTools.call("RikuganPageTools.restoreTexts()", in: webView) }
    }
}
