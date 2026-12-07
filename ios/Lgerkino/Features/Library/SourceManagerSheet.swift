import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// Full standalone mobile VOD Subscription & Site Manager supporting:
/// - TVBox single-repo / multi-repo (多仓) / encrypted (`**` Base64 & AES-CBC) configs
/// - Direct MacCMS / 苹果CMS JSON & XML APIs
/// - MoonTV / LibreTV `api_site` JSON & plain-text batch (`名称,URL`) lists
/// - Cloud T4 HTTP & on-device JavaScriptCore JS spiders
/// - Optional remote CatVod server + one-tap cleanup for legacy desktop `127.0.0.1` entries
/// - Concurrent site health check (测活/测速) & one-tap hide dead sites
struct SourceManagerSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    @State private var showingAddForm: Bool = false
    @State private var editingSubscription: SubscriptionItem?
    @State private var showingConfigCenter: Bool = false
    @State private var configCenterInitialTab: ConfigCenterSheet.ConfigTab = .cloudDrives
    @State private var showingFileImporter: Bool = false

    @State private var pendingMultiRepo: PendingMultiRepoContext?
    @State private var refreshingSubIds: Set<String> = []
    @State private var probingSubIds: Set<String> = []
    @State private var healthBySiteId: [String: SiteHealthCheckResult] = [:]

    @State private var bannerMessage: String?
    @State private var bannerIsError: Bool = false
    @State private var expandedSubId: String?
    @State private var catPawWebsiteTarget: CatPawSubWebsiteTarget?

    private struct CatPawSubWebsiteTarget: Identifiable {
        let id = UUID()
        let title: String
        let bundleURL: URL
    }

    private struct PendingMultiRepoContext: Identifiable {
        let id = UUID()
        let parentSubscription: SubscriptionItem
        let entries: [MultiRepoEntry]
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.72)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        if let bannerMessage {
                            statusBanner(message: bannerMessage, isError: bannerIsError)
                        }

                        if !container.store.localLoopbackCatVodSubscriptions.isEmpty {
                            legacyLoopbackCleanupCard
                        }

                        summaryHeaderCard

                        if container.store.subscriptions.isEmpty {
                            emptySubscriptionsCard
                        } else {
                            subscriptionsList
                        }

                        maintenanceCard
                    }
                    .padding(18)
                }
            }
            .navigationTitle("点播订阅与站点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        KinoHaptics.shared.tap()
                        editingSubscription = nil
                        showingAddForm = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                }
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.json, .plainText],
                allowsMultipleSelection: false
            ) { result in
                handleImportedSourceFile(result)
            }
            .sheet(isPresented: $showingAddForm) {
                SubscriptionEditorSheet(
                    existing: editingSubscription,
                    onSaveURL: { saved in
                        container.store.upsertSubscription(saved)
                        Task { await refreshOne(saved) }
                    },
                    onSaveBatchText: { title, rawText in
                        do {
                            let res = try container.store.importInlineSubscription(name: title, rawText: rawText)
                            KinoHaptics.shared.success()
                            withAnimation {
                                bannerIsError = false
                                bannerMessage = "已成功导入「\(title.isEmpty ? "自定义直连片源" : title)」：\(res.sites.count) 个站点\(res.liveSources.isEmpty ? "" : "、\(res.liveSources.count) 个直播源")"
                            }
                        } catch {
                            KinoHaptics.shared.error()
                            withAnimation {
                                bannerIsError = true
                                bannerMessage = error.localizedDescription
                            }
                        }
                    }
                )
                .environmentObject(container)
            }
            .sheet(item: $pendingMultiRepo) { ctx in
                MultiRepoPickerSheet(
                    parentName: ctx.parentSubscription.name,
                    entries: ctx.entries
                ) { selectedEntry in
                    var nextSub = ctx.parentSubscription
                    nextSub.name = selectedEntry.name
                    nextSub.url = selectedEntry.url
                    nextSub.type = .tvbox
                    nextSub.lastError = nil
                    container.store.upsertSubscription(nextSub)
                    Task { await refreshOne(nextSub) }
                }
            }
            .sheet(isPresented: $showingConfigCenter) {
                ConfigCenterSheet(initialTab: configCenterInitialTab)
                    .environmentObject(container)
            }
            #if canImport(WebKit) && canImport(UIKit)
            .sheet(item: $catPawWebsiteTarget) { target in
                CatPawConfigWebSheet(
                    title: "\(target.title) · 配置中心",
                    bundleURL: target.bundleURL
                )
            }
            #endif
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Cards

    private func statusBanner(message: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? KinoTheme.Palette.amber : KinoTheme.Palette.onlineGreen)
            Text(message)
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                withAnimation(KinoTheme.Motion.standard) { bannerMessage = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
            }
        }
        .padding(12)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.85, highlighted: isError)
    }

    private var legacyLoopbackCleanupCard: some View {
        let count = container.store.localLoopbackCatVodSubscriptions.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "trash.slash.circle.fill")
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                Text("检测到 \(count) 个旧版电脑端 127.0.0.1 订阅")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
            }

            Text("此类订阅依赖电脑本地运行的 127.0.0.1 服务。现已完全脱离电脑，建议一键清理并改用下方移动端直连订阅，或在「配置中心」直接挂载网盘。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                KinoAmberButton("一键清理失效源", icon: "trash") {
                    let removed = container.store.removeAllLoopbackCatVodSubscriptions()
                    KinoHaptics.shared.success()
                    withAnimation {
                        bannerIsError = false
                        bannerMessage = "已清理 \(removed) 个旧版电脑端 127.0.0.1 订阅，并记录同步删除标记"
                    }
                }

                KinoGlassButton("去配置中心", icon: "externaldrive.badge.checkmark") {
                    configCenterInitialTab = .cloudDrives
                    showingConfigCenter = true
                }
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.84, highlighted: true)
    }

    private var summaryHeaderCard: some View {
        let visibleSites = container.store.mergedSites(includeHidden: false)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                KinoTelemetryBadge("本地直连 · 脱离电脑", tone: .amber, showDot: true)
                Spacer()
                KinoTelemetryBadge("\(visibleSites.count) 站点可用", tone: visibleSites.isEmpty ? .neutral : .online)
            }

            Text("支持 TVBox 单仓/多仓/加密源、网盘影视站（玩偶/木偶/蜡笔等）、Alist/WebDAV、MoonTV JSON、苹果CMS、AppYS、T4 与 JS 源；可直接在「配置中心」网页一键登录网盘或开启局域网网页推送。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                KinoAmberButton("添加 / 粘贴片源", icon: "plus") {
                    editingSubscription = nil
                    showingAddForm = true
                }
                KinoGlassButton("导入文件", icon: "doc.badge.plus") {
                    showingFileImporter = true
                }
                if !container.store.subscriptions.isEmpty {
                    KinoGlassButton("刷新", icon: "arrow.clockwise") {
                        Task { await refreshAll() }
                    }
                }
            }

            HStack(spacing: 10) {
                KinoGlassButton("网盘配置中心", icon: "externaldrive.badge.checkmark") {
                    configCenterInitialTab = .cloudDrives
                    showingConfigCenter = true
                }
                KinoGlassButton("扫码网页推送", icon: "qrcode") {
                    configCenterInitialTab = .lanWebConfig
                    showingConfigCenter = true
                }
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)
    }

    private var subscriptionsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader("已配置订阅", badge: "\(container.store.subscriptions.count)")

            ForEach(container.store.subscriptions) { sub in
                subscriptionCard(sub)
            }
        }
    }

    private func subscriptionCard(_ sub: SubscriptionItem) -> some View {
        let isRefreshing = refreshingSubIds.contains(sub.id)
        let isProbing = probingSubIds.contains(sub.id)
        let sites = container.store.document.cachedSites[sub.id] ?? []
        let isExpanded = expandedSubId == sub.id
        let isInline = sub.url.lowercased().hasPrefix("local://")
        let isCatPaw = CatPawBundleHelper.isCatPawSubscriptionURL(sub.url)
        let isActiveSub = container.activeSite?.subscriptionId == sub.id
        let deadSitesCount = sites.filter { site in
            if let h = healthBySiteId[site.id] { return !h.ok }
            return false
        }.count

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(sub.name)
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        KinoTelemetryBadge(
                            isInline ? "本地批量" : (isCatPaw ? "猫源引擎" : (sub.type == .catvod ? "CATVOD" : "直连源")),
                            tone: (isCatPaw || sub.type == .catvod) ? .amber : .online
                        )
                        if isActiveSub {
                            KinoTelemetryBadge("当前使用", tone: .online, showDot: true)
                        }
                    }

                    Text(isInline ? "本机粘贴/文件导入的直连片源（支持手机/平板同步）" : (sub.type == .catvod ? (sub.runtimeUrl ?? sub.url) : sub.url))
                        .font(KinoTheme.Typography.meta)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        Text("\(sites.count) 站点")
                            .font(KinoTheme.Typography.telemetry)
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                        if let ts = sub.lastUpdatedAt {
                            Text("· 更新于 \(formatShortDate(ms: ts))")
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                        }
                    }
                }

                Spacer(minLength: 6)

                Toggle("", isOn: Binding(
                    get: { sub.enabled },
                    set: { enabled in
                        var copy = sub
                        copy.enabled = enabled
                        container.store.upsertSubscription(copy)
                    }
                ))
                .labelsHidden()
                .tint(KinoTheme.Palette.amber)
            }

            if let err = sub.lastError, !err.isEmpty {
                Text(err)
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.amberBright)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(KinoTheme.Palette.amberGlow.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if !sites.isEmpty && !isActiveSub {
                        Button {
                            if container.selectSubscription(sub.id) != nil {
                                dismiss()
                            }
                        } label: {
                            Text("切换使用")
                                .font(KinoTheme.Typography.metaMedium)
                                .foregroundStyle(Color(hex: 0x0B0C10))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(KinoTheme.Palette.amberButtonGradient, in: Capsule(style: .continuous))
                        }
                    }

                    if !isInline {
                        Button {
                            Task { await refreshOne(sub) }
                        } label: {
                            HStack(spacing: 5) {
                                if isRefreshing {
                                    ProgressView().scaleEffect(0.7).tint(KinoTheme.Palette.amber)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                Text(isRefreshing ? "刷新中" : "刷新")
                                    .font(KinoTheme.Typography.metaMedium)
                            }
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(KinoTheme.Palette.amberGlow, in: Capsule(style: .continuous))
                        }
                        .disabled(isRefreshing)

                        if isCatPaw, let bundleURL = URL(string: sub.url.trimmingCharacters(in: .whitespacesAndNewlines)) {
                            Button {
                                KinoHaptics.shared.tap()
                                catPawWebsiteTarget = CatPawSubWebsiteTarget(title: sub.name, bundleURL: bundleURL)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "globe")
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text("配置页面")
                                        .font(KinoTheme.Typography.metaMedium)
                                }
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(KinoTheme.Palette.amberGlow, in: Capsule(style: .continuous))
                            }
                        }

                        Button {
                            editingSubscription = sub
                            showingAddForm = true
                        } label: {
                            Text("编辑")
                                .font(KinoTheme.Typography.metaMedium)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(KinoTheme.Palette.surfaceElevated, in: Capsule(style: .continuous))
                        }
                    }

                    if !sites.isEmpty {
                        Button {
                            Task { await probeSubscription(sub, sites: sites) }
                        } label: {
                            HStack(spacing: 5) {
                                if isProbing {
                                    ProgressView().scaleEffect(0.7).tint(KinoTheme.Palette.onlineGreen)
                                } else {
                                    Image(systemName: "bolt.heart")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                Text(isProbing ? "测活中" : "一键测活")
                                    .font(KinoTheme.Typography.metaMedium)
                            }
                            .foregroundStyle(KinoTheme.Palette.onlineGreen)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(KinoTheme.Palette.onlineGreen.opacity(0.14), in: Capsule(style: .continuous))
                        }
                        .disabled(isProbing)

                        Button {
                            withAnimation(KinoTheme.Motion.standard) {
                                expandedSubId = isExpanded ? nil : sub.id
                            }
                        } label: {
                            Text(isExpanded ? "收起站点" : "管理站点 (\(sites.count))")
                                .font(KinoTheme.Typography.metaMedium)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(KinoTheme.Palette.surfaceElevated, in: Capsule(style: .continuous))
                        }
                    }

                    if deadSitesCount > 0 {
                        Button {
                            hideDeadSites(in: sites)
                        } label: {
                            Text("隐藏 \(deadSitesCount) 个失效站")
                                .font(KinoTheme.Typography.metaMedium)
                                .foregroundStyle(KinoTheme.Palette.amberBright)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(KinoTheme.Palette.amberGlow, in: Capsule(style: .continuous))
                        }
                    }

                    Button(role: .destructive) {
                        KinoHaptics.shared.warning()
                        container.store.removeSubscription(id: sub.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13))
                            .foregroundStyle(KinoTheme.Palette.liveRed.opacity(0.85))
                            .padding(6)
                    }
                }
            }

            // Expanded site visibility toggles + live latency badges
            if isExpanded && !sites.isEmpty {
                VStack(spacing: 6) {
                    ForEach(sites) { site in
                        let pref = container.store.document.sitePreferences[site.id]
                        let isHidden = pref?.hidden ?? site.hidden
                        let health = healthBySiteId[site.id]
                        HStack(spacing: 10) {
                            Button {
                                container.selectSite(site)
                                dismiss()
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(siteIndicatorColor(isHidden: isHidden, health: health))
                                        .frame(width: 6, height: 6)
                                    Text(site.name)
                                        .font(KinoTheme.Typography.metaMedium)
                                        .foregroundStyle(isHidden ? KinoTheme.Palette.textTertiary : KinoTheme.Palette.textPrimary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            if let health {
                                Text(health.ok ? "\(health.latencyMs)ms" : "不可用")
                                    .font(KinoTheme.Typography.micro)
                                    .foregroundStyle(health.ok ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.liveRed)
                            }
                            Button {
                                container.store.setSiteHidden(siteId: site.id, hidden: !isHidden)
                            } label: {
                                Text(isHidden ? "已隐藏" : "显示中")
                                    .font(KinoTheme.Typography.micro)
                                    .foregroundStyle(isHidden ? KinoTheme.Palette.textTertiary : KinoTheme.Palette.amberBright)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(KinoTheme.Palette.surfaceElevated, in: Capsule(style: .continuous))
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(15)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.74)
    }

    private func siteIndicatorColor(isHidden: Bool, health: SiteHealthCheckResult?) -> Color {
        if isHidden { return KinoTheme.Palette.textTertiary.opacity(0.4) }
        if let health {
            return health.ok ? KinoTheme.Palette.onlineGreen : KinoTheme.Palette.liveRed
        }
        return KinoTheme.Palette.onlineGreen
    }

    private var emptySubscriptionsCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles.tv")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(KinoTheme.Palette.amber.opacity(0.85))
            Text("暂无点播订阅源")
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Text("点击上方「添加 / 粘贴片源」，填入任意 TVBox 单仓/多仓链接、苹果CMS 采集站或批量文本即可立即观影，无需电脑。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.68)
    }

    private var maintenanceCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("清理 SWR 站点与海报缓存")
                    .font(KinoTheme.Typography.cardTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Text("释放本地磁盘缓存并重置所有站点熔断状态")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }
            Spacer()
            KinoGlassButton("清理", icon: "sparkles") {
                Task {
                    await container.tvboxClient.clearAllCaches()
                    KinoImageCache.shared.clearCache()
                    KinoHaptics.shared.success()
                    withAnimation {
                        bannerIsError = false
                        bannerMessage = "已清空 SWR 站点缓存、海报图片缓存与站点熔断记录"
                    }
                }
            }
        }
        .padding(15)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.68)
    }

    // MARK: - Actions

    private func refreshOne(_ sub: SubscriptionItem) async {
        refreshingSubIds.insert(sub.id)
        defer { refreshingSubIds.remove(sub.id) }
        do {
            let res = try await container.refreshSubscription(sub)
            if !res.multiRepoEntries.isEmpty && res.sites.isEmpty {
                KinoHaptics.shared.selection()
                pendingMultiRepo = PendingMultiRepoContext(parentSubscription: sub, entries: res.multiRepoEntries)
                withAnimation {
                    bannerIsError = false
                    bannerMessage = "检测到多仓订阅（共 \(res.multiRepoEntries.count) 条线路），请在弹窗中选择一条线路导入"
                }
                return
            }
            KinoHaptics.shared.success()
            let jarNote = res.skippedJarCount > 0 ? "（已自动跳过 \(res.skippedJarCount) 个 Android JAR 站）" : ""
            withAnimation {
                bannerIsError = res.sites.isEmpty
                bannerMessage = res.warning ?? "已刷新「\(sub.name)」：解析到 \(res.sites.count) 个直连站点\(res.liveSources.isEmpty ? "" : "、\(res.liveSources.count) 个直播源")\(jarNote)"
            }
        } catch {
            KinoHaptics.shared.error()
            withAnimation {
                bannerIsError = true
                bannerMessage = error.localizedDescription
            }
        }
    }

    private func refreshAll() async {
        for sub in container.store.subscriptions where sub.enabled && !sub.url.lowercased().hasPrefix("local://") {
            await refreshOne(sub)
        }
    }

    private func probeSubscription(_ sub: SubscriptionItem, sites: [SiteConfig]) async {
        probingSubIds.insert(sub.id)
        defer { probingSubIds.remove(sub.id) }
        let results = await container.tvboxClient.probeSitesHealth(sites: sites, timeout: 5.0)
        for (siteId, r) in results {
            healthBySiteId[siteId] = r
        }
        let okCount = results.values.filter(\.ok).count
        KinoHaptics.shared.success()
        withAnimation {
            expandedSubId = sub.id
            bannerIsError = okCount == 0
            bannerMessage = "「\(sub.name)」测活完成：\(okCount) / \(sites.count) 个站点可直接访问"
        }
    }

    private func hideDeadSites(in sites: [SiteConfig]) {
        var hiddenCount = 0
        for site in sites {
            if let h = healthBySiteId[site.id], !h.ok {
                container.store.setSiteHidden(siteId: site.id, hidden: true)
                hiddenCount += 1
            }
        }
        KinoHaptics.shared.success()
        withAnimation {
            bannerIsError = false
            bannerMessage = "已自动隐藏 \(hiddenCount) 个不可用站点"
        }
    }

    private func handleImportedSourceFile(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let summary = try container.store.importBackupData(data, mergeWithExisting: true)
                KinoHaptics.shared.success()
                withAnimation {
                    bannerIsError = false
                    bannerMessage = "文件导入成功：共 \(summary.subscriptionsCount) 订阅 · \(summary.cachedSitesCount) 站点"
                }
            } catch {
                KinoHaptics.shared.error()
                withAnimation {
                    bannerIsError = true
                    bannerMessage = error.localizedDescription
                }
            }
        case .failure(let error):
            KinoHaptics.shared.error()
            withAnimation {
                bannerIsError = true
                bannerMessage = "读取文件失败：\(error.localizedDescription)"
            }
        }
    }

    private func formatShortDate(ms: Double) -> String {
        let date = Date(timeIntervalSince1970: ms / 1000)
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: date)
    }
}

