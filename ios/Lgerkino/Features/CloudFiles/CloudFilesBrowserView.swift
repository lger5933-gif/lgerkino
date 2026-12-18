import SwiftUI

// MARK: - Natural Episode Sorter (S01E01 / 第01集 / EP01)

public enum CloudFileNaturalSorter {
    /// Extracts numeric episode/season order so `S01E2` sorts before `S01E10`.
    public static func sortNames(_ names: [String]) -> [String] {
        names.sorted { a, b in
            a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    public static func isVideoFileName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ["mp4", "mkv", "mov", "m4v", "ts", "flv", "avi", "webm", "m3u8"].contains(ext)
    }

    public static func isSubtitleFileName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ["srt", "ass", "ssa", "vtt"].contains(ext)
    }

    public static func isAudioFileName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return MusicStore.supportedAudioExtensions.contains(ext)
    }
}

// MARK: - Cloud Drive Direct File Entry

public struct CloudBrowserEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let isFolder: Bool
    public let sizeBytes: Int64
    public let path: String
    public let directURL: URL?
    public let headers: [String: String]

    public var formattedSize: String {
        guard sizeBytes > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

// MARK: - Cloud Files Browser View (WebDAV / Alist / Mounted Cloud Drives)

struct CloudFilesBrowserView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.kinoAccentPalette) private var accentPalette

    @State private var selectedMountIndex: Int = 0
    @State private var breadcrumbs: [String] = ["/"]
    @State private var entries: [CloudBrowserEntry] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var showingConfigCenter: Bool = false

    private struct MountTarget: Identifiable, Hashable {
        let id: String
        let title: String
        let subtitle: String
        let baseURL: URL
        let username: String
        let password: String
        let isAlist: Bool
    }

    private var availableMounts: [MountTarget] {
        let cfg = container.store.cloudDriveConfig
        return cfg.mountedDrives.compactMap { drive in
            guard drive.enabled, drive.isConfigured,
                  let url = URL(string: drive.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                return nil
            }
            return MountTarget(
                id: drive.id,
                title: drive.name.isEmpty ? drive.kind.displayName : drive.name,
                subtitle: url.host ?? drive.kind.badgeTitle,
                baseURL: url,
                username: drive.username,
                password: drive.password,
                isAlist: drive.kind == .alist
            )
        }
    }

    private var activeMount: MountTarget? {
        guard availableMounts.indices.contains(selectedMountIndex) else { return availableMounts.first }
        return availableMounts[selectedMountIndex]
    }

    private var currentPath: String {
        breadcrumbs.last ?? "/"
    }

    var body: some View {
        ZStack {
            ObsidianBackdrop(accentIntensity: 0.78)

            if availableMounts.isEmpty {
                emptyMountsPlaceholder
            } else {
                VStack(spacing: 0) {
                    mountSelectorBar
                    breadcrumbBar

                    if isLoading && entries.isEmpty {
                        Spacer()
                        KinoBreathingDotsView(color: accentPalette.bright)
                        Spacer()
                    } else if let errorMessage, entries.isEmpty {
                        Spacer()
                        VStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 28))
                                .foregroundStyle(accentPalette.primary)
                            Text(errorMessage)
                                .font(.system(size: 13.5))
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                            Button("重试") {
                                Task { await loadCurrentDirectory() }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accentPalette.primary)
                        }
                        Spacer()
                    } else {
                        ScrollView(showsIndicators: false) {
                            LazyVStack(spacing: 10) {
                                ForEach(entries) { entry in
                                    entryRow(entry)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                            .padding(.bottom, 44)
                        }
                        .refreshable {
                            await Task { @MainActor in
                                await loadCurrentDirectory()
                            }.value
                        }
                    }
                }
            }
        }
        .navigationTitle("网盘文件")
        .navigationBarTitleDisplayMode(.inline)
        .kinoRestoreNavigationPop()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingConfigCenter = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(accentPalette.bright)
                }
            }
        }
        .sheet(isPresented: $showingConfigCenter) {
            ConfigCenterSheet(initialTab: .cloudDrives)
                .environmentObject(container)
                .environment(\.kinoGlassTheme, container.glassTheme)
                .environment(\.kinoAccentPalette, container.accentPalette)
        }
        .task(id: "\(selectedMountIndex)|\(currentPath)") {
            await loadCurrentDirectory()
        }
    }

    private var emptyMountsPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "externaldrive.badge.icloud")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(accentPalette.bright)
            Text("尚未挂载直连网盘目录")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Text("在「配置与网盘」中填写 Alist / OpenList 或 WebDAV 地址后，即可直接浏览文件夹并调用多线程加速器秒播原盘。")
                .font(.system(size: 13.5))
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            KinoCapsulePlayButton(title: "前往配置网盘", systemImage: "gearshape.fill", accentColor: accentPalette.primary) {
                showingConfigCenter = true
            }
        }
    }

    private var mountSelectorBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(availableMounts.enumerated()), id: \.element.id) { idx, mount in
                    Button {
                        KinoHaptics.shared.selection()
                        selectedMountIndex = idx
                        breadcrumbs = ["/"]
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: mount.isAlist ? "server.rack" : "externaldrive.connected.to.line.below")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(mount.title)
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(idx == selectedMountIndex ? .white : KinoTheme.Palette.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .kinoLiquidGlass(
                            tint: idx == selectedMountIndex ? accentPalette.primary : nil,
                            interactive: true,
                            in: Capsule(style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                    if idx > 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                    }
                    Button {
                        KinoHaptics.shared.selection()
                        breadcrumbs = Array(breadcrumbs.prefix(idx + 1))
                    } label: {
                        Text(crumb == "/" ? "根目录" : (crumb as NSString).lastPathComponent)
                            .font(.system(size: 12.5, weight: idx == breadcrumbs.count - 1 ? .semibold : .medium))
                            .foregroundStyle(idx == breadcrumbs.count - 1 ? accentPalette.bright : KinoTheme.Palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
    }

    private func entryRow(_ entry: CloudBrowserEntry) -> some View {
        Button {
            KinoHaptics.shared.tap()
            if entry.isFolder {
                breadcrumbs.append(entry.path)
            } else {
                playCloudEntry(entry)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: entry.isFolder ? "folder.fill" : (CloudFileNaturalSorter.isVideoFileName(entry.name) ? "play.rectangle.fill" : (CloudFileNaturalSorter.isAudioFileName(entry.name) ? "music.note" : "doc.fill")))
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(entry.isFolder ? accentPalette.bright : (CloudFileNaturalSorter.isVideoFileName(entry.name) ? Color(hex: 0x38BDF8) : (CloudFileNaturalSorter.isAudioFileName(entry.name) ? Color(red: 0.98, green: 0.18, blue: 0.28) : KinoTheme.Palette.textSecondary)))
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if !entry.formattedSize.isEmpty {
                        Text(entry.formattedSize)
                            .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: entry.isFolder ? "chevron.right" : "play.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
            }
            .padding(12)
            .kinoLiquidGlass(interactive: true, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
    }

    private func loadCurrentDirectory() async {
        guard let mount = activeMount else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            if mount.isAlist {
                entries = try await fetchAlistDirectory(mount: mount, path: currentPath)
            } else {
                entries = try await fetchWebDAVDirectory(mount: mount, path: currentPath)
            }
        } catch {
            errorMessage = error.localizedDescription
            entries = []
        }
    }

    private func fetchAlistDirectory(mount: MountTarget, path: String) async throws -> [CloudBrowserEntry] {
        guard let listURL = URL(string: "/api/fs/list", relativeTo: mount.baseURL) else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: listURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["path": path, "password": mount.password, "page": 1, "per_page": 100, "refresh": false]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, _) = try await URLSession.shared.data(for: req)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let content = d["content"] as? [[String: Any]] else {
            return []
        }

        let mapped: [CloudBrowserEntry] = content.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            let isDir = (item["is_dir"] as? Bool) ?? false
            let size = (item["size"] as? NSNumber)?.int64Value ?? 0
            let fullPath = path.hasSuffix("/") ? "\(path)\(name)" : "\(path)/\(name)"
            let rawURLStr = item["raw_url"] as? String
            let directURL = rawURLStr.flatMap(URL.init(string:))
                ?? URL(string: "/d\(fullPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fullPath)", relativeTo: mount.baseURL)
            return CloudBrowserEntry(
                id: fullPath,
                name: name,
                isFolder: isDir,
                sizeBytes: size,
                path: fullPath,
                directURL: directURL,
                headers: [:]
            )
        }

        return sortEntries(mapped)
    }

    private func fetchWebDAVDirectory(mount: MountTarget, path: String) async throws -> [CloudBrowserEntry] {
        let encodedPath = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let baseStr = mount.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let targetURL = URL(string: baseStr + (encodedPath.hasPrefix("/") ? encodedPath : "/\(encodedPath)")) else {
            throw URLError(.badURL)
        }

        var req = URLRequest(url: targetURL)
        req.httpMethod = "PROPFIND"
        req.timeoutInterval = 15
        req.setValue("1", forHTTPHeaderField: "Depth")
        var headers: [String: String] = [:]
        if !mount.username.isEmpty {
            let token = Data("\(mount.username):\(mount.password)".utf8).base64EncodedString()
            req.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
            headers["Authorization"] = "Basic \(token)"
        }

        let (data, _) = try await URLSession.shared.data(for: req)
        let xml = String(data: data, encoding: .utf8) ?? ""
        let hrefRegex = try NSRegularExpression(pattern: #"<(?:[a-zA-Z0-9_-]+:)?href>([^<]+)</(?:[a-zA-Z0-9_-]+:)?href>"#)
        let matches = hrefRegex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml))

        var result: [CloudBrowserEntry] = []
        for match in matches.dropFirst() {
            guard let range = Range(match.range(at: 1), in: xml) else { continue }
            let rawHref = String(xml[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            let decoded = rawHref.removingPercentEncoding ?? rawHref
            let isFolder = decoded.hasSuffix("/")
            let trimmed = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let name = (trimmed as NSString).lastPathComponent
            if name.isEmpty { continue }
            let resolvedURL = URL(string: rawHref, relativeTo: targetURL)
            result.append(CloudBrowserEntry(
                id: decoded,
                name: name,
                isFolder: isFolder,
                sizeBytes: 0,
                path: decoded.hasPrefix("/") ? decoded : "/\(decoded)",
                directURL: resolvedURL,
                headers: headers
            ))
        }
        return sortEntries(result)
    }

    private func sortEntries(_ items: [CloudBrowserEntry]) -> [CloudBrowserEntry] {
        items.sorted { lhs, rhs in
            if lhs.isFolder != rhs.isFolder { return lhs.isFolder }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private func playCloudEntry(_ entry: CloudBrowserEntry) {
        guard let url = entry.directURL else { return }
        if CloudFileNaturalSorter.isAudioFileName(entry.name) {
            let audioSiblings = entries.filter { !$0.isFolder && CloudFileNaturalSorter.isAudioFileName($0.name) }
            let tracks: [MusicTrack] = audioSiblings.compactMap { item in
                guard let itemURL = item.directURL else { return nil }
                let cleanTitle = (item.name as NSString).deletingPathExtension
                let ext = (item.name as NSString).pathExtension.uppercased()
                return MusicTrack(
                    sourceKind: .cloudDrive,
                    sourceID: item.id,
                    title: cleanTitle.isEmpty ? item.name : cleanTitle,
                    artists: [activeMount?.title ?? "网盘音乐"],
                    streamURL: itemURL.absoluteString,
                    streamHeaders: item.headers,
                    qualityTag: ext.isEmpty ? "直连" : ext
                )
            }
            let startIdx = audioSiblings.firstIndex(where: { $0.id == entry.id }) ?? 0
            if !tracks.isEmpty {
                container.musicCoordinator.play(tracks: tracks, startingAt: startIdx)
                container.enterMusicMode()
            }
            return
        }
        let videoSiblings = entries.filter { !$0.isFolder && CloudFileNaturalSorter.isVideoFileName($0.name) }
        let episodes = videoSiblings.compactMap { item -> PlaybackEpisode? in
            guard let itemURL = item.directURL else { return nil }
            return PlaybackEpisode(id: item.id, title: item.name, url: itemURL, headers: item.headers)
        }
        let currentIdx = episodes.firstIndex(where: { $0.id == entry.id }) ?? 0

        let req = PlaybackMediaRequest(
            id: "cloud-\(entry.id)",
            title: entry.name,
            subtitle: activeMount?.title ?? "网盘直连",
            url: url,
            headers: entry.headers,
            isLive: false,
            startTime: 0,
            preferredEngine: .auto,
            episodes: episodes.isEmpty ? [PlaybackEpisode(id: entry.id, title: entry.name, url: url, headers: entry.headers)] : episodes,
            currentEpisodeIndex: currentIdx
        )
        container.presentPlayer(request: req)
    }
}
