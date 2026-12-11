# 补帧 / 画质增强：实施记录（Round 17，2026-12-11）

对应调研文档：`lgerkino_frame_interpolation_optimization.md`。原文件备份：`_backup_before_smooth_fix/round17_freeze_vt/`。

## 已修：拖动快进后画面停住、声音继续

根因（FFmpeg 内核 + 开启增强时）：
1. 拖动快进后 KSPlayer 有时不发 `.bufferFinished`，App 的 `isBuffering`/`isPlaying` 一直是旧值。
2. 增强层的时钟按这两个标志设速率 → 停在 0。新帧堆在队列里送不上屏，但 `isStarved()` 在"暂停"分支只看是否送过帧，返回"不饿"→ 增强层继续声称接管画面，KSPlayer 跳过自己绘制 → 画面冻住、声音继续。
3. 防冻结看门狗也失效：增强层接管时 KSPlayer 仍对每一帧报"已渲染"，心跳一直在跳；且看门狗要求 `isPlaying && !isBuffering`，标志卡住时根本不工作。
4. 手动暂停 / +10 秒会重置这些标志，所以能恢复。

修复：
- 增强层时钟以 KSPlayer 自己的时钟为准：时钟在走就按播放速率跑（`ingestExternalFrame`）。
- `isStarved()`：时钟显示暂停但队列持续堆积超过 8 帧 → 判定断粮，交还原生画面。
- 心跳：增强层接管时，只有增强层真正把帧送上屏才算心跳（`setFramePresentedHandler`）。
- 看门狗改看引擎真实状态 `player.isPlaying`；真缓冲由"媒体时间是否前进"排除。
- 标志自愈：引擎在播且媒体时间连续前进 3 次回调，自动把 `isBuffering/isPlaying` 纠正过来。

## 调研文档条目状态

| 条目 | 状态 |
|---|---|
| P0 VT 去信号量阻塞：异步、最多 1 对在途、迟到即丢、忙就跳过 | ✅ 已做（`submitAppleMLInterpolation` / `completeAppleMLInterpolation`，真实帧先按栅格入队，补帧回来按 PTS 插入） |
| P0 提前量 0.15→0.40 s；FFmpeg 0.12→0.25 s；断粮阈值 0.3→0.6 s | ✅ |
| P0 单次失败不销毁会话 | ✅ 改为"连续 10 次失败"才停用 |
| P0 按 `maximumDimension` 限制分辨率 | ⏳ 未做：现在仍是 >1080p 不补；需真机查上限后再接 |
| P1 每张源帧只增强一次 | ✅ 部分：补帧期间不再跑 VT 超分（只用 CAS），补出的帧复用真实帧的 CAS/HDR 处理 |
| P1 预制 .metallib / 预热 / `addCompletedHandler` / 零拷贝 | ⏳ 未做 |
| P2 单层显示（`suppressesPlayerRendering`） | ⏳ 未做（代码注释记录过它会让 AVPlayer 反复重播 2 秒，风险最高，需真机回归） |
| P2 目标帧率改为整数倍 60 | ✅ 自适应：默认 30fps；VT 在本片源稳定 <9 ms/对（90 对以上）且设备不发热时自动升 60fps；跟不上（>16 ms 或输出帧率 <80% 目标）立刻退回 30 且本片源不再尝试；60 模式下 30fps 片源也会补到 60 |
| P3 发热分级 | ✅ serious：关超分/锐化/HDR，只留补帧；critical：全部关闭；只有 nominal 才允许 60fps |
| P3 signpost 埋点 | ⏳ 未做 |
| P4 MetalFX Spatial / FSR1 / 去色带 / 码率自动触发 | ⏳ 未做 |
| P5 修 Metal 运动补偿补帧 | ⏳ 未做（仍禁用） |

## 真机验证清单

1. FFmpeg 内核 + 开补帧，连续拖动进度条 10 次：不应再出现画面停住；遥测里若出现"画面冻结#n 已自动恢复"说明看门狗兜底生效。
2. 24fps 片源播放 2 分钟：遥测输出帧率应稳定在 30，若设备够快会升到 60（徽标显示 VT 补帧）。
3. 开着补帧连续播 20 分钟，观察是否因发热自动关掉 HDR/锐化。