// MARK: - Multi-Repo Line Picker Sheet (多仓线路选择)

private struct MultiRepoPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let parentName: String
    let entries: [MultiRepoEntry]
    let onSelect: (MultiRepoEntry) -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.74)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("「\(parentName)」是一个多仓索引，共包含 \(entries.count) 条独立线路。点击任意一条即可拉取其中的 iOS 直连片源：")
                            .font(KinoTheme.Typography.meta)
                            .foregroundStyle(KinoTheme.Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                        ForEach(entries) { entry in
                            Button {
                                KinoHaptics.shared.selection()
                                onSelect(entry)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "arrow.triangle.branch")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(KinoTheme.Palette.amberBright)
                                        .frame(width: 32, height: 32)
                                        .background(KinoTheme.Palette.amberGlow, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.name)
                                            .font(KinoTheme.Typography.cardTitle)
                                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                                            .lineLimit(1)
                                        Text(entry.url)
                                            .font(KinoTheme.Typography.micro)
                                            .foregroundStyle(KinoTheme.Palette.textTertiary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    Text("导入")
                                        .font(KinoTheme.Typography.metaMedium)
                                        .foregroundStyle(KinoTheme.Palette.amberBright)
                                }
                                .padding(13)
                                .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.78)
                            }
                            .buttonStyle(KinoPressButtonStyle(scale: 0.98, triggerHaptic: false))
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("选择多仓线路")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Smart Add / Edit Subscription Sheet (URL + Batch Text / JSON)

