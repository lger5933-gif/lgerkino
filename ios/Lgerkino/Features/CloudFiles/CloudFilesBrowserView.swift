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

final class DAVDirectoryParser: NSObject, XMLParserDelegate {
    private var href = ""
    private var text = ""
    private var size: Int64 = 0
    private var collection = false
    private var rows: [(String, Bool, Int64)] = []

    func parse(_ data: Data, parent: URL, relativePath: String, headers: [String: String]) throws -> [CloudBrowserEntry] {
        rows.removeAll()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        guard parser.parse() else { throw URLError(.cannotParseResponse) }
        let directory = parent.hasDirectoryPath ? parent : parent.appendingPathComponent("", isDirectory: true)
        let path = directory.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var seen = Set<String>()
        return rows.compactMap { raw, folder, size in
            guard !raw.isEmpty, let url = URL(string: raw, relativeTo: directory)?.absoluteURL.standardized,
                  url.scheme == parent.scheme, url.host == parent.host, url.port == parent.port,
                  url.deletingLastPathComponent().path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == path,
                  !url.lastPathComponent.isEmpty, url.path != parent.path,
                  seen.insert(url.path).inserted else { return nil }
            let name = url.lastPathComponent
            let child = (relativePath as NSString).appendingPathComponent(name)
            return CloudBrowserEntry(id: child, name: name, isFolder: folder || url.hasDirectoryPath,
                                     sizeBytes: size, path: child, directURL: url, headers: headers)
        }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        text = ""
        if elementName == "response" { href = ""; size = 0; collection = false }
        if elementName == "collection" { collection = true }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if elementName == "href" && href.isEmpty { href = value }
        if elementName == "getcontentlength" { size = Int64(value) ?? 0 }
        if elementName == "response" { rows.append((href, collection, size)) }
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
    @State private var directoryRequest = UUID()
    @State private var selectedSubtitle: CloudBrowserEntry?
    @State private var fileMessage: String?
    @State private var subtitleTask: Task<Void, Never>?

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
                    if let selectedSubtitle {
                        Button {
                            subtitleTask?.cancel()
                            self.selectedSubtitle = nil
                        } label: {
                            Label("待加载字幕 · " + selectedSubtitle.name + "  ×", systemImage: "captions.bubble")
                                .font(.footnote).lineLimit(1).padding(.vertical, 8)
                        }.tint(accentPalette.bright)
                    }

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
                                if entries.isEmpty && !isLoading {
                                    Label("此目录为空", systemImage: "folder").padding(.top, 48)
                                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                                }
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
        .alert("网盘文件", isPresented: Binding(get: { fileMessage != nil }, set: { if !$0 { fileMessage = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(fileMessage ?? "") }
        .onDisappear { subtitleTask?.cancel() }
        .task(id: "\(activeMount?.id ?? "")|\(currentPath)") {
            entries = []
            selectedSubtitle = nil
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
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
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
                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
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
            } else if CloudFileNaturalSorter.isSubtitleFileName(entry.name) {
                subtitleTask?.cancel()
                selectedSubtitle = selectedSubtitle?.id == entry.id ? nil : entry
            } else if CloudFileNaturalSorter.isAudioFileName(entry.name) || CloudFileNaturalSorter.isVideoFileName(entry.name) {
                playCloudEntry(entry)
            } else {
                fileMessage = "此文件不能直接播放。请选择音视频，或先点选字幕再打开视频。"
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
        let token = UUID()
        directoryRequest = token
        subtitleTask?.cancel()
        guard let mount = activeMount else { isLoading = false; return }
        let path = currentPath
        isLoading = true
        errorMessage = nil
        defer { if directoryRequest == token { isLoading = false } }
        do {
            let result: [CloudBrowserEntry]
            if mount.isAlist { result = try await fetchAlistDirectory(mount: mount, path: path) }
            else { result = try await fetchWebDAVDirectory(mount: mount, path: path) }
            guard !Task.isCancelled, token == directoryRequest, mount == activeMount, path == currentPath else { return }
            entries = result
        } catch {
            guard !Task.isCancelled, token == directoryRequest else { return }
            if entries.isEmpty { errorMessage = error.localizedDescription }
            else { fileMessage = "刷新失败，保留原列表。\(error.localizedDescription)" }
        }
    }

    private func fetchAlistDirectory(mount: MountTarget, path: String) async throws -> [CloudBrowserEntry] {
        let listURL = mount.baseURL.appendingPathComponent("api/fs/list")
        var req = URLRequest(url: listURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var content: [[String: Any]] = []
        var seen = Set<String>()
        var page = 1
        while true {
            try Task.checkCancellation()
            let body: [String: Any] = ["path": path, "password": mount.password, "page": page, "per_page": 100, "refresh": false]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await URLSession.shared.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = root["data"] as? [String: Any] else { throw URLError(.badServerResponse) }
            let batch = result["content"] as? [[String: Any]] ?? []
            let fresh = batch.filter { item in
                guard let name = item["name"] as? String else { return false }
                return seen.insert(name).inserted
            }
            content.append(contentsOf: fresh)
            if fresh.isEmpty { break }
            if let total = result["total"] as? Int {
                if content.count >= total { break }
            } else if batch.count < 100 { break }
            page += 1
        }

        let mapped: [CloudBrowserEntry] = content.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            let isDir = (item["is_dir"] as? Bool) ?? false
            let size = (item["size"] as? NSNumber)?.int64Value ?? 0
            let fullPath = path.hasSuffix("/") ? "\(path)\(name)" : "\(path)/\(name)"
            var components = URLComponents(url: mount.baseURL, resolvingAgainstBaseURL: true)
            let prefix = mount.baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            components?.path = (prefix.isEmpty ? "" : "/" + prefix) + "/d" + fullPath
            if let sign = item["sign"] as? String, !sign.isEmpty {
                components?.queryItems = [URLQueryItem(name: "sign", value: sign)]
            }
            let raw = (item["raw_url"] as? String).flatMap { URL(string: $0) }
            let directURL = raw?.host == nil ? components?.url : raw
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

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let result = try DAVDirectoryParser().parse(data, parent: targetURL, relativePath: path, headers: headers)
        return sortEntries(result)
    }

    private func sortEntries(_ items: [CloudBrowserEntry]) -> [CloudBrowserEntry] {
        items.sorted { lhs, rhs in
            if lhs.isFolder != rhs.isFolder { return lhs.isFolder }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private func playCloudEntry(_ entry: CloudBrowserEntry) {
        guard let url = entry.directURL else { fileMessage = "文件链接无效，请刷新目录。"; return }
        subtitleTask?.cancel()
        let mountID = activeMount?.id ?? ""
        if CloudFileNaturalSorter.isAudioFileName(entry.name) {
            let audioSiblings = entries.filter { !$0.isFolder && $0.directURL != nil && CloudFileNaturalSorter.isAudioFileName($0.name) }
            let tracks: [MusicTrack] = audioSiblings.compactMap { item in
                guard let itemURL = item.directURL else { return nil }
                let cleanTitle = (item.name as NSString).deletingPathExtension
                let ext = (item.name as NSString).pathExtension.uppercased()
                return MusicTrack(
                    sourceKind: .cloudDrive,
                    sourceID: mountID + "|" + item.id,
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
            return PlaybackEpisode(id: "\(mountID)|\(item.id)", title: item.name, url: itemURL, headers: item.headers)
        }
        let currentIdx = episodes.firstIndex(where: { $0.id == "\(mountID)|\(entry.id)" }) ?? 0

        let req = PlaybackMediaRequest(
            id: "cloud-\(mountID)|\(entry.id)",
            title: entry.name,
            subtitle: activeMount?.title ?? "网盘直连",
            url: url,
            headers: entry.headers,
            isLive: false,
            startTime: 0,
            preferredEngine: .auto,
            episodes: episodes.isEmpty ? [PlaybackEpisode(id: "\(mountID)|\(entry.id)", title: entry.name, url: url, headers: entry.headers)] : episodes,
            currentEpisodeIndex: currentIdx
        )
        guard let subtitle = selectedSubtitle, let subtitleURL = subtitle.directURL else {
            container.presentPlayer(request: req)
            return
        }
        subtitleTask = Task { @MainActor in
            do {
                var request = URLRequest(url: subtitleURL, timeoutInterval: 15)
                for (key, value) in subtitle.headers { request.setValue(value, forHTTPHeaderField: key) }
                let (data, response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled else { return }
                try OfflineValidation.check(response, bytes: Int64(data.count))
                let keys = SubtitleQueryBuilder.keys(for: req)
                try ExternalSubtitleManager.shared.loadFromData(data, trackName: subtitle.name, source: .remote,
                                                               mediaKey: keys.media, showKey: keys.show)
                selectedSubtitle = nil
                container.presentPlayer(request: req)
            } catch {
                guard !Task.isCancelled else { return }
                fileMessage = "字幕加载失败，取消选中后可单独播放视频。\(error.localizedDescription)"
            }
        }
    }
}
