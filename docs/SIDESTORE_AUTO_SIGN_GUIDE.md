# Lgerkino 双端（iPhone + iPad）SideStore 免费自动签名与自动更新手册

本手册适用于 **Windows 电脑 + 免费 Apple ID（0 成本）** 场景。仅第一次安装 SideStore 时需要插数据线连电脑，配置完成后，**iPhone 和 iPad 将永久脱离电脑，后台自动无感续签，并通过你的专属软件源一键更新 Lgerkino**。

---

## 0. 你的专属 SideStore 软件源地址（已上线）

```text
https://raw.githubusercontent.com/lger5933-gif/lgerkino-releases/main/apps.json
```

- 源码仓库 `lger5933-gif/lgerkino` 保持 **私有（Private）**。
- 发布仓库 `lger5933-gif/lgerkino-releases` 为 **公开纯产物仓库**（仅存放 `.ipa`、`icon.png` 和 `apps.json`，不含任何源码）。

---

## 1. 双端核心避坑原则：iPhone 与 iPad 分开使用不同 Apple ID

- **不要**在 iPhone 和 iPad 的 SideStore 中登录同一个免费 Apple ID，否则一台设备续签时会撤销另一台设备的开发证书，导致另一台闪退。
- **正确做法**：准备两个免费 Apple ID（例如主号给 iPhone，另注册一个免费小号给 iPad）。
- **放心提示**：小号**只在 SideStore 登录签名用**，完全不需要退出手机/iPad 系统的 iCloud、App Store 或 Apple Music。

---

## 2. Windows 电脑首次安装 SideStore（iPhone / iPad 各做一次）

### 2.1 Windows 环境准备
1. 从苹果官网下载安装 **非微软商店版** 的 **iTunes** 和 **iCloud**（注意：Microsoft Store 商店版无法被驱动识别，需在 SideStore 官网安装指引页下载经典 exe 安装包）。
2. 在 Windows 安装 **AltServer**（用于把 `SideStore.ipa` 装进手机/iPad）与 **jitterbugpair**（用于生成设备配对文件 `.mobiledevicepairing`），两者均可在 SideStore 官网一键下载：https://sidestore.io/
3. 下载最新的 `SideStore.ipa`（来自 SideStore 官网/GitHub Releases）。

### 2.2 分别给 iPhone 和 iPad 安装（两台设备重复以下 4 步，注意使用不同 Apple ID）
1. 用数据线连接设备并点「信任此电脑」，打开 **设置 → 隐私与安全性 → 开发者模式** 并开启（重启后生效）。
2. 在 Windows 右下角托盘 **按住 `Shift` 键点击 AltServer 图标 → Sideload .ipa → 选择 `SideStore.ipa`**，输入该设备专属的免费 Apple ID 和密码完成安装。
3. 在设备 **设置 → 通用 → VPN 与设备管理** 中信任刚出现的开发者证书。
4. 保持数据线连接且设备解锁在主屏幕，在 Windows 双击运行 `jitterbugpair.exe`，同目录会生成一个 `xxxx.mobiledevicepairing` 文件，将该文件传到对应的 iPhone / iPad「文件」App 中（每台设备必须使用**自己生成的配对文件**，不能混用）。

### 2.3 手机/iPad 首次初始化 SideStore
1. 在 App Store 免费下载安装 **StosVPN**（SideStore 官方推荐的本地回环 VPN，不走外网流量，专门用于本地欺骗 Xcode 签名接口）。
2. 打开 **StosVPN** 点击「Connect（连接）」。
3. 打开 **SideStore**，导入刚才传进来的 `.mobiledevicepairing` 配对文件，在 Settings 中登录该设备对应的免费 Apple ID。
4. 回到 **My Apps** 页面，点一下 **SideStore 自己旁边的「7 DAYS」刷新按钮**，验证能够离线完成自刷新（从此不再需要电脑）。

---

## 3. 订阅软件源并安装 Lgerkino（iPhone / iPad 相同）

1. 确保 **StosVPN** 处于开启状态。
2. 打开 **SideStore → Browse（浏览）→ 右上角 Sources（源）→ 点 `+` 号**。
3. 粘贴你的专属源地址：
   ```text
   https://raw.githubusercontent.com/lger5933-gif/lgerkino-releases/main/apps.json
   ```
4. 订阅成功后进入 **Lgerkino 自用影院源**，点击 **Lgerkino → 免费/安装（FREE）** 即可自动下载并完成签名安装。
5. 以后每次有新版本发布，只需在 SideStore 里点 **更新（UPDATE）**，会自动保留所有本地片源、历史记录、收藏和 B 站登录态，无损覆盖升级。

---

## 4. 配置「快捷指令」全自动后台续签（iPhone / iPad 各配一条）

免费 Apple ID 签名有效期为 7 天，配置下面这条自动化后即可**彻底忘记 7 天限制**：

1. 打开系统自带的 **快捷指令（Shortcuts）App → 底部「自动化」→ 右上角 `+`**。
2. 触发条件选择 **「特定时间」**：
   - 时间：`03:00`（凌晨 3 点，或你通常连 Wi-Fi 充电的时间）
   - 重复：**每周** → 勾选 **周一、周四**（每 3~4 天刷一次，留足 3 天冗余防某晚未连 Wi-Fi）
   - 勾选 **「立即运行」**（关闭「运行时通知」更安静）。
3. 点击「新建空白自动化」，依次添加以下 **4 个动作**：
   1. **获取网络详细信息** → 选「Wi-Fi 的网络名称」（可选，用于判断连着 Wi-Fi 再执行）
   2. **Connect VPN**（来自 **StosVPN**）
   3. **等待** `3 秒`
   4. **Refresh All Apps**（来自 **SideStore**）
   5. **Disconnect VPN**（来自 **StosVPN**）
4. iPhone 和 iPad 各配一次，两台设备从此各自定时无感续签，永不过期。

---

## 5. 开启 GitHub Actions 推送代码后「全自动更新软件源」（仅需 30 秒配置一次）

目前 [ios-build.yml](../.github/workflows/ios-build.yml) 已集成自动发布步骤，只需给私有仓库 `lger5933-gif/lgerkino` 配一个**最小权限 Token**，以后你每次 `git push` 改代码，5 分钟后手机和平板就能在 SideStore 收到新版本提示：

1. 打开 GitHub Fine-Grained Token 创建页：https://github.com/settings/personal-access-tokens/new
2. 填写如下配置：
   - **Token name**：`lgerkino-releases-publisher`
   - **Expiration**：选 `1 year` 或自定义
   - **Repository access**：选择 **Only select repositories** → **只勾选 `lger5933-gif/lgerkino-releases`**（源码仓库完全零额外暴露）
   - **Repository permissions → Contents**：改为 **Read and write**（其余全保持 No access）
3. 点击生成并复制 Token。
4. 打开 `lger5933-gif/lgerkino` 仓库的 **Settings → Secrets and variables → Actions → New repository secret**：
   - **Name**：`RELEASES_REPO_TOKEN`
   - **Secret**：粘贴刚才复制的 Token → 保存。

> **备选方案（不配 Token 也能用）**：随时在 Windows 工作区运行一次 `.\scripts\publish-sidestore-release.ps1`，会自动调用本机已登录的 `gh` 把最新一次 CI 构建同步发布到 SideStore 源。
