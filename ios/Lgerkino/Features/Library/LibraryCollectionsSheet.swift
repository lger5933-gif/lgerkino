import SwiftUI

// MARK: - Watch History Sheet

struct WatchHistorySheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    @Environment(\.kinoAccentPalette) private var accent
    @Environment(\.kinoGlassTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchText: String = ""
    @State private var navPath: [VodItem] = []
    @State private var confirmingClearAll: Bool = false

    private var filteredHistory: [WatchHistoryItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let items = container.store.history
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.vodName.lowercased().contains(q)
                || $0.siteName.lowercased().contains(q)
                || $0.episodeName.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                EditorialPalette.canvas(for: theme).ignoresSafeArea()
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 12) {
                        if container.store.history.isEmpty {
                            KinoEmptyState(systemImage: "clock.arrow.circlepath", title: "暂无观影历史",
                                           subtitle: "播放影片后，可以在这里找回进度。")
                        } else {
                            searchBar
                            let results = filteredHistory
                            if results.isEmpty {
                                KinoEmptyState(systemImage: "magnifyingglass", title: "没有找到匹配的记录",
                                               subtitle: "可以按片名、站点或剧集搜索。", actionTitle: "清空搜索") {
                                    searchText = ""
                                }
                            }
                            ForEach(results) { item in historyRow(item) }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("观影历史 (\(container.store.history.count))")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: VodItem.self) { vod in
                VodDetailView(item: vod)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                if !container.store.history.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("清空", role: .destructive) {
                            confirmingClearAll = true
                        }
                        .foregroundStyle(KinoTheme.Palette.liveRed)
                    }
                }
            }
            .alert("确认清空所有观影历史？", isPresented: $confirmingClearAll) {
                Button("清空", role: .destructive) {
                    container.store.clearHistory()
                    KinoHaptics.shared.warning()
                }
                Button("取消", role: .cancel) {}
            }
        }
        .kinoThemedColorScheme()
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(KinoTheme.Palette.textSecondary)
            TextField("片名、站点或剧集", text: $searchText)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("清空搜索")
            }
        }
        .frame(minHeight: 48)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.75)
    }

    private func historyRow(_ item: WatchHistoryItem) -> some View {
        HStack(spacing: 4) {
            Button {
                KinoHaptics.shared.tap()
                navPath.append(item.asVodItem)
            } label: {
                HStack(spacing: 12) {
                    KinoPosterImage(urlString: item.vodPic, cornerRadius: 8, maxPixelSize: 180, fallbackTitle: item.vodName)
                        .frame(width: 58, height: 86)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.vodName)
                            .font(.headline)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                            .lineLimit(2)
                        Text([item.episodeName, item.siteName, item.routeName].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .lineLimit(1)
                        if item.duration > 0 {
                            ProgressView(value: item.progressFraction)
                                .tint(accent.bright)
                                .accessibilityLabel("观看进度")
                            ViewThatFits(in: .horizontal) {
                                Text("\(PlayerTimeFormatter.format(item.position)) / \(PlayerTimeFormatter.format(item.duration))")
                                Text(PlayerTimeFormatter.format(item.position))
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                        } else {
                            Text(EditorialMetadataHygiene.formatResumeMono(position: item.position))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(accent.bright)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(KinoPressButtonStyle(scale: 0.985, triggerHaptic: false))

            Button {
                KinoHaptics.shared.soft()
                withAnimation(reduceMotion ? nil : KinoTheme.Motion.control) {
                    container.store.removeHistory(id: item.id)
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.body)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
            .accessibilityLabel("移除《\(item.vodName)》的观看记录")
        }
        .padding(.vertical, 10)
        .padding(.leading, 10)
        .padding(.trailing, 2)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.74)
    }
}

// MARK: - Favorites Sheet

struct FavoritesSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var navPath: [VodItem] = []

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 176), spacing: 12, alignment: .top)]

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.72)

                ScrollView(showsIndicators: false) {
                    if container.store.favorites.isEmpty {
                        KinoEmptyState(systemImage: "star", title: "还没有收藏影片",
                                       subtitle: "在影片详情页轻点「收藏」，就能在这里快速打开。")
                    } else {
                        LazyVGrid(columns: columns, spacing: 20) {
                            ForEach(container.store.favorites) { fav in
                                Button {
                                    KinoHaptics.shared.tap()
                                    navPath.append(fav.asVodItem)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
                                            .overlay {
                                                KinoPosterImage(urlString: fav.vodPic, cornerRadius: KinoTheme.Radius.small,
                                                                maxPixelSize: 480, fallbackTitle: fav.vodName)
                                            }
                                        KinoPosterTitle(title: fav.vodName, ink: KinoTheme.Palette.textPrimary)
                                        Text(fav.siteName)
                                            .font(.caption)
                                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                                            .lineLimit(1)
                                    }
                                    .multilineTextAlignment(.leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                                .overlay(alignment: .topTrailing) {
                                    Button {
                                        KinoHaptics.shared.soft()
                                        withAnimation(reduceMotion ? nil : KinoTheme.Motion.control) {
                                            container.store.removeFavorite(id: fav.id)
                                        }
                                    } label: {
                                        Image(systemName: "star.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .frame(width: 30, height: 30)
                                            .background(.black.opacity(0.62), in: Circle())
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
                                    .accessibilityLabel("取消收藏《\(fav.vodName)》")
                                }
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("收藏片单 (\(container.store.favorites.count))")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: VodItem.self) { vod in
                VodDetailView(item: vod)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
        }
        .kinoThemedColorScheme()
    }
}

// MARK: - Danmu Servers & Block Words Configuration Sheet

struct DanmuConfigSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    @State private var settings: DanmuSettings = .default
    @State private var newServerName: String = ""
    @State private var newServerURL: String = ""
    @State private var newBlockWord: String = ""
    @State private var ddpAppId: String = ""
    @State private var ddpAppSecret: String = ""
    @State private var ddpHasSavedSecret: Bool = false
    @State private var ddpStatus: String?

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.72)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        // Servers Section
                        VStack(alignment: .leading, spacing: 10) {
                            KinoSectionHeader("弹幕接口源", badge: "\(settings.servers.count) 源")

                            VStack(spacing: 8) {
                                ForEach(Array(settings.servers.enumerated()), id: \.element.id) { idx, srv in
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(srv.name)
                                                .font(KinoTheme.Typography.cardTitle)
                                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                            Text(srv.url)
                                                .font(KinoTheme.Typography.meta)
                                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Toggle("", isOn: Binding(
                                            get: { settings.servers[idx].enabled },
                                            set: { val in
                                                settings.servers[idx].enabled = val
                                                save()
                                            }
                                        ))
                                        .labelsHidden()
                                        .tint(KinoTheme.Palette.amber)

                                        Button(role: .destructive) {
                                            settings.servers.remove(at: idx)
                                            save()
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 13))
                                                .foregroundStyle(KinoTheme.Palette.liveRed.opacity(0.85))
                                        }
                                    }
                                    .padding(12)
                                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.74)
                                }
                            }

                            VStack(spacing: 8) {
                                TextField("弹幕源名称（如：我的 danmu_api）", text: $newServerName)
                                    .font(KinoTheme.Typography.body)
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                    .padding(10)
                                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)
                                TextField("接口地址（如：https://xxx.vercel.app/你的TOKEN 或 http://192.168.1.7:9321/你的TOKEN）", text: $newServerURL)
                                    .font(KinoTheme.Typography.body)
                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .padding(10)
                                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)
                                KinoAmberButton("添加弹幕接口", icon: "plus") {
                                    let url = newServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !url.isEmpty else { return }
                                    let name = newServerName.trimmingCharacters(in: .whitespacesAndNewlines)
                                    settings.servers.append(
                                        DanmuServerConfig(
                                            id: "danmu-\(Int(Date().timeIntervalSince1970 * 1000))",
                                            name: name.isEmpty ? "自定义弹幕源" : name,
                                            url: DandanplayAuth.normalizeBaseURL(url),
                                            enabled: true
                                        )
                                    )
                                    newServerName = ""
                                    newServerURL = ""
                                    save()
                                    KinoHaptics.shared.success()
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .padding(14)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.68)
                        }

                        dandanplayCredentialSection

                        // Block Words Section
                        VStack(alignment: .leading, spacing: 10) {
                            KinoSectionHeader("屏蔽词与正则过滤", badge: "\(settings.blockWords.count) 条")

                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    TextField("输入关键词或 /正则表达式/", text: $newBlockWord)
                                        .font(KinoTheme.Typography.body)
                                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                                        .autocorrectionDisabled()
                                        .textInputAutocapitalization(.never)
                                        .padding(10)
                                        .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)
                                    KinoAmberButton("添加") {
                                        let word = newBlockWord.trimmingCharacters(in: .whitespacesAndNewlines)
                                        guard !word.isEmpty, !settings.blockWords.contains(word) else { return }
                                        settings.blockWords.append(word)
                                        newBlockWord = ""
                                        save()
                                        KinoHaptics.shared.tap()
                                    }
                                }

                                if !settings.blockWords.isEmpty {
                                    VStack(spacing: 6) {
                                        ForEach(settings.blockWords, id: \.self) { word in
                                            HStack {
                                                Text(word)
                                                    .font(KinoTheme.Typography.meta)
                                                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                                                Spacer()
                                                Button {
                                                    settings.blockWords.removeAll { $0 == word }
                                                    save()
                                                } label: {
                                                    Image(systemName: "xmark.circle.fill")
                                                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                                                }
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        }
                                    }
                                }
                            }
                            .padding(14)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.72)
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("弹幕源与屏蔽词")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
        }
        .kinoThemedColorScheme()
        .onAppear {
            settings = container.store.danmuSettings
            loadDandanplayCredentials()
        }
    }

    private func save() {
        container.store.updateDanmuSettings(settings)
    }

    // MARK: Dandanplay Open Platform Credentials (Keychain only, never written to backup JSON)

    private var dandanplayCredentialSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            KinoSectionHeader("弹弹play 开放平台凭证", badge: ddpHasSavedSecret ? "已配置" : "未配置")

            VStack(alignment: .leading, spacing: 8) {
                Text("官方接口 api.dandanplay.net 现在要求每个请求携带 AppId 签名，否则返回 403、弹幕全部为空。请在弹弹play 开发者中心（doc.dandanplay.com/open）申请 AppId / AppSecret 后填入。凭证仅保存在本机 Keychain，不会写入备份或同步文件；自建 danmu_api 源无需填写。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                TextField("AppId", text: $ddpAppId)
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(10)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)

                SecureField(ddpHasSavedSecret ? "AppSecret（已保存，留空则保持不变）" : "AppSecret", text: $ddpAppSecret)
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(10)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)

                if let ddpStatus {
                    Text(ddpStatus)
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    KinoAmberButton("保存凭证", icon: "key.fill") {
                        saveDandanplayCredentials()
                    }
                    .frame(maxWidth: .infinity)

                    if ddpHasSavedSecret {
                        Button(role: .destructive) {
                            clearDandanplayCredentials()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 14))
                                .foregroundStyle(KinoTheme.Palette.liveRed.opacity(0.85))
                                .frame(width: 40, height: 40)
                        }
                    }
                }
            }
            .padding(14)
            .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.68)
        }
    }

    private func loadDandanplayCredentials() {
        let stored = DandanplayAuth.storedKeychainCredentials()
        ddpAppId = stored.appId
        ddpAppSecret = ""
        ddpHasSavedSecret = !stored.appSecret.isEmpty
    }

    private func saveDandanplayCredentials() {
        let appId = ddpAppId.trimmingCharacters(in: .whitespacesAndNewlines)
        let typedSecret = ddpAppSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = typedSecret.isEmpty ? DandanplayAuth.storedKeychainCredentials().appSecret : typedSecret
        guard !appId.isEmpty, !secret.isEmpty else {
            ddpStatus = "AppId 和 AppSecret 都需要填写"
            return
        }
        do {
            try DandanplayAuth.saveCredentials(appId: appId, appSecret: secret)
            loadDandanplayCredentials()
            ddpStatus = "已安全保存到 Keychain，重新打开播放页即可加载弹幕"
            KinoHaptics.shared.success()
        } catch {
            ddpStatus = "保存失败：\(error.localizedDescription)"
        }
    }

    private func clearDandanplayCredentials() {
        do {
            try DandanplayAuth.clearCredentials()
            loadDandanplayCredentials()
            ddpStatus = "已清除弹弹play 凭证"
        } catch {
            ddpStatus = "清除失败：\(error.localizedDescription)"
        }
    }
}

private func emptyView(icon: String, title: String, detail: String) -> some View {
    VStack(spacing: 12) {
        Image(systemName: icon)
            .font(.system(size: 36, weight: .light))
            .foregroundStyle(KinoTheme.Palette.amber.opacity(0.8))
        Text(title)
            .font(KinoTheme.Typography.sectionTitle)
            .foregroundStyle(KinoTheme.Palette.textPrimary)
        Text(detail)
            .font(KinoTheme.Typography.body)
            .foregroundStyle(KinoTheme.Palette.textSecondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
    }
}
