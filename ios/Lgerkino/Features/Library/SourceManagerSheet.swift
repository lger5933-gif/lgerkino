import SwiftUI

/// Full VOD Subscription & Site Manager supporting TVBox JSON/XML, T4, and Remote CatVodNode LAN/NAS servers.
struct SourceManagerSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    @State private var showingAddForm: Bool = false
    @State private var editingSubscription: SubscriptionItem?
    @State private var showingCatVodFix: Bool = false
    @State private var fixTargetSubId: String?
    @State private var refreshingSubIds: Set<String> = []
    @State private var bannerMessage: String?
    @State private var bannerIsError: Bool = false
    @State private var expandedSubId: String?

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.72)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        if let bannerMessage {
                            statusBanner(message: bannerMessage, isError: bannerIsError)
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
            .sheet(isPresented: $showingAddForm) {
                SubscriptionEditorSheet(existing: editingSubscription) { saved in
                    container.store.upsertSubscription(saved)
                    if saved.type == .catvod,
                       let rt = saved.runtimeUrl,
                       !LocalStore.isLoopbackAddress(rt) {
                        container.store.updateCatVodRuntimeHost(subscriptionId: saved.id, newRuntimeURL: rt)
                    }
                    Task { await refreshOne(saved) }
                }
                .environmentObject(container)
            }
            .sheet(isPresented: $showingCatVodFix) {
                CatVodLANFixSheet(targetSubscriptionId: fixTargetSubId) {
                    withAnimation {
                        bannerIsError = false
                        bannerMessage = "已成功更新局域网 CatVod 地址并同步所有站点"
                    }
                }
                .environmentObject(container)
            }
        }
        .preferredColorScheme(.dark)
    }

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

    private var summaryHeaderCard: some View {
        let visibleSites = container.store.mergedSites(includeHidden: false)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                KinoTelemetryBadge("VOD SOURCES", tone: .amber, showDot: true)
                Spacer()
                KinoTelemetryBadge("\(visibleSites.count) 站点可用", tone: visibleSites.isEmpty ? .neutral : .online)
            }

            Text("兼容 TVBox JSON/XML、T4 HTTP 与桌面端/NAS 局域网 CatVodNode 服务。导入桌面端备份后，如 CatVod 指向 127.0.0.1，点击编辑改为局域网 IP 即可直连网盘源。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                KinoAmberButton("添加订阅源", icon: "plus") {
                    editingSubscription = nil
                    showingAddForm = true
                }
                if !container.store.localLoopbackCatVodSubscriptions.isEmpty {
                    KinoGlassButton("修复 127.0.0.1", icon: "wand.and.stars") {
                        fixTargetSubId = nil
                        showingCatVodFix = true
                    }
                } else if !container.store.subscriptions.isEmpty {
                    KinoGlassButton("全部刷新", icon: "arrow.clockwise") {
                        Task { await refreshAll() }
                    }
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
        let sites = container.store.document.cachedSites[sub.id] ?? []
        let isExpanded = expandedSubId == sub.id

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(sub.name)
                            .font(KinoTheme.Typography.cardTitle)
                            .foregroundStyle(KinoTheme.Palette.textPrimary)
                        KinoTelemetryBadge(sub.type == .catvod ? "CATVOD" : "TVBOX", tone: sub.type == .catvod ? .amber : .neutral)
                    }

                    Text(sub.type == .catvod ? (sub.runtimeUrl ?? sub.url) : sub.url)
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

            HStack(spacing: 8) {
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

                if sub.type == .catvod && LocalStore.isLoopbackAddress(sub.runtimeUrl ?? sub.url) {
                    Button {
                        KinoHaptics.shared.tap()
                        fixTargetSubId = sub.id
                        showingCatVodFix = true
                    } label: {
                        Text("改局域网 IP")
                            .font(KinoTheme.Typography.metaMedium)
                            .foregroundStyle(Color(hex: 0x0B0C10))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(KinoTheme.Palette.amberButtonGradient, in: Capsule(style: .continuous))
                    }
                }

                if !sites.isEmpty {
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

                Spacer()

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

            // Expanded site visibility toggles
            if isExpanded && !sites.isEmpty {
                VStack(spacing: 6) {
                    ForEach(sites) { site in
                        let pref = container.store.document.sitePreferences[site.id]
                        let isHidden = pref?.hidden ?? site.hidden
                        HStack(spacing: 10) {
                            Button {
                                container.selectSite(site)
                                dismiss()
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(isHidden ? KinoTheme.Palette.textTertiary.opacity(0.4) : KinoTheme.Palette.onlineGreen)
                                        .frame(width: 6, height: 6)
                                    Text(site.name)
                                        .font(KinoTheme.Typography.metaMedium)
                                        .foregroundStyle(isHidden ? KinoTheme.Palette.textTertiary : KinoTheme.Palette.textPrimary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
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

    private var emptySubscriptionsCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(KinoTheme.Palette.textTertiary)
            Text("暂无点播订阅源")
                .font(KinoTheme.Typography.cardTitle)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
            Text("点击右上角 + 添加 TVBox JSON / T4 链接或局域网 CatVod 地址。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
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
            KinoHaptics.shared.success()
            withAnimation {
                bannerIsError = res.sites.isEmpty
                bannerMessage = res.warning ?? "已刷新「\(sub.name)」：解析到 \(res.sites.count) 个点播站点\(res.liveSources.isEmpty ? "" : "与 \(res.liveSources.count) 个直播源")"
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
        for sub in container.store.subscriptions where sub.enabled {
            await refreshOne(sub)
        }
    }

    private func formatShortDate(ms: Double) -> String {
        let date = Date(timeIntervalSince1970: ms / 1000)
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: date)
    }
}

// MARK: - Add / Edit Subscription Sheet

private struct SubscriptionEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let existing: SubscriptionItem?
    let onSave: (SubscriptionItem) -> Void

    @State private var name: String = ""
    @State private var type: SubscriptionType = .tvbox
    @State private var url: String = ""
    @State private var runtimeUrl: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.7)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("订阅类型", selection: $type) {
                            ForEach(SubscriptionType.allCases, id: \.self) { t in
                                Text(t.displayName).tag(t)
                            }
                        }
                        .pickerStyle(.segmented)

                        fieldBlock(title: "订阅名称", placeholder: type == .catvod ? "如：家里 NAS CatVod" : "如：自用 TVBox 源", text: $name)

                        fieldBlock(
                            title: type == .catvod ? "远程 CatVod 服务地址 (或订阅链接)" : "TVBox JSON / T4 订阅地址",
                            placeholder: type == .catvod ? "http://192.168.1.100:19988" : "https://example.com/tvbox.json",
                            text: $url
                        )

                        if type == .catvod {
                            fieldBlock(
                                title: "局域网 / 远程运行时地址 (runtimeUrl，可选)",
                                placeholder: "http://192.168.1.100:19988",
                                text: $runtimeUrl
                            )
                            Text("提示：桌面端「映胶」在 Windows 上运行 CatVodNode 后，把 127.0.0.1 替换为你电脑的局域网 IP 填在这里，手机/iPad 即可无缝使用 115 / 夸克 / 阿里网盘站点。")
                                .font(KinoTheme.Typography.meta)
                                .foregroundStyle(KinoTheme.Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        KinoAmberButton(existing == nil ? "保存并立即拉取站点" : "更新并刷新", icon: "checkmark.circle.fill") {
                            let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
                            let trimmedRuntime = runtimeUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmedURL.isEmpty || !trimmedRuntime.isEmpty else { return }

                            let item = SubscriptionItem(
                                id: existing?.id ?? "sub-\(Int(Date().timeIntervalSince1970 * 1000))",
                                name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? (type == .catvod ? "远程 CatVod 源" : "TVBox 订阅")
                                    : name.trimmingCharacters(in: .whitespacesAndNewlines),
                                url: trimmedURL.isEmpty ? trimmedRuntime : trimmedURL,
                                type: type,
                                enabled: existing?.enabled ?? true,
                                lastMd5: existing?.lastMd5,
                                lastUpdatedAt: existing?.lastUpdatedAt,
                                lastError: nil,
                                siteCount: existing?.siteCount,
                                runtimeUrl: trimmedRuntime.isEmpty ? (type == .catvod ? trimmedURL : nil) : trimmedRuntime,
                                configPagePath: existing?.configPagePath
                            )
                            onSave(item)
                            dismiss()
                        }
                        .frame(maxWidth: .infinity)
                        .disabled(url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && runtimeUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(20)
                }
            }
            .navigationTitle(existing == nil ? "添加点播订阅" : "编辑点播订阅")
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
                type = existing.type
                url = existing.url
                runtimeUrl = existing.runtimeUrl ?? ""
            }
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
