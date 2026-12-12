# AI 语音识别字幕实施记录（round 19）

## 做了什么
一部剧完全找不到字幕时，可以直接识别视频里的对白，生成字幕。外文字幕识别出来后，会按 round 18 的翻译设置自动翻成中文，并可双语显示。

入口：全屏播放 › 字幕按钮 ›「音轨 / 字幕」面板 ›「AI 语音识别字幕」。

## 原理
1. **提前读音轨**：`KSAudioSampleReader`（新增在 vendored KSPlayer 里）用 FFmpeg 另开一路，只解码音轨，转成 16 kHz 单声道。它使用和播放器完全相同的地址、请求头、UA 和重连参数，所以 HLS、MP4、MKV、云盘链接、本地代理都能读。引擎是 AVPlayer 还是 FFmpeg 都不影响。
2. **按停顿切段**：每段约 24 秒（苹果）或 28 秒（Whisper），切在最安静的 0.2 秒处，避免把一个词切成两半。完全没声音的段落直接跳过。
3. **识别**：
   - 苹果语音识别（`SFSpeechRecognizer`）：免费。英、日、韩、普通话等语言支持本机识别时就在本机做，不上传声音；其他语言联网识别。
   - Whisper API（兼容 OpenAI `/audio/transcriptions` 接口，`verbose_json` 格式）：更准。会过滤 Whisper 在静音或音乐段常见的“幻觉”句子。
4. **提前量**：会比播放进度提前识别，最多提前约 150 秒；走本地代理的源最多 60 秒。到了上限就暂停，等播放追上再继续。拖动进度条后，会从缺识别的位置接着做，已经识别过的部分不会重复识别。
5. **换集**：同一部剧切到下一集时，可选自动继续识别。

## 改动文件
- 新增 `Vendor/KSPlayer/Sources/KSPlayer/MEPlayer/KSAudioSampleReader.swift`
- 新增 `Lgerkino/Core/Player/SpeechSubtitleGenerator.swift`：识别引擎、切段、断句、调度
- `ExternalSubtitleManager.swift`：新增「生成中」字幕轨（`beginGeneratedTrack` / `appendGeneratedCues` / `trackID`）
- `SubtitleServiceSettings.swift`：新增识别引擎、对白语言、Whisper 接口设置
- `SubtitlePanelView.swift`：新增「AI 语音识别字幕」区块和 Whisper 设置
- `PlayerCoordinator.swift`：新增 `speechAudioSource`
- `PlayerHUDView.swift`、`FullScreenPlayerView.swift`：接入识别；退出全屏时停止识别；换集后可继续识别
- `KeychainStore.swift`：新增 Whisper Key
- `Info.plist`：新增 `NSSpeechRecognitionUsageDescription`
- 新增测试 `LgerkinoTests/Phase19SpeechSubtitleTests.swift`

改动前的备份在 `_backup_speech_20261212/`。

## 已知限制
- 直播流暂不支持。
- 识别时会再下载一份视频流：HLS 分片里音视频在一起，所以流量大约是平时的两倍。
- 本地云盘加速代理被两路同时读取时会不会互相影响，还没在真机上验证。如果播放变卡，请先停止识别。
- 苹果联网识别有频率限制，长时间连续识别可能被限流。
- 只在全屏播放器里提供识别，B 站小窗不支持。
- iOS 26 新出的 SpeechAnalyzer 接口这次没有接入，还是用的旧版语音识别接口。
