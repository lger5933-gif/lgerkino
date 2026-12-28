# 方案 B 交付与设备复测

对照基线 56f7880。P0 单独对照 9793b1a，旧手势保留到 P3。P5 候选 5986e16。以下结果属于 Windows 静态检查，设备、截图、慢动作、首个异常帧及性能数值均待补。逐页登记由 Swift 声明扫描生成，含复用子视图和条件分支。可达性需按实际账号和数据核对。

## 白边证据和对照方法

基线在设置 activeSpace 时立即修改根配色和播放器动效许可。全屏播放器由此可能在面板只移动了几帧时切换 Metal 与备用渐变。歌词页是独立全屏展示，手动拖动和排队的自动定位可能冲突。以上是两条代码路径，均待设备确认因果。新实现给歌单与发现指定局部配色，使用同一播放器画布。允许 Metal 时通过视图遮挡和场景状态控制暂停。低电量、辅助功能和热状态仍参与设备策略。

1. 在同一台设备固定系统、亮度、曲目、歌词行、主题、播放位置和封面缓存。基线与候选各录起滑、释放、稳定三个时点。分开记录外沿四角、底部安全区、面板边界和歌词位置。若系统录屏缺帧，用外部慢动作摄像。用调试构建分别标记根画布、播放器、歌单颜色并记录 Metal 实例与色彩环境，逐项还原对照。
2. 每种浅深主题每条路径各做 20 轮。封面慢拖、快甩、短拖、反向、横向、队列按钮对照。歌词滚动分别在暂停、播放、换行时执行。检查无异常白边、无误切歌、播放连续，歌词手动浏览不跳回。观察亮图、暗图和加载失败。
3. 小屏与宽屏旋转、分屏、键盘、前后台、减少动态效果、减少透明度、VoiceOver、最大字号和低电量逐一复核。弱网重复点击稍后再看与下载，确认失败恢复、重试、撤销、切歌时旧进度预览被丢弃。
4. 相同配置和内容各跑三轮 Instruments。记录卡顿次数、峰值内存、全遮挡后的 Metal 提交、返回后首个有效帧。提交记录中附系统、设备、录屏和截图文件名。当前无设备测量值。

## 阶段和回退

P0 9793b1a，P1 b138c7d，P2 46f4276，P3 c7e1686，P4 b04f797，P5 5986e16。各提交文件见 git show --stat 对应哈希。P5 补充前序功能和测试，单独撤销底层组件须同步检查调用。完整回退可从干净分支依次反向撤销 P5 至 P0。已安装设备回退可取基线 2.7.127 的归档，保留原应用数据与签名身份。线上回退需要新的递增构建号。

## 页面和组件登记

公共组件沿用各页面选用的样式。系统原生菜单、开关、导航容器由系统处理。视频画面与字幕、海报像素、歌词文本保持内容层。复杂播放器、长列表和弹层的截图与交互都需实机复核。数量仅反映源代码直接调用，未统计间接引用。

