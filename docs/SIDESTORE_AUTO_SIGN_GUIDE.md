# Lgerkino 双端（iPhone + iPad）SideStore 免费自动签名与自动更新手册

本手册采用 SideStore 官方最新的 **`iloader` + `LocalDevVPN`** 极简方案（**0 成本免费 Apple ID**，无需安装旧版桌面 iCloud、AltServer，也无需手动生成或拷贝配对文件）。仅首次安装 SideStore 时需要插数据线连电脑，配置完成后，**iPhone 和 iPad 将永久脱离电脑，后台自动无感续签，并通过你的专属软件源一键更新 Lgerkino**。

---

## 0. 你的专属 SideStore 软件源地址（已上线）

```text
https://gh-proxy.com/https://raw.githubusercontent.com/lger5933-gif/lgerkino-releases/main/apps.json
```

- 源码仓库 `lger5933-gif/lgerkino` 保持 **私有（Private）**。
- 发布仓库 `lger5933-gif/lgerkino-releases` 为 **公开纯产物仓库**（仅存放 `.ipa`、`icon.png` 和 `apps.json`，不含任何源码）。

---

## 1. 双端核心避坑原则：iPhone 与 iPad 分开使用不同 Apple ID

- **不要**在 iPhone 和 iPad 的 SideStore 中登录同一个免费 Apple ID，否则一台设备续签时会撤销另一台设备的开发证书，导致另一台闪退。
- **正确做法**：准备两个免费 Apple ID（例如主号给 iPhone，另注册一个免费小号给 iPad）。
- **放心提示**：小号**只在 iloader / SideStore 登录签名用**，完全不需要退出手机/iPad 系统的 iCloud、App Store 或 Apple Music。

---

## 2. Windows 首次安装 SideStore（iPhone / iPad 各做一次）

### 2.1 Windows 所需软件（仅 2 个）
1. **iTunes**（提供 `Apple Mobile Device Service` 驱动服务）
2. **iloader**（SideStore 官方桌面伴侣工具，官方发布页：https://github.com/nab138/iloader/releases）

### 2.2 给 iPhone 和 iPad 安装（两台设备分别用不同 Apple ID 重复下面 4 步）
1. 用数据线把设备连上 Windows 电脑，解锁设备并在弹窗中点 **「信任此电脑」**。
2. 在 Windows 打开 **iloader**，登录该设备专属的免费 **Apple ID**，在左侧/顶部选中已连接的设备。
3. 点击 **Install SideStore (Stable)**，等待 `iloader` 自动完成 **SideStore 安装 + 配对文件生成与注入**（全程无需手动操作 `jitterbugpair`）。
4. 在 iPhone / iPad 上完成系统授权：
   - 打开 **设置 → 通用 → VPN 与设备管理**，点击刚出现的开发者账号 → **「信任」**。
   - 打开 **设置 → 隐私与安全性 → 开发者模式** 并开启（如尚未开启，需按提示重启一次）。

### 2.3 手机/iPad 首次初始化 SideStore
1. 在 App Store 免费下载安装 **LocalDevVPN**（SideStore 官方本地回环 VPN，仅用于本地签名通道，不走外网代理流量；老版本曾用名 StosVPN）。
2. 打开 **LocalDevVPN**，点击开关连接（首次会弹窗请求添加 VPN 配置，点「允许」）。
3. 打开 **SideStore**，登录同一台设备对应的免费 Apple ID。
4. 切换到 **My Apps** 页面，点击 **SideStore 旁的 `7 DAYS` 按钮**完成首次离线自刷新——至此永久脱离电脑！

---

## 3. 订阅软件源并安装 Lgerkino（iPhone / iPad 相同）

1. 确保 **LocalDevVPN** 处于连接状态（并连接 Wi-Fi）。
2. 打开 **SideStore → Browse（浏览）→ 右上角 Sources（源）→ 点 `+` 号**。
3. 粘贴你的专属源地址：
   ```text
   https://gh-proxy.com/https://raw.githubusercontent.com/lger5933-gif/lgerkino-releases/main/apps.json
   ```
4. 订阅成功后进入 **Lgerkino 自用影院源**，点击 **Lgerkino → FREE（安装）** 即可自动下载并完成签名安装。
5. 以后每次有新版本发布，只需在 SideStore 里点 **UPDATE（更新）**，会自动保留所有本地片源、历史记录、收藏和 B 站登录态，无损覆盖升级。

---

## 4. 配置「快捷指令」全自动后台续签（iPhone / iPad 各配一条）

免费 Apple ID 签名有效期为 7 天，配置下面这条自动化后即可**彻底忘记 7 天限制**：

1. 打开系统自带的 **快捷指令（Shortcuts）App → 底部「自动化」→ 右上角 `+`**。
2. 触发条件选择 **「特定时间」**：
   - 时间：`03:00`（凌晨 3 点，或你通常连 Wi-Fi 充电的时间）
   - 重复：**每周** → 勾选 **周一、周四**（每 3~4 天刷一次，留足 3 天冗余防某晚未连 Wi-Fi）
   - 勾选 **「立即运行」**（关闭「运行时通知」更安静）。
3. 点击「新建空白自动化」，依次添加以下动作：
   1. **Connect VPN / 开启 VPN**（来自 **LocalDevVPN**）
   2. **等待** `3 秒`
   3. **Refresh All Apps**（来自 **SideStore**）
   4. **Disconnect VPN / 关闭 VPN**（来自 **LocalDevVPN**）
4. iPhone 和 iPad 各配一次，两台设备从此各自定时无感续签，互不干扰。

---

## 5. 开启 GitHub Actions 推送代码后「全自动更新软件源」（仅需 30 秒配置一次）

目前 [ios-build.yml](../.github/workflows/ios-build.yml) 已集成自动发布步骤，只需给私有仓库 `lger5933-gif/lgerkino` 配一个**最小权限 Token**，以后每次 `git push` 改代码，5 分钟后手机和平板就能在 SideStore 收到新版本提示：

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
