# 字幕功能实施记录（round 18）

## 功能
1. **外挂字幕接通**：全屏播放器新增外挂字幕层；小窗播放器（B 站详情页）的字幕按钮打开字幕面板。支持本地文件（SRT / ASS / SSA / VTT）和网络链接，自动识别 UTF-8 / UTF-16 / GBK(GB18030) / Big5 编码。
2. **在线搜字幕**：射手网 assrt.net（中文为主）+ OpenSubtitles.com（多语种）并行搜索。
   - 自动从片名和集数识别「剧名 + 第几季第几集」，例如「繁花 第二季」「第05集」「S01E05」。
   - 「一键匹配中文字幕」：优先选本集的中文字幕；找不到时选外文字幕，然后自动翻译。
   - 配置中心填了 TMDB Token 时，OpenSubtitles 会先用 TMDB 找到原名和编号，中文片名也能搜到。
3. **翻译成中文**：
   - 苹果本机翻译（iOS 18+，免费、离线）。
   - 兼容 OpenAI 格式的大模型接口（DeepSeek / 通义千问 / Kimi / OpenAI / Ollama 等）。
   - 从当前播放位置开始分批翻译，翻好的部分马上显示。显示方式可选原文、译文、双语。
4. **样式与同步**：可调字号、离底部距离、时间轴偏移（±0.5 秒）。
5. **换集处理**：切换剧集时自动清掉上一集的字幕。可选「同一部剧切到下一集时自动匹配字幕」。

## 使用前需要的 Key（都在字幕面板 ›「字幕源与翻译设置」里填写，存放在钥匙串）
| 项目 | 获取方式 | 说明 |
|---|---|---|
| 射手网 Token | assrt.net 注册后，在用户面板查看 | 免费，每分钟 20 次 |
| OpenSubtitles API Key | opensubtitles.com 注册后申请 API consumer | 不登录时每个 IP 每天约 5 次下载 |
| 大模型 API Key | 你用的大模型服务商控制台 | 只在选择「大模型 API」引擎时需要 |

## 改动文件
- `Core/Player/ExternalSubtitleManager.swift`：重写管理器（翻译状态、显示方式、编码识别、语言识别、换集绑定）。解析器原有接口保持不变。
- `Core/Player/OnlineSubtitleSearch.swift`（新增）：查询构造、射手网 / OpenSubtitles 客户端、一键匹配。
- `Core/Player/SubtitleTranslationService.swift`（新增）：大模型翻译、苹果翻译宿主视图。
- `Core/Player/SubtitleServiceSettings.swift`（新增）：Key 与偏好设置。
- `Features/Subtitles/SubtitlePanelView.swift`（新增）：字幕面板 UI。
- `Core/Player/FullScreenPlayerView.swift`：加入字幕层，并按剧集绑定字幕。
- `Core/Player/PlayerHUDView.swift`：「音轨 / 字幕」抽屉里加入字幕面板，图标状态也算上外挂字幕。
- `Features/Bilibili/BilibiliDetailView.swift`：接通小窗字幕按钮。
- `Core/Storage/KeychainStore.swift`：新增 3 个钥匙串键。
- `LgerkinoTests/Phase18SubtitleSearchAndTranslationTests.swift`（新增）：单元测试。

改动前的文件备份在 `_backup_subtitles_20261212/`。

## 已知限制
- 内封字幕轨由播放器内核直接渲染，拿不到文字，暂不支持翻译；需要翻译时请加载外挂字幕。
- 射手网的部分字幕只有压缩包（rar/7z），没有逐个文件的下载链接，这类会跳过。
- 苹果翻译第一次用某个语言时需要下载语言包。如果在字幕抽屉打开的状态下没有弹出下载提示，可以先到系统设置 › App › 翻译里下载。
- 完全没有字幕文件时的「语音识别生成字幕」本轮没有做。