|入口源码|声明的视图|直接调用|变动|浅色图|深色图|交互|
|---|---|---|---|---|---|---|
|App/AdaptiveRootView.swift|AdaptiveRootView, FloatingGlassDock, BottomProgressiveDockScrim, MicroVinylCapsuleHost, MicroVinylCapsule, MicroVinylProgressLine, MicroSpinningVinylThumb, MusicResumeToast, StoreSaveWarning|kinoGlassCard 1, kinoLiquidGlass 1, buttonStyle 10, fullScreenCover 1|直接修改|待拍|待拍|待测|
|App/LgerkinoApp.swift|LgerkinoApp|子组件或原生布局|待查共享组件影响|待拍|待拍|待测|
|Core/Player/CastManager.swift|AirPlayRoutePickerButton|子组件或原生布局|待查共享组件影响|待拍|待拍|待测|
|Core/Player/ExternalSubtitleManager.swift|ExternalSubtitleOverlayView, TimelineSubtitleOverlayView|子组件或原生布局|待查共享组件影响|待拍|待拍|待测|
|Core/Player/FullScreenPlayerView.swift|FullScreenPlayerView|子组件或原生布局|待查共享组件影响|待拍|待拍|待测|
|Core/Player/GestureOverlayView.swift|PlayerGestureOverlayView, HoldSpeedChevronWave, UIKitPlayerGestureSurface|kinoLiquidGlass 6|待查共享组件影响|待拍|待拍|待测|
|Core/Player/InlineWatchPlayerView.swift|InlineAVPlayerSurface, InlineWatchPlayerView, InlineCinemaScrubber|kinoLiquidGlass 7, kinoChromeCapsuleGroup 1, buttonStyle 8, gesture 1|待查共享组件影响|待拍|待拍|待测|
|Core/Player/PlayerCoordinator.swift|PlayerVideoSurfaceView|子组件或原生布局|待查共享组件影响|待拍|待拍|待测|
|Core/Player/PlayerHUDView.swift|PlayerHUDView, PlayerSystemStatusCluster, PlayerTimePillView, PlayerCinemaScrubberBar, PlayerIntroSkipBanner, EnhancementReadout, PlaybackDiagnostics|kinoGlassCard 23, kinoLiquidGlass 1, buttonStyle 36, sheet 1, gesture 1|直接修改|待拍|待拍|待测|
|Core/Player/SubtitleTranslationService.swift|SubtitleTranslationHostView, AppleTranslationTaskHost|子组件或原生布局|待查共享组件影响|待拍|待拍|待测|
|Core/Player/VideoEnhancementPipeline.swift|VideoEnhancementSurfaceView|子组件或原生布局|待查共享组件影响|待拍|待拍|待测|
|Features/Bilibili/BilibiliAuthSheet.swift|BilibiliAuthSheet|kinoGlassCard 5, buttonStyle 2|待查共享组件影响|待拍|待拍|待测|
|Features/Bilibili/BilibiliCommentsSheet.swift|BilibiliCommentsSheet|kinoLiquidGlass 2, buttonStyle 3|待查共享组件影响|待拍|待拍|待测|
|Features/Bilibili/BilibiliCreatorSpaceView.swift|BilibiliCreatorSpaceView|kinoLiquidGlass 5, buttonStyle 6|待查共享组件影响|待拍|待拍|待测|
|Features/Bilibili/BilibiliDetailView.swift|BilibiliDetailView, BilibiliVideoGridCard|kinoGlassCard 3, kinoLiquidGlass 7, buttonStyle 11, sheet 4|直接修改|待拍|待拍|待测|
|Features/Bilibili/BilibiliSearchSheet.swift|BilibiliSearchView, BilibiliBangumiGridCard|kinoGlassCard 6, kinoLiquidGlass 1, buttonStyle 8, sheet 1|待查共享组件影响|待拍|待拍|待测|
|Features/Bilibili/BilibiliView.swift|BilibiliView|kinoGlassCard 8, kinoLiquidGlass 1, buttonStyle 17, sheet 2|直接修改|待拍|待拍|待测|
|Features/Cinema/CinemaView.swift|CinemaView|kinoGlassCard 11, kinoLiquidGlass 1, buttonStyle 14, sheet 5|直接修改|待拍|待拍|待测|
|Features/Cinema/PlayerLabSheet.swift|PlayerLabSheet|kinoGlassCard 3, buttonStyle 2|待查共享组件影响|待拍|待拍|待测|
|Features/Cinema/SitePickerSheet.swift|SitePickerSheet|kinoGlassCard 4, buttonStyle 4|待查共享组件影响|待拍|待拍|待测|
|Features/Cinema/VodDetailView.swift|VodDetailView, ShowMemoryEditorSheet|kinoGlassCard 14, buttonStyle 14, sheet 3|直接修改|待拍|待拍|待测|
|Features/CloudFiles/CloudFilesBrowserView.swift|CloudFilesBrowserView|kinoLiquidGlass 2, buttonStyle 4, sheet 1|直接修改|待拍|待拍|待测|
|Features/Discover/DiscoverCalendarView.swift|DiscoverCalendarView|buttonStyle 2|待查共享组件影响|待拍|待拍|待测|
|Features/Discover/DiscoverDetailView.swift|DiscoverDetailView, DiscoverDetailBackdropWrapper, EditorialGyroPosterSheen, EditorialGyroPosterCard|kinoLiquidGlass 5, buttonStyle 9, sheet 1|直接修改|待拍|待拍|待测|
|Features/Discover/DiscoverEcosystemComponents.swift|DiscoverStreamingHubStrip, DiscoverCuratedCollectionsSection, DiscoverRankedMatrixShelf, DiscoverTabletHeroBannerStage, DiscoverCatalogFilterMatrix, DiscoverHubOrCollectionView, PersonFilmographySheet|buttonStyle 13|待查共享组件影响|待拍|待拍|待测|
|Features/Discover/DiscoverGalleryComponents.swift|DiscoverCinemaHeroCarousel, DiscoverHeroPagingScrollBridge, DiscoverHeroPosterSlide, DiscoverTopAlignedPosterImage, DiscoverAnimeTimelineCard, DiscoverGalleryPosterCard, DiscoverGalleryWideCard, DiscoverAnimeBroadcastBoard, DiscoverRankedSpotlightShelf|buttonStyle 11|待查共享组件影响|待拍|待拍|待测|
|Features/Discover/DiscoverView.swift|DiscoverView, DiscoverShelfSeeAllView, DiscoverCatalogSearchSheet, DiscoverFilterAndTokenSheet, DiscoverLayoutEditorSheet, WatchlistShortcut, DiscoverWatchlistSheet, WatchlistRow|kinoGlassCard 6, buttonStyle 13, sheet 5|待查共享组件影响|待拍|待拍|待测|
|Features/Discover/KinoMediaDetailSections.swift|KinoEpisodeStillCard, KinoCircularAvatarView, KinoPeopleCarouselSection, KinoStudioCardsSection, KinoGenreChipsSection|buttonStyle 2|待查共享组件影响|待拍|待拍|待测|
|Features/Library/CatVodLANFixSheet.swift|CatVodLANFixSheet|kinoGlassCard 7, buttonStyle 1|待查共享组件影响|待拍|待拍|待测|
|Features/Library/ConfigCenterSheet.swift|ConfigCenterSheet, MountedDriveEditorSheet|kinoGlassCard 24, buttonStyle 7, sheet 3|待查共享组件影响|待拍|待拍|待测|
|Features/Library/LibraryCollectionsSheet.swift|WatchHistorySheet, FavoritesSheet, DanmuConfigSheet|kinoGlassCard 11, buttonStyle 4|待查共享组件影响|待拍|待拍|待测|
|Features/Library/LibraryView.swift|LibraryView, LibrarySaveRetry|kinoGlassCard 5, buttonStyle 12, sheet 8|直接修改|待拍|待拍|待测|
|Features/Library/MoreHubView.swift|PassportBackdrop, MoreHubView|buttonStyle 8, sheet 8|待查共享组件影响|待拍|待拍|待测|
|Features/Library/OfflineDownloadsView.swift|OfflineDownloadsView, CachedExportSheet|kinoLiquidGlass 8, buttonStyle 6, sheet 1|直接修改|待拍|待拍|待测|
|Features/Library/SourceManagerSheet.swift|SourceManagerSheet, MultiRepoPickerSheet, SubscriptionEditorSheet|kinoGlassCard 9, buttonStyle 1, sheet 4|待查共享组件影响|待拍|待拍|待测|
|Features/Library/SyncAndBackupSheet.swift|SyncAndBackupSheet|kinoGlassCard 4, buttonStyle 2|待查共享组件影响|待拍|待拍|待测|
|Features/Live/AngelLiveQRLoginSheet.swift|AngelLiveQRLoginSheet, LoginWebContainer|kinoGlassCard 2|待查共享组件影响|待拍|待拍|待测|
|Features/Live/LiveManagementSheets.swift|AngelLiveConfigSheet, IPTVSourceManagerSheet|kinoGlassCard 12, buttonStyle 4, sheet 3|待查共享组件影响|待拍|待拍|待测|
|Features/Live/LiveView.swift|LiveEditorialBackdrop, LiveMattedFrame, LiveView|kinoLiquidGlass 1, buttonStyle 18, sheet 3|直接修改|待拍|待拍|待测|
|Features/Music/HandDrawnMusicPrimitives.swift|PaperListeningCanvasBackground, BroadsheetDoubleRule, MusicArtworkImage, HardwareSpinningVinylView, AnisotropicVinylSheenOverlay, PhysicalVinylSleeveView, CurvedTonearmView, HandDrawnHeartButton, HandDrawnRadioButton, BraunTactilePlayButton, MusicGoldenTransportBar, VernierProgressBarView, HandDrawnUpwardArc, HandDrawnBrushUnderline, HandDrawnInkDivider, HandDrawnPlayTriangleButton|buttonStyle 8, gesture 2|直接修改|待拍|待拍|待测|
|Features/Music/MusicDiscoverView.swift|MusicDiscoverView, RecommendedListView|buttonStyle 10, sheet 2|待查共享组件影响|待拍|待拍|待测|
|Features/Music/MusicFluidMeshBackdropView.swift|MusicFluidMeshBackdropView, MetalFluidMeshRepresentable, FluidCinemaCoverStageView, LuminousVibrancyProgressBar, LuminousCinemaTransportBar|buttonStyle 5, gesture 1|直接修改|待拍|待拍|待测|
|Features/Music/MusicLibraryView.swift|MusicLibraryView, MusicPlaylistDetailView|buttonStyle 12, sheet 1, gesture 1|直接修改|待拍|待拍|待测|
|Features/Music/MusicModeRootView.swift|MusicModeRootView, CoverageObserver|sheet 3, gesture 1|直接修改|待拍|待拍|待测|
|Features/Music/MusicPlayerView.swift|MusicPlayerView, MusicSignalChainSheet, FloatingLyricWhisperView, GalleryAlbumCoverCard, VinylAlbumCarousel, MusicLyricView, MusicLyricSyncSheet|buttonStyle 6, sheet 1, fullScreenCover 1, gesture 9|直接修改|待拍|待拍|待测|
|Features/Music/MusicSettingsAndAuthViews.swift|MusicSettingsSheet, NeteaseLoginSheet, MusicPluginManagerSheet, MusicLyricShareSheet, LocalAndCloudMusicView|buttonStyle 8, sheet 3|直接修改|待拍|待拍|待测|
|Features/Music/MusicToolDrawerView.swift|MusicToolDrawerView, MusicAirPlayRoutePicker|buttonStyle 13|待查共享组件影响|待拍|待拍|待测|
|Features/Search/SearchView.swift|SearchView, SearchSourceExclusionSheet, SearchScopeBar|kinoGlassCard 12, kinoLiquidGlass 2, buttonStyle 21, sheet 1|直接修改|待拍|待拍|待测|
|Features/Subtitles/SubtitlePanelView.swift|SubtitlePanelSection, SubtitlePanelSheet|kinoGlassCard 2, buttonStyle 3|待查共享组件影响|待拍|待拍|待测|
|Features/WatchNow/WatchNowView.swift|WatchNowView|kinoLiquidGlass 1, buttonStyle 10, sheet 3|直接修改|待拍|待拍|待测|

