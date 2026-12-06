import SwiftUI

/// Pure ad-free Bilibili cinema tab — zero splash ads, zero feed clutter,
/// designed for Wbi + 4K/HDR DASH playback and Keychain cookie sharing with Angel Live.
struct BilibiliView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    enum BiliFeed: String, CaseIterable, Identifiable {
        case recommend = "推荐"
        case dynamics = "动态"
        case bangumi = "番剧"
        case favorites = "收藏"
        case watchLater = "稍后再看"
        var id: String { rawValue }
    }

    @State private var activeFeed: BiliFeed = .recommend
    @State private var showingAuthSheet = false
    @Namespace private var feedNamespace

    private var gridColumns: [GridItem] {
        let count = horizontalSizeClass == .regular ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: KinoTheme.Spacing.lg) {
                topBar
                feedFilterBar
                accountHandshakeCard
                videoFeedGrid
            }
            .padding(.horizontal, horizontalSizeClass == .regular ? 28 : 16)
            .padding(.top, 12)
            .padding(.bottom, horizontalSizeClass == .regular ? 36 : KinoTheme.Spacing.floatingDockClearance)
        }
        .background(ObsidianBackdrop(accentIntensity: 0.7))
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showingAuthSheet) {
            BilibiliAuthPreviewSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("Bilibili")
                        .font(KinoTheme.Typography.pageTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    KinoTelemetryBadge("纯净版", tone: .amber)
                }
                Text("无广告 · Wbi 4K HDR DASH · Protobuf 弹幕")
                    .font(KinoTheme.Typography.meta)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
            }

            Spacer()

            Button {
                KinoHaptics.shared.tap()
                showingAuthSheet = true
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(KinoTheme.Palette.amber)
                    Text("未登录")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .kinoGlassCard(cornerRadius: KinoTheme.Radius.pill, tintOpacity: 0.72)
            }
            .buttonStyle(KinoPressButtonStyle(triggerHaptic: false))
        }
    }

    private var feedFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(BiliFeed.allCases) { feed in
                    KinoFilterPill(
                        title: feed.rawValue,
                        isSelected: activeFeed == feed,
                        namespace: feedNamespace,
                        matchID: "biliFeed"
                    ) {
                        withAnimation(KinoTheme.Motion.pillGlide) {
                            activeFeed = feed
                        }
                    }
                }
            }
        }
    }

    private var accountHandshakeCard: some View {
        KinoAmbientGlowCard(accent: KinoTheme.Palette.amber) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    KinoTelemetryBadge("KEYCHAIN 凭证互通", tone: .amber, showDot: true)
                    Spacer()
                    KinoTelemetryBadge("PHASE 4", tone: .neutral)
                }

                Text("一处扫码，同时解锁 4K 影音与原画直播")
                    .font(KinoTheme.Typography.sectionTitle)
                    .foregroundStyle(KinoTheme.Palette.textPrimary)

                Text("登录凭证（SESSDATA / bili_jct / buvid3）将加密存入 iOS Keychain，并自动共享至 Angel Live B 站直播插件，免去重复登录。")
                    .font(KinoTheme.Typography.body)
                    .foregroundStyle(KinoTheme.Palette.textSecondary)
                    .lineSpacing(3)

                HStack(spacing: 10) {
                    KinoAmberButton("预览扫码认证流", icon: "qrcode.viewfinder") {
                        showingAuthSheet = true
                    }
                }
            }
            .padding(18)
        }
    }

    private var videoFeedGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            KinoSectionHeader(activeFeed.rawValue, badge: "双列纯净流")

            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(0..<(horizontalSizeClass == .regular ? 6 : 4), id: \.self) { index in
                    VStack(alignment: .leading, spacing: 8) {
                        ZStack(alignment: .bottomTrailing) {
                            RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                                .fill(KinoTheme.Palette.surfaceElevated)
                                .aspectRatio(16 / 10, contentMode: .fit)
                                .overlay {
                                    Image(systemName: "play.rectangle")
                                        .font(.system(size: 20, weight: .light))
                                        .foregroundStyle(KinoTheme.Palette.textTertiary)
                                }
                                .overlay {
                                    RoundedRectangle(cornerRadius: KinoTheme.Radius.small, style: .continuous)
                                        .strokeBorder(KinoTheme.Palette.hairline, lineWidth: 0.5)
                                }

                            Text(index.isMultiple(of: 2) ? "4K HDR · 14:28" : "1080P60 · 08:42")
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(KinoTheme.Palette.textPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.black.opacity(0.66), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .padding(6)
                        }

                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .frame(height: 11)
                            .padding(.trailing, 14)

                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.white.opacity(0.08))
                                .frame(width: 14, height: 14)
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.white.opacity(0.045))
                                .frame(width: 66, height: 8)
                        }
                    }
                }
            }
        }
    }
}

private struct BilibiliAuthPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            ObsidianBackdrop(accentIntensity: 0.8)

            VStack(spacing: 18) {
                KinoBrandMark(size: 46)

                VStack(spacing: 6) {
                    Text("Bilibili 扫码 / Cookie 认证")
                        .font(KinoTheme.Typography.sectionTitle)
                        .foregroundStyle(KinoTheme.Palette.textPrimary)
                    Text("支持 iPad 扫码、iPhone 相册识别及手动导入 Cookie。完整 Wbi 与登录协议将在 Phase 4 接入。")
                        .font(KinoTheme.Typography.body)
                        .foregroundStyle(KinoTheme.Palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                }

                HStack(spacing: 10) {
                    KinoTelemetryBadge("iOS Keychain", tone: .online, showDot: true)
                    KinoTelemetryBadge("Angel Live 共享", tone: .amber)
                }

                KinoGlassButton("关闭预览") {
                    dismiss()
                }
                .padding(.top, 4)
            }
            .padding(24)
        }
    }
}