private struct SubscriptionEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    enum InputMode: String, CaseIterable, Identifiable {
        case url = "订阅链接"
        case batchText = "粘贴文本 / JSON"
        var id: String { rawValue }
    }

    let existing: SubscriptionItem?
    let onSaveURL: (SubscriptionItem) -> Void
    let onSaveBatchText: (String, String) -> Void

    @State private var inputMode: InputMode = .url
    @State private var name: String = ""
    @State private var url: String = ""
    @State private var batchPayload: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.7)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        if existing == nil {
                            Picker("添加方式", selection: $inputMode) {
                                ForEach(InputMode.allCases) { m in
                                    Text(m.rawValue).tag(m)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        if inputMode == .url || existing != nil {
                            urlEditorSection
                        } else {
                            batchTextSection
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle(existing == nil ? "添加本地直连片源" : "编辑点播订阅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if let existing {
                name = existing.name
                url = existing.url
            }
        }
    }

    private var urlEditorSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            fieldBlock(title: "订阅名称（可选）", placeholder: "如：自用直连源 / 网盘聚合源", text: $name)

            fieldBlock(
                title: "订阅链接或采集站地址",
                placeholder: "https://.../tvbox.json 或 api.php/provide/vod/",
                text: $url
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("自动识别以下本地解析格式（完全脱离电脑）：")
                    .font(KinoTheme.Typography.metaMedium)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                Text("• TVBox 单仓 / 多仓（urls / storeHouse）/ 加密配置\n• 网盘影视网页站（玩偶 / 木偶 / 蜡笔 / 欧歌等）与 Alist / WebDAV\n• MoonTV / LibreTV 的 api_site JSON 与 AppYS 接口\n• 苹果CMS JSON / XML 接口（api.php/provide/vod）\n• 云端 T4 HTTP 与本机 JS 爬虫（自动读取配置中心网盘凭证）")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineSpacing(3)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            KinoAmberButton(existing == nil ? "保存并自动解析站点" : "更新并刷新", icon: "checkmark.circle.fill") {
                let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedURL.isEmpty else { return }

                let fallbackName = URL(string: trimmedURL)?.host ?? "直连订阅"
                let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)

                let item = SubscriptionItem(
                    id: existing?.id ?? "sub-\(Int(Date().timeIntervalSince1970 * 1000))",
                    name: cleanName.isEmpty ? fallbackName : cleanName,
                    url: trimmedURL,
                    type: .tvbox,
                    enabled: existing?.enabled ?? true,
                    lastMd5: existing?.lastMd5,
                    lastUpdatedAt: existing?.lastUpdatedAt,
                    lastError: nil,
                    siteCount: existing?.siteCount,
                    runtimeUrl: nil,
                    configPagePath: existing?.configPagePath
                )
                onSaveURL(item)
                dismiss()
            }
            .frame(maxWidth: .infinity)
            .disabled(url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var batchTextSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            fieldBlock(title: "片源组名称", placeholder: "如：我的直连采集站合集", text: $name)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("批量粘贴文本或 JSON 配置")
                        .font(KinoTheme.Typography.metaMedium)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                    Spacer()
                    #if canImport(UIKit)
                    Button {
                        if let str = UIPasteboard.general.string {
                            batchPayload = str
                            KinoHaptics.shared.tap()
                        }
                    } label: {
                        Label("粘贴剪贴板", systemImage: "doc.on.clipboard")
                            .font(KinoTheme.Typography.micro)
                            .foregroundStyle(KinoTheme.Palette.amberBright)
                    }
                    #endif
                }

                TextEditor(text: $batchPayload)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 190)
                    .padding(10)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.8)

                Text("支持每行一条「站点名,https://.../api.php/provide/vod/」，也支持直接粘贴 TVBox / MoonTV JSON 或加密密文。导入后可一键同步到 iPad / iPhone。")
                    .font(KinoTheme.Typography.micro)
                    .foregroundStyle(KinoTheme.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            KinoAmberButton("立即解析并保存片源", icon: "tray.and.arrow.down.fill") {
                onSaveBatchText(name, batchPayload)
                dismiss()
            }
            .frame(maxWidth: .infinity)
            .disabled(batchPayload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func fieldBlock(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(KinoTheme.Typography.metaMedium)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
            TextField(placeholder, text: text)
                .font(KinoTheme.Typography.body)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.78)
        }
    }
}