## 文件清单


- ios/Lgerkino/App/AdaptiveRootView.swift
- ios/Lgerkino/Core/Music/MusicPlayerCoordinator.swift
- ios/Lgerkino/Core/Player/PlayerHUDView.swift
- ios/Lgerkino/DesignSystem/GlassComponents.swift
- ios/Lgerkino/DesignSystem/KinoLiquidGlass.swift
- ios/Lgerkino/DesignSystem/KinoMotionComponents.swift
- ios/Lgerkino/DesignSystem/ThemeTokens.swift
- ios/Lgerkino/Features/Bilibili/BilibiliDetailView.swift
- ios/Lgerkino/Features/Bilibili/BilibiliView.swift
- ios/Lgerkino/Features/Cinema/CinemaView.swift
- ios/Lgerkino/Features/Cinema/VodDetailView.swift
- ios/Lgerkino/Features/CloudFiles/CloudFilesBrowserView.swift
- ios/Lgerkino/Features/Discover/DiscoverDetailView.swift
- ios/Lgerkino/Features/Library/LibraryView.swift
- ios/Lgerkino/Features/Library/OfflineDownloadsView.swift
- ios/Lgerkino/Features/Live/LiveView.swift
- ios/Lgerkino/Features/Music/HandDrawnMusicPrimitives.swift
- ios/Lgerkino/Features/Music/MusicFluidMeshBackdropView.swift
- ios/Lgerkino/Features/Music/MusicLibraryView.swift
- ios/Lgerkino/Features/Music/MusicModeRootView.swift
- ios/Lgerkino/Features/Music/MusicPlayerView.swift
- ios/Lgerkino/Features/Music/MusicSettingsAndAuthViews.swift
- ios/Lgerkino/Features/Search/SearchView.swift
- ios/Lgerkino/Features/WatchNow/WatchNowView.swift
- ios/LgerkinoTests/ArtworkLayoutTests.swift
- ios/LgerkinoTests/MusicCoreTests.swift
- ios/LgerkinoTests/Phase10LiquidGlassAndPainterTests.swift
- ios/LgerkinoTests/Phase14SidebarLayoutTests.swift
