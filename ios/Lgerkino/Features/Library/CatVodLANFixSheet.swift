import SwiftUI

/// One-tap repair sheet for desktop-imported CatVod subscriptions pointing to `127.0.0.1`.
/// Offers automatic Wi-Fi `/24` LAN scanning for running CatVodNode services plus manual IP testing & bulk replacement.
struct CatVodLANFixSheet: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    let targetSubscriptionId: String?
    let onFixed: (() -> Void)?

    @State private var hostInput: String = ""
    @State private var portText: String = "19988"
    @State private var localIP: String? = CatVodLANScanner.localWiFiIPv4()
    @State private var subnetPrefix: String? = CatVodLANScanner.subnetPrefix()

    @State private var isScanning: Bool = false
    @State private var isProbing: Bool = false
    @State private var isApplying: Bool = false
    @State private var discoveredHosts: [CatVodDiscoveredHost] = []
    @State private var hasScannedOnce: Bool = false

    @State private var statusMessage: String?
    @State private var statusIsError: Bool = false

    init(targetSubscriptionId: String? = nil, onFixed: (() -> Void)? = nil) {
        self.targetSubscriptionId = targetSubscriptionId
        self.onFixed = onFixed
    }

    private var affectedSubscriptions: [SubscriptionItem] {
        if let targetId = targetSubscriptionId,
           let matched = container.store.subscriptions.first(where: { $0.id == targetId }) {
            return [matched]
        }
        let loopback = container.store.localLoopbackCatVodSubscriptions
        if !loopback.isEmpty { return loopback }
        return container.store.subscriptions.filter { $0.type == .catvod }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ObsidianBackdrop(accentIntensity: 0.74)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        if let statusMessage {
                            statusBanner(statusMessage, isError: statusIsError)
                        }

                        explanationCard
                        lanScannerCard
                        manualInputCard
                    }
                    .padding(18)
                }
            }
            .navigationTitle("修复局域网 CatVod 地址")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            localIP = CatVodLANScanner.localWiFiIPv4()
            subnetPrefix = CatVodLANScanner.subnetPrefix()
            if hostInput.isEmpty {
                if let existing = affectedSubscriptions.first?.runtimeUrl,
                   !LocalStore.isLoopbackAddress(existing) {
                    hostInput = existing
                } else if let prefix = subnetPrefix {
                    hostInput = "http://\(prefix)."
                }
            }
        }
    }

    // MARK: - Sections

    private func statusBanner(_ text: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? KinoTheme.Palette.amber : KinoTheme.Palette.onlineGreen)
            Text(text)
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
        }
        .padding(12)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.medium, tintOpacity: 0.85, highlighted: isError)
    }

    private var explanationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                KinoTelemetryBadge("127.0.0.1 修复向导", tone: .amber, showDot: true)
                Spacer()
                if let localIP {
                    KinoTelemetryBadge("Wi-Fi \(localIP)", tone: .online)
                } else {
                    KinoTelemetryBadge("未检测到 Wi-Fi", tone: .neutral)
                }
            }

            Text("桌面端备份中的 CatVod 订阅默认指向电脑本机回环地址（127.0.0.1），手机与 iPad 无法直接访问。请将地址替换为同一局域网内电脑或 NAS 的局域网 IP（或公网反代域名），保存后所有缓存站点将立即生效。")
                .font(KinoTheme.Typography.meta)
                .foregroundStyle(KinoTheme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if !affectedSubscriptions.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(affectedSubscriptions) { sub in
                        let siteCount = container.store.document.cachedSites[sub.id]?.count ?? sub.siteCount ?? 0
                        HStack(spacing: 8) {
                            Image(systemName: "server.rack")
                                .font(.system(size: 11))
                                .foregroundStyle(KinoTheme.Palette.amber)
                            Text(sub.name)
                                .font(KinoTheme.Typography.metaMedium)
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text("\(siteCount) 站点")
                                .font(KinoTheme.Typography.micro)
                                .foregroundStyle(KinoTheme.Palette.textTertiary)
                        }
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.76)
    }

    private var lanScannerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                KinoSectionHeader("自动探测局域网 CatVod", badge: subnetPrefix.map { "\($0).x" } ?? "LAN")
                Spacer()
                HStack(spacing: 6) {
                    Text("端口")
                        .font(KinoTheme.Typography.micro)
                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                    TextField("19988", text: $portText)
                        .font(KinoTheme.Typography.telemetry)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .frame(width: 64)
                        .padding(.vertical, 5)
                        .kinoGlassCard(cornerRadius: 8, tintOpacity: 0.8)
                }
            }

            KinoAmberButton(
                isScanning ? "正在扫描同网段电脑 / NAS..." : "一键扫描局域网 CatVod 服务",
                icon: isScanning ? "antenna.radiowaves.left.and.right" : "magnifyingglass.circle.fill"
            ) {
                Task { await runLANScan() }
            }
            .disabled(isScanning || isApplying || subnetPrefix == nil)
            .opacity(subnetPrefix == nil ? 0.55 : 1)

            if !discoveredHosts.isEmpty {
                VStack(spacing: 8) {
                    ForEach(discoveredHosts) { host in
                        Button {
                            KinoHaptics.shared.selection()
                            hostInput = host.url
                            Task { await applyAndRefresh(host.url) }
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(KinoTheme.Palette.onlineGreen)
                                    .frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(host.url)
                                        .font(KinoTheme.Typography.telemetry)
                                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                                    Text("已发现 \(host.siteCount) 个点播站点 · 延迟 \(host.latencyMs)ms")
                                        .font(KinoTheme.Typography.micro)
                                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                                }
                                Spacer()
                                Text("点击应用")
                                    .font(KinoTheme.Typography.metaMedium)
                                    .foregroundStyle(KinoTheme.Palette.amberBright)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.82, highlighted: true)
                        }
                        .buttonStyle(KinoPressButtonStyle(scale: 0.97, triggerHaptic: false))
                    }
                }
            } else if hasScannedOnce && !isScanning {
                Text("未在当前网段端口 \(portText.isEmpty ? "19988" : portText) 扫描到服务。请确认电脑端「映胶」正在运行，且 Windows 防火墙已放行对应端口，或在下方手动填写地址。")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.74)
    }

    private var manualInputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader("手动填写电脑 / NAS 地址")

            VStack(alignment: .leading, spacing: 6) {
                Text("支持直接输入局域网 IP（自动补全 http:// 与 :19988）或完整域名")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)

                TextField("例如：192.168.1.100:19988", text: $hostInput)
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .kinoGlassCard(cornerRadius: KinoTheme.Radius.small, tintOpacity: 0.8)
            }

            HStack(spacing: 10) {
                KinoGlassButton(isProbing ? "测试中..." : "测试连通性", icon: "checkmark.shield") {
                    Task { await runSingleProbe() }
                }
                .disabled(isProbing || isApplying || trimmedInput.isEmpty)

                KinoAmberButton(isApplying ? "应用中..." : "一键替换并刷新", icon: "arrow.triangle.2.circlepath") {
                    Task { await applyAndRefresh(hostInput) }
                }
                .disabled(isApplying || trimmedInput.isEmpty)
            }
        }
        .padding(16)
        .kinoGlassCard(cornerRadius: KinoTheme.Radius.large, tintOpacity: 0.74)
    }

    private var trimmedInput: String {
        hostInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Actions

    private func runLANScan() async {
        isScanning = true
        hasScannedOnce = false
        statusMessage = nil
        let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 19988
        let hits = await CatVodLANScanner.scanLocalSubnet(port: max(1, min(65535, port)))
        discoveredHosts = hits
        hasScannedOnce = true
        isScanning = false

        if let first = hits.first {
            hostInput = first.url
            KinoHaptics.shared.success()
            showStatus("扫描到 \(hits.count) 个局域网 CatVod 服务，点击上方结果即可一键修复", isError: false)
        } else {
            KinoHaptics.shared.warning()
            showStatus("当前网段未发现 CatVod 服务，请检查电脑端是否开启或手动填写地址", isError: true)
        }
    }

    private func runSingleProbe() async {
        let normalized = LocalStore.normalizeCatVodRuntimeURL(hostInput)
        guard !normalized.isEmpty else { return }
        guard !LocalStore.isLoopbackAddress(normalized) else {
            showStatus("地址不完整或为本机回环地址，请填写完整的电脑/NAS 局域网 IP（如 \(subnetPrefix ?? "192.168.1").100:19988）", isError: true)
            return
        }

        isProbing = true
        defer { isProbing = false }
        if let hit = await CatVodLANScanner.probe(rawAddress: normalized, timeout: 3.0) {
            hostInput = hit.url
            KinoHaptics.shared.success()
            showStatus("连接成功！\(hit.url) 返回 \(hit.siteCount) 个站点（\(hit.latencyMs)ms）", isError: false)
        } else {
            KinoHaptics.shared.error()
            showStatus("暂未连上 \(normalized)/config，请检查 IP、端口或电脑防火墙（仍可直接保存以便稍后连上）", isError: true)
        }
    }

    private func applyAndRefresh(_ rawAddress: String) async {
        let normalized = LocalStore.normalizeCatVodRuntimeURL(rawAddress)
        guard !normalized.isEmpty else { return }
        guard !LocalStore.isLoopbackAddress(normalized) else {
            KinoHaptics.shared.error()
            showStatus("地址不完整或为 127.0.0.1，请输入电脑或 NAS 的完整局域网 IP（如 \(subnetPrefix ?? "192.168.1").100）", isError: true)
            return
        }

        isApplying = true
        defer { isApplying = false }

        let targetSubs = affectedSubscriptions
        let updatedCount = container.store.updateCatVodRuntimeHost(
            subscriptionId: targetSubscriptionId,
            newRuntimeURL: normalized
        )
        await container.tvboxClient.clearAllCaches()

        // Try refreshing the updated subscriptions live to confirm & sync latest sites
        var refreshedSites = 0
        var refreshError: String?
        for sub in targetSubs {
            if let fresh = container.store.subscriptions.first(where: { $0.id == sub.id }) {
                do {
                    let res = try await container.refreshSubscription(fresh)
                    refreshedSites += res.sites.count
                } catch {
                    refreshError = error.localizedDescription
                }
            }
        }

        if refreshedSites > 0 {
            KinoHaptics.shared.success()
            onFixed?()
            dismiss()
        } else if updatedCount > 0 {
            KinoHaptics.shared.warning()
            let errSuffix = refreshError.map { "（刷新提示：\($0)）" } ?? ""
            showStatus("已将 \(updatedCount) 个订阅及所有缓存站点替换为 \(normalized)，但暂未拉通新配置\(errSuffix)", isError: true)
            onFixed?()
        } else {
            KinoHaptics.shared.error()
            showStatus("未找到需要替换的 CatVod 订阅，请前往「点播订阅与站点」手动添加", isError: true)
        }
    }

    private func showStatus(_ message: String, isError: Bool) {
        withAnimation(KinoTheme.Motion.standard) {
            statusIsError = isError
            statusMessage = message
        }
    }
}
