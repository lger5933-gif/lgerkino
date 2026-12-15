import Foundation

// MARK: - Cloud Drive & Local Mount Errors

public enum CloudDriveError: Error, LocalizedError, Equatable {
    case credentialRequired(CloudDriveProvider)
    case invalidShareLink(String)
    case invalidCredential(CloudDriveProvider, String)
    case serverError(String)
    case noPlayableVideoFound

    public var errorDescription: String? {
        switch self {
        case .credentialRequired(let provider):
            return "尚未在本地配置「\(provider.displayName)」，请前往「我的 → 配置中心」填写凭证后即可直接播放。"
        case .invalidShareLink(let url):
            return "网盘分享链接格式无效或已失效：\(url)"
        case .invalidCredential(let provider, let detail):
            return "「\(provider.displayName)」凭证无效或已过期：\(detail)"
        case .serverError(let detail):
            return "网盘接口返回异常：\(detail)"
        case .noPlayableVideoFound:
            return "该网盘分享中未找到可播放的视频文件"
        }
    }

    public var missingProvider: CloudDriveProvider? {
        if case .credentialRequired(let p) = self { return p }
        return nil
    }
}

// MARK: - Video Extension & Natural Sort Helpers

public enum CloudMediaFileHelper {
    public static let videoExtensions: Set<String> = [
        "mp4", "mkv", "m3u8", "mov", "ts", "flv", "avi", "webm", "m4v", "wmv", "rmvb", "mpg", "mpeg", "iso"
    ]

    public static func isVideoFilename(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let dot = lower.lastIndex(of: ".") else { return false }
        let ext = String(lower[lower.index(after: dot)...])
        return videoExtensions.contains(ext)
    }

    public static func formatByteSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "" }
        let gb = Double(bytes) / (1024 * 1024 * 1024)
        if gb >= 1.0 { return String(format: "%.2f GB", gb) }
        let mb = Double(bytes) / (1024 * 1024)
        if mb >= 1.0 { return String(format: "%.0f MB", mb) }
        return "\(bytes / 1024) KB"
    }
}

// MARK: - Native On-Device Cloud Drive & Mounted Library Service

/// Fully on-device iOS/iPadOS cloud drive engine (zero PC, zero remote server):
/// - Verifies user cloud drive credentials (Quark / UC / Alipan / 115 / Baidu / 123Pan / Tianyi / Mobile 139)
/// - Expands cloud drive share links into playable episode lists even before login
/// - Resolves direct high-speed stream URLs via user's local Config Center credentials
/// - Browses & plays mounted Alist / OpenList and WebDAV media libraries directly in Cinema
public actor CloudDriveService {
    private static let pcUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) quark-cloud-drive/3.14.2 Chrome/112.0.5615.165 Electron/24.1.3.8 Safari/537.36 Channel/pckk_other_ch"
    private static let ucUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) uc-cloud-drive/2.5.20 Chrome/100.0.4896.160 Electron/18.3.5.4-b478491100 Safari/537.36 Channel/pckk_other_ch"
    private static let webUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    private let session: URLSession

    // Cached Alipan access tokens keyed by refreshToken
    private var alipanTokenCache: [String: (accessToken: String, driveId: String, expiresAt: Date)] = [:]
    // Cached Alist JWT tokens keyed by serverURL::username
    private var alistTokenCache: [String: (token: String, expiresAt: Date)] = [:]
    // Cached transfer folder IDs for Quark/UC (`provider::cookieHash -> folderFid`)
    private var tempFolderCache: [String: String] = [:]
    // Cached saved file IDs (`provider::shareId::fileId -> savedFid`) so re-opening / switching engines skips transfer
    private var savedFileFidCache: [String: String] = [:]

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - 1. Credential Verification (Config Center Live Check)

    public func verifyCredential(_ cred: CloudDriveCredential) async throws -> String {
        let token = cred.cookieOrToken.trimmingCharacters(in: .whitespacesAndNewlines)
        switch cred.provider {
        case .quark:
            guard !token.isEmpty else { throw CloudDriveError.credentialRequired(.quark) }
            guard let url = URL(string: "https://drive-pc.quark.cn/1/clouddrive/member?pr=ucpro&fr=pc&fetch_subscribe=true&_ch=home") else {
                throw CloudDriveError.serverError("地址无效")
            }
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.setValue(token, forHTTPHeaderField: "Cookie")
            req.setValue("https://pan.quark.cn/", forHTTPHeaderField: "Referer")
            req.setValue(Self.pcUA, forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            guard (200..<300).contains(code),
                  let json = Self.jsonDict(data),
                  let dataObj = json["data"] as? [String: Any] else {
                throw CloudDriveError.invalidCredential(.quark, "HTTP \(code)，请确认 Cookie 包含有效的 __pus")
            }
            let memberType = (dataObj["member_type"] as? String) ?? "普通用户"
            let totalCap = Self.int64Value(dataObj["total_capacity"]) ?? 0
            let capNote = totalCap > 0 ? " · 容量 \(CloudMediaFileHelper.formatByteSize(totalCap))" : ""
            return "夸克已连接（\(memberType)\(capNote)）"

        case .uc:
            guard !token.isEmpty else { throw CloudDriveError.credentialRequired(.uc) }
            guard let url = URL(string: "https://pc-api.uc.cn/1/clouddrive/member?pr=UCBrowser&fr=pc") else {
                throw CloudDriveError.serverError("地址无效")
            }
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.setValue(token, forHTTPHeaderField: "Cookie")
            req.setValue("https://drive.uc.cn/", forHTTPHeaderField: "Referer")
            req.setValue(Self.ucUA, forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            guard (200..<300).contains(code),
                  let json = Self.jsonDict(data),
                  let dataObj = json["data"] as? [String: Any] else {
                throw CloudDriveError.invalidCredential(.uc, "HTTP \(code)，请检查 UC 网盘 Cookie")
            }
            let memberType = (dataObj["member_type"] as? String) ?? "已登录"
            return "UC 网盘已连接（\(memberType)）"

        case .alipan:
            guard !token.isEmpty else { throw CloudDriveError.credentialRequired(.alipan) }
            let (_, _, nick) = try await fetchAlipanAccessToken(refreshToken: token, forceRefresh: true)
            return nick.isEmpty ? "阿里云盘 Token 有效" : "阿里云盘已连接（\(nick)）"

        case .cloud115:
            guard !token.isEmpty else { throw CloudDriveError.credentialRequired(.cloud115) }
            guard let url = URL(string: "https://my.115.com/?ct=ajax&ac=nav") else {
                throw CloudDriveError.serverError("地址无效")
            }
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.setValue(token, forHTTPHeaderField: "Cookie")
            req.setValue("https://115.com/", forHTTPHeaderField: "Referer")
            req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            guard (200..<300).contains(code),
                  let json = Self.jsonDict(data),
                  let state = json["state"] as? Bool, state else {
                throw CloudDriveError.invalidCredential(.cloud115, "请检查 UID / CID / SEID Cookie 是否过期")
            }
            let userName = (json["data"] as? [String: Any])?["user_name"] as? String ?? "已登录"
            return "115 网盘已连接（\(userName)）"

        case .baidu:
            guard !token.isEmpty else { throw CloudDriveError.credentialRequired(.baidu) }
            guard let url = URL(string: "https://pan.baidu.com/rest/2.0/xpan/nas?method=uinfo") else {
                throw CloudDriveError.serverError("地址无效")
            }
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.setValue(token, forHTTPHeaderField: "Cookie")
            req.setValue("https://pan.baidu.com/", forHTTPHeaderField: "Referer")
            req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            guard (200..<300).contains(code),
                  let json = Self.jsonDict(data),
                  (Self.intValue(json["errno"]) ?? -1) == 0 else {
                throw CloudDriveError.invalidCredential(.baidu, "请检查 BDUSS / STOKEN 是否有效")
            }
            let nick = (json["baidu_name"] as? String) ?? (json["netdisk_name"] as? String) ?? "已登录"
            return "百度网盘已连接（\(nick)）"

        case .pan123:
            if !token.isEmpty {
                return "123 云盘 Token 已保存"
            }
            let acc = cred.account.trimmingCharacters(in: .whitespacesAndNewlines)
            let pwd = cred.password.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !acc.isEmpty && !pwd.isEmpty else {
                throw CloudDriveError.credentialRequired(.pan123)
            }
            let signedToken = try await signIn123Pan(account: acc, password: pwd)
            return signedToken.isEmpty ? "123 云盘账号校验失败" : "123 云盘账号登录校验通过"

        case .tianyi:
            if !token.isEmpty || (!cred.account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !cred.password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                return "天翼云盘凭证已保存就绪"
            }
            throw CloudDriveError.credentialRequired(.tianyi)

        case .mobile139:
            guard !token.isEmpty else { throw CloudDriveError.credentialRequired(.mobile139) }
            return "移动云盘凭证已保存就绪"
        }
    }

    // MARK: - 2. Cloud Share Link Expansion (Browse Episodes Even Without Login!)

    /// Expands a cloud drive share link into individual video episodes.
    /// Works even when the user has not configured credentials yet (for Quark / UC / Alipan / 123Pan / Tianyi),
    /// ensuring movie detail pages always open and display episodes cleanly.
    public func expandShareLink(_ link: CloudShareLink, credential: CloudDriveCredential?) async throws -> [EpisodeItem] {
        switch link.provider {
        case .quark:
            return try await expandQuarkOrUCShare(link: link, isUC: false, cookie: credential?.cookieOrToken ?? "")
        case .uc:
            return try await expandQuarkOrUCShare(link: link, isUC: true, cookie: credential?.cookieOrToken ?? "")
        case .alipan:
            return try await expandAlipanShare(link: link)
        case .pan123:
            return try await expand123PanShare(link: link)
        case .tianyi:
            return try await expandTianyiShare(link: link)
        case .cloud115, .mobile139, .baidu:
            let token = CloudPanPlayToken(
                provider: link.provider,
                shareId: link.shareId,
                fileName: "\(link.provider.displayName)分享",
                passcode: link.passcode ?? "",
                directURL: link.originalURL
            )
            return [EpisodeItem(name: "\(link.provider.shortName)原画播放", url: token.encodedURLString, index: 0)]
        }
    }

    // MARK: - 3. On-Device Play URL Resolution (Requires Local Config Center Credentials)

    public func resolvePlayURL(rawURL: String, config: CloudDriveMountConfig) async throws -> PlayUrlResult {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)

        // Case A: Structured `cloudpan://` token produced by `expandShareLink`
        if let token = CloudPanPlayToken.parse(trimmed) {
            return try await resolveCloudPanToken(token, config: config)
        }

        // Case B: Raw cloud drive share URL (e.g. `https://pan.quark.cn/s/...` or `push://...`)
        if let shareLink = CloudShareLink.parse(urlString: trimmed) {
            let cred = config.credential(for: shareLink.provider)
            let episodes = try await expandShareLink(shareLink, credential: cred)
            guard let first = episodes.first, let firstToken = CloudPanPlayToken.parse(first.url) else {
                throw CloudDriveError.noPlayableVideoFound
            }
            return try await resolveCloudPanToken(firstToken, config: config)
        }

        throw CloudDriveError.invalidShareLink(trimmed)
    }

    private func resolveCloudPanToken(_ token: CloudPanPlayToken, config: CloudDriveMountConfig) async throws -> PlayUrlResult {
        let cred = config.credential(for: token.provider)

        switch token.provider {
        case .quark:
            guard cred.isConfigured else { throw CloudDriveError.credentialRequired(.quark) }
            return try await resolveQuarkOrUCPlayURL(token: token, isUC: false, cred: cred)

        case .uc:
            guard cred.isConfigured else { throw CloudDriveError.credentialRequired(.uc) }
            return try await resolveQuarkOrUCPlayURL(token: token, isUC: true, cred: cred)

        case .alipan:
            guard cred.isConfigured else { throw CloudDriveError.credentialRequired(.alipan) }
            return try await resolveAlipanPlayURL(token: token, cred: cred)

        case .pan123:
            return try await resolve123PanPlayURL(token: token, cred: cred)

        case .tianyi:
            return try await resolveTianyiPlayURL(token: token, cred: cred)

        case .cloud115, .mobile139, .baidu:
            guard cred.isConfigured else { throw CloudDriveError.credentialRequired(token.provider) }
            if !token.directURL.isEmpty && CloudMediaFileHelper.isVideoFilename(token.directURL) {
                return PlayUrlResult(
                    url: token.directURL,
                    headers: ["Cookie": cred.cookieOrToken, "User-Agent": Self.webUA]
                )
            }
            throw CloudDriveError.serverError("「\(token.provider.displayName)」该分享链接需要通过 Alist / OpenList 或 WebDAV 挂载播放，请在「配置中心 → 挂载片库」添加你的 Alist/WebDAV 网关。")
        }
    }

    // MARK: - Quark & UC Implementation

    private func expandQuarkOrUCShare(link: CloudShareLink, isUC: Bool, cookie: String) async throws -> [EpisodeItem] {
        let apiBase = isUC ? "https://pc-api.uc.cn/1/clouddrive" : "https://drive-pc.quark.cn/1/clouddrive"
        let pr = isUC ? "UCBrowser" : "ucpro"
        let referer = isUC ? "https://drive.uc.cn/" : "https://pan.quark.cn/"
        let ua = isUC ? Self.ucUA : Self.pcUA

        // Step 1: Exchange pwd_id + passcode for stoken
        guard let tokenURL = URL(string: "\(apiBase)/share/sharepage/token?pr=\(pr)&fr=pc") else {
            throw CloudDriveError.invalidShareLink(link.originalURL)
        }
        var tokenReq = URLRequest(url: tokenURL, timeoutInterval: 10)
        tokenReq.httpMethod = "POST"
        tokenReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        tokenReq.setValue(referer, forHTTPHeaderField: "Referer")
        tokenReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        if !cookie.isEmpty { tokenReq.setValue(cookie, forHTTPHeaderField: "Cookie") }
        let tokenPayload: [String: Any] = ["pwd_id": link.shareId, "passcode": link.passcode ?? ""]
        tokenReq.httpBody = try JSONSerialization.data(withJSONObject: tokenPayload)

        let (tokData, _) = try await session.data(for: tokenReq)
        guard let tokJSON = Self.jsonDict(tokData),
              let dataObj = tokJSON["data"] as? [String: Any],
              let stoken = dataObj["stoken"] as? String, !stoken.isEmpty else {
            let msg = (Self.jsonDict(tokData)?["message"] as? String) ?? "分享可能已失效或需要提取码"
            throw CloudDriveError.serverError(msg)
        }

        // Step 2: BFS traverse up to 2 folder depths to collect video files
        var collected: [(name: String, fid: String, shareFidToken: String, size: Int64)] = []
        var queue: [(pdirFid: String, depth: Int)] = [("0", 0)]
        var visitedDirs = 0

        while !queue.isEmpty && visitedDirs < 6 && collected.count < 120 {
            let (pdirFid, depth) = queue.removeFirst()
            visitedDirs += 1

            var comps = URLComponents(string: "\(apiBase)/share/sharepage/detail")
            comps?.queryItems = [
                URLQueryItem(name: "pr", value: pr),
                URLQueryItem(name: "fr", value: "pc"),
                URLQueryItem(name: "pwd_id", value: link.shareId),
                URLQueryItem(name: "stoken", value: stoken),
                URLQueryItem(name: "pdir_fid", value: pdirFid),
                URLQueryItem(name: "force", value: "0"),
                URLQueryItem(name: "_page", value: "1"),
                URLQueryItem(name: "_size", value: "100"),
                URLQueryItem(name: "_sort", value: "file_type:asc,file_name:asc")
            ]
            guard let detailURL = comps?.url else { continue }
            var dReq = URLRequest(url: detailURL, timeoutInterval: 10)
            dReq.setValue(referer, forHTTPHeaderField: "Referer")
            dReq.setValue(ua, forHTTPHeaderField: "User-Agent")
            if !cookie.isEmpty { dReq.setValue(cookie, forHTTPHeaderField: "Cookie") }

            guard let (dData, _) = try? await session.data(for: dReq),
                  let dJSON = Self.jsonDict(dData),
                  let list = (dJSON["data"] as? [String: Any])?["list"] as? [[String: Any]] else {
                continue
            }

            for item in list {
                let fid = Self.stringValue(item["fid"]) ?? ""
                let fileName = Self.stringValue(item["file_name"]) ?? ""
                let isDir = (item["dir"] as? Bool) ?? ((Self.intValue(item["file_type"]) ?? 1) == 0)
                guard !fid.isEmpty, !fileName.isEmpty else { continue }

                if isDir {
                    if depth < 2 {
                        queue.append((fid, depth + 1))
                    }
                } else if CloudMediaFileHelper.isVideoFilename(fileName) {
                    let shareToken = Self.stringValue(item["share_fid_token"]) ?? ""
                    let size = Self.int64Value(item["size"]) ?? 0
                    collected.append((fileName, fid, shareToken, size))
                }
            }
        }

        let sorted = collected.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        return sorted.enumerated().map { idx, file in
            let sizeTag = file.size > 0 ? " [\(CloudMediaFileHelper.formatByteSize(file.size))]" : ""
            let displayName = Self.stripExtension(file.name) + sizeTag
            let token = CloudPanPlayToken(
                provider: isUC ? .uc : .quark,
                shareId: link.shareId,
                stoken: stoken,
                fileId: file.fid,
                fileToken: file.shareFidToken,
                fileName: file.name,
                passcode: link.passcode ?? "",
                directURL: link.originalURL
            )
            return EpisodeItem(name: displayName, url: token.encodedURLString, index: idx)
        }
    }

    private func resolveQuarkOrUCPlayURL(token: CloudPanPlayToken, isUC: Bool, cred: CloudDriveCredential) async throws -> PlayUrlResult {
        let cookie = cred.cookieOrToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cookie.isEmpty else { throw CloudDriveError.credentialRequired(isUC ? .uc : .quark) }

        let apiBase = isUC ? "https://pc-api.uc.cn/1/clouddrive" : "https://drive-pc.quark.cn/1/clouddrive"
        let pr = isUC ? "UCBrowser" : "ucpro"
        let referer = isUC ? "https://drive.uc.cn/" : "https://pan.quark.cn/"
        let ua = isUC ? Self.ucUA : Self.pcUA

        let origin = isUC ? "https://drive.uc.cn" : "https://pan.quark.cn"
        let savedCacheKey = "\(isUC ? "uc" : "quark")::\(token.shareId)::\(token.fileId)::\(cookie.prefix(16))"

        func makePlayHeaders(cookieValue: String) -> [String: String] {
            [
                "Cookie": cookieValue,
                "Referer": referer,
                "Origin": origin,
                "User-Agent": ua
            ]
        }

        // Fast path: reuse previously transferred fid so re-opening or switching engine skips save + polling (~1s faster!)
        if let cachedFid = savedFileFidCache[savedCacheKey], !cachedFid.isEmpty {
            if cred.preferredQuality == "原画" || cred.preferredQuality == "4K" {
                if let dl = try? await fetchQuarkOrUCDownloadURL(
                    apiBase: apiBase, pr: pr, referer: referer, origin: origin, ua: ua, cookie: cookie, fid: cachedFid
                ), !dl.url.isEmpty {
                    return PlayUrlResult(url: dl.url, headers: makePlayHeaders(cookieValue: dl.mergedCookie))
                }
            }
            if let hls = try? await fetchQuarkOrUCTranscodeURL(
                apiBase: apiBase, pr: pr, referer: referer, origin: origin, ua: ua, cookie: cookie, fid: cachedFid
            ), !hls.url.isEmpty {
                return PlayUrlResult(url: hls.url, headers: makePlayHeaders(cookieValue: hls.mergedCookie))
            }
            savedFileFidCache.removeValue(forKey: savedCacheKey)
        }

        // Ensure we have a transfer folder in user's drive (never block startup on old-file cleanup)
        let folderName = cred.transferFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Lgerkino"
            : cred.transferFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderFid = try await ensureQuarkOrUCTempFolder(
            apiBase: apiBase, pr: pr, referer: referer, ua: ua,
            cookie: cookie, folderName: folderName
        )

        // Save shared file into transfer folder
        guard let saveURL = URL(string: "\(apiBase)/share/sharepage/save?pr=\(pr)&fr=pc") else {
            throw CloudDriveError.serverError("转存地址构造失败")
        }
        var saveReq = URLRequest(url: saveURL, timeoutInterval: 12)
        saveReq.httpMethod = "POST"
        saveReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        saveReq.setValue(cookie, forHTTPHeaderField: "Cookie")
        saveReq.setValue(referer, forHTTPHeaderField: "Referer")
        saveReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        let saveBody: [String: Any] = [
            "fid_list": [token.fileId],
            "fid_token_list": [token.fileToken],
            "to_pdir_fid": folderFid,
            "pwd_id": token.shareId,
            "stoken": token.stoken,
            "pdir_fid": "0",
            "scene": "link"
        ]
        saveReq.httpBody = try JSONSerialization.data(withJSONObject: saveBody)

        let (saveData, saveResp) = try await session.data(for: saveReq)
        let saveCode = (saveResp as? HTTPURLResponse)?.statusCode ?? -1
        if saveCode == 401 || saveCode == 403 {
            throw CloudDriveError.invalidCredential(isUC ? .uc : .quark, "登录状态已失效，请重新复制 Cookie")
        }
        guard let saveJSON = Self.jsonDict(saveData),
              let saveDataObj = saveJSON["data"] as? [String: Any],
              let taskId = Self.stringValue(saveDataObj["task_id"]), !taskId.isEmpty else {
            let msg = (Self.jsonDict(saveData)?["message"] as? String) ?? "转存失败，请检查网盘空间与 Cookie"
            throw CloudDriveError.serverError(msg)
        }

        // Ultra-fast adaptive poll until saved_fids are ready (60ms -> 120ms -> 220ms)
        var savedFid = ""
        for attempt in 0..<14 {
            if attempt > 0 {
                let delayNs: UInt64 = attempt <= 2 ? 60_000_000 : (attempt <= 6 ? 120_000_000 : 220_000_000)
                try? await Task.sleep(nanoseconds: delayNs)
            }
            guard let taskURL = URL(string: "\(apiBase)/task?pr=\(pr)&fr=pc&task_id=\(taskId)&retry_index=\(attempt)") else {
                continue
            }
            var tReq = URLRequest(url: taskURL, timeoutInterval: 8)
            tReq.setValue(cookie, forHTTPHeaderField: "Cookie")
            tReq.setValue(referer, forHTTPHeaderField: "Referer")
            tReq.setValue(ua, forHTTPHeaderField: "User-Agent")

            if let (tData, _) = try? await session.data(for: tReq),
               let tJSON = Self.jsonDict(tData),
               let tObj = tJSON["data"] as? [String: Any] {
                if let saveAs = tObj["save_as"] as? [String: Any],
                   let topFids = saveAs["save_as_top_fids"] as? [String],
                   let first = topFids.first, !first.isEmpty {
                    savedFid = first
                    break
                }
                if (Self.intValue(tObj["status"]) ?? 0) == 2 {
                    break
                }
            }
        }

        guard !savedFid.isEmpty else {
            throw CloudDriveError.serverError("转存任务超时，请稍后重试")
        }
        savedFileFidCache[savedCacheKey] = savedFid

        // Clean up older temporary transfers asynchronously AFTER playback URL resolution starts (excluding current file)
        if cred.autoCleanTempFiles && folderFid != "0" {
            let activeFid = savedFid
            Task.detached(priority: .utility) { [weak self] in
                await self?.clearQuarkOrUCFolder(
                    apiBase: apiBase,
                    pr: pr,
                    referer: referer,
                    ua: ua,
                    cookie: cookie,
                    folderFid: folderFid,
                    excludeFid: activeFid
                )
            }
        }

        // Prefer direct raw download URL when user prefers 原画/4K
        if cred.preferredQuality == "原画" || cred.preferredQuality == "4K" {
            if let dl = try? await fetchQuarkOrUCDownloadURL(
                apiBase: apiBase, pr: pr, referer: referer, origin: origin, ua: ua, cookie: cookie, fid: savedFid
            ), !dl.url.isEmpty {
                return PlayUrlResult(url: dl.url, headers: makePlayHeaders(cookieValue: dl.mergedCookie))
            }
        }

        // Fallback to transcoded HLS play URL (`/file/v2/play`)
        if let hls = try? await fetchQuarkOrUCTranscodeURL(
            apiBase: apiBase, pr: pr, referer: referer, origin: origin, ua: ua, cookie: cookie, fid: savedFid
        ), !hls.url.isEmpty {
            return PlayUrlResult(url: hls.url, headers: makePlayHeaders(cookieValue: hls.mergedCookie))
        }

        // Last attempt: raw download URL even if preferredQuality was lower
        if let dl = try? await fetchQuarkOrUCDownloadURL(
            apiBase: apiBase, pr: pr, referer: referer, origin: origin, ua: ua, cookie: cookie, fid: savedFid
        ), !dl.url.isEmpty {
            return PlayUrlResult(url: dl.url, headers: makePlayHeaders(cookieValue: dl.mergedCookie))
        }

        throw CloudDriveError.serverError("未获取到有效播放直链，请检查网盘 Cookie 权限或稍后重试")
    }

    private func ensureQuarkOrUCTempFolder(
        apiBase: String,
        pr: String,
        referer: String,
        ua: String,
        cookie: String,
        folderName: String
    ) async throws -> String {
        let cacheKey = "\(apiBase)::\(folderName)::\(cookie.prefix(24))"
        if let cachedFid = tempFolderCache[cacheKey] {
            return cachedFid
        }

        // List root directory to find existing transfer folder
        if let sortURL = URL(string: "\(apiBase)/file/sort?pr=\(pr)&fr=pc&pdir_fid=0&_page=1&_size=100&_fetch_total=1") {
            var req = URLRequest(url: sortURL, timeoutInterval: 10)
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
            req.setValue(referer, forHTTPHeaderField: "Referer")
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            if let (data, _) = try? await session.data(for: req),
               let json = Self.jsonDict(data),
               let list = (json["data"] as? [String: Any])?["list"] as? [[String: Any]] {
                for item in list {
                    let isDir = (item["dir"] as? Bool) ?? false
                    let name = Self.stringValue(item["file_name"]) ?? ""
                    let fid = Self.stringValue(item["fid"]) ?? ""
                    if isDir && name == folderName && !fid.isEmpty {
                        tempFolderCache[cacheKey] = fid
                        return fid
                    }
                }
            }
        }

        // Create folder
        guard let mkURL = URL(string: "\(apiBase)/file?pr=\(pr)&fr=pc") else { return "0" }
        var mkReq = URLRequest(url: mkURL, timeoutInterval: 10)
        mkReq.httpMethod = "POST"
        mkReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        mkReq.setValue(cookie, forHTTPHeaderField: "Cookie")
        mkReq.setValue(referer, forHTTPHeaderField: "Referer")
        mkReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        let mkBody: [String: Any] = ["pdir_fid": "0", "file_name": folderName, "dir_path": "", "dir_init_lock": false]
        mkReq.httpBody = try? JSONSerialization.data(withJSONObject: mkBody)

        if let (mkData, _) = try? await session.data(for: mkReq),
           let mkJSON = Self.jsonDict(mkData),
           let fid = Self.stringValue((mkJSON["data"] as? [String: Any])?["fid"]), !fid.isEmpty {
            tempFolderCache[cacheKey] = fid
            return fid
        }
        return "0"
    }

    private func clearQuarkOrUCFolder(
        apiBase: String,
        pr: String,
        referer: String,
        ua: String,
        cookie: String,
        folderFid: String,
        excludeFid: String? = nil
    ) async {
        guard let listURL = URL(string: "\(apiBase)/file/sort?pr=\(pr)&fr=pc&pdir_fid=\(folderFid)&_page=1&_size=50") else { return }
        var listReq = URLRequest(url: listURL, timeoutInterval: 6)
        listReq.setValue(cookie, forHTTPHeaderField: "Cookie")
        listReq.setValue(referer, forHTTPHeaderField: "Referer")
        listReq.setValue(ua, forHTTPHeaderField: "User-Agent")

        guard let (data, _) = try? await session.data(for: listReq),
              let json = Self.jsonDict(data),
              let list = (json["data"] as? [String: Any])?["list"] as? [[String: Any]] else { return }
        let fids = list.compactMap { Self.stringValue($0["fid"]) }.filter { !$0.isEmpty && $0 != excludeFid }
        guard fids.count >= 5, let delURL = URL(string: "\(apiBase)/file/delete?pr=\(pr)&fr=pc") else { return }

        var delReq = URLRequest(url: delURL, timeoutInterval: 6)
        delReq.httpMethod = "POST"
        delReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        delReq.setValue(cookie, forHTTPHeaderField: "Cookie")
        delReq.setValue(referer, forHTTPHeaderField: "Referer")
        delReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        let body: [String: Any] = ["action_type": 2, "filelist": fids, "exclude_fids": excludeFid.map { [$0] } ?? []]
        delReq.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await session.data(for: delReq)
    }

    /// Merges refreshed `Set-Cookie` values (such as Quark's `__puus` download auth token) into a Cookie header string.
    public static func mergeCookiePairs(base: String, updates: [String: String]) -> String {
        guard !updates.isEmpty else { return base }
        var orderedKeys: [String] = []
        var map: [String: String] = [:]

        for part in base.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            let val = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            if map[key] == nil { orderedKeys.append(key) }
            map[key] = val
        }

        for (k, v) in updates where !k.isEmpty && !v.isEmpty {
            if map[k] == nil { orderedKeys.append(k) }
            map[k] = v
        }

        return orderedKeys.compactMap { key in
            guard let val = map[key] else { return nil }
            return "\(key)=\(val)"
        }.joined(separator: "; ")
    }

    private static func mergedResponseCookie(base: String, response: URLResponse, url: URL) -> String {
        var updates: [String: String] = [:]
        if let http = response as? HTTPURLResponse {
            var headerFields: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let ks = k as? String, let vs = v as? String {
                    headerFields[ks] = vs
                }
            }
            for c in HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url) {
                updates[c.name] = c.value
            }
        }
        if let stored = HTTPCookieStorage.shared.cookies(for: url) {
            for c in stored where c.name == "__puus" || c.name == "__pus" {
                if updates[c.name] == nil {
                    updates[c.name] = c.value
                }
            }
        }
        return mergeCookiePairs(base: base, updates: updates)
    }

    private func fetchQuarkOrUCDownloadURL(
        apiBase: String,
        pr: String,
        referer: String,
        origin: String,
        ua: String,
        cookie: String,
        fid: String
    ) async throws -> (url: String, mergedCookie: String)? {
        guard let url = URL(string: "\(apiBase)/file/download?pr=\(pr)&fr=pc&uc_param_str=") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.setValue(origin, forHTTPHeaderField: "Origin")
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["fids": [fid]])

        let (data, resp) = try await session.data(for: req)
        guard let json = Self.jsonDict(data),
              let list = json["data"] as? [[String: Any]],
              let first = list.first,
              let dl = Self.stringValue(first["download_url"]),
              dl.lowercased().hasPrefix("http") else {
            return nil
        }
        let refreshedCookie = Self.mergedResponseCookie(base: cookie, response: resp, url: url)
        return (dl, refreshedCookie)
    }

    private func fetchQuarkOrUCTranscodeURL(
        apiBase: String,
        pr: String,
        referer: String,
        origin: String,
        ua: String,
        cookie: String,
        fid: String
    ) async throws -> (url: String, mergedCookie: String)? {
        guard let url = URL(string: "\(apiBase)/file/v2/play?pr=\(pr)&fr=pc&uc_param_str=") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.setValue(origin, forHTTPHeaderField: "Origin")
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "fid": fid,
            "resolutions": "normal,low,high,super,2k,4k",
            "supports": "fmp4,m3u8"
        ])

        let (data, resp) = try await session.data(for: req)
        guard let json = Self.jsonDict(data),
              let dataObj = json["data"] as? [String: Any],
              let videoList = dataObj["video_list"] as? [[String: Any]] else {
            return nil
        }
        let refreshedCookie = Self.mergedResponseCookie(base: cookie, response: resp, url: url)
        // Pick highest resolution video with a valid URL
        for v in videoList.reversed() {
            if let info = v["video_info"] as? [String: Any],
               let u = Self.stringValue(info["url"]), u.lowercased().hasPrefix("http") {
                return (u, refreshedCookie)
            }
        }
        return nil
    }

    // MARK: - Alipan (阿里云盘) Implementation

    private func fetchAlipanAccessToken(refreshToken: String, forceRefresh: Bool = false) async throws -> (accessToken: String, driveId: String, nickName: String) {
        if !forceRefresh, let cached = alipanTokenCache[refreshToken], cached.expiresAt > Date() {
            return (cached.accessToken, cached.driveId, "")
        }
        guard let url = URL(string: "https://auth.aliyundrive.com/v2/account/token") else {
            throw CloudDriveError.serverError("阿里云盘认证地址无效")
        }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ])
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code),
              let json = Self.jsonDict(data),
              let accessToken = Self.stringValue(json["access_token"]), !accessToken.isEmpty else {
            let msg = (Self.jsonDict(data)?["message"] as? String) ?? "HTTP \(code)"
            throw CloudDriveError.invalidCredential(.alipan, msg)
        }
        let driveId = Self.stringValue(json["default_drive_id"]) ?? Self.stringValue(json["resource_drive_id"]) ?? ""
        let nick = Self.stringValue(json["nick_name"]) ?? Self.stringValue(json["user_name"]) ?? ""
        let expiresIn = Double(Self.intValue(json["expires_in"]) ?? 7200)
        alipanTokenCache[refreshToken] = (accessToken, driveId, Date().addingTimeInterval(max(300, expiresIn - 300)))
        return (accessToken, driveId, nick)
    }

    private func expandAlipanShare(link: CloudShareLink) async throws -> [EpisodeItem] {
        guard let tokURL = URL(string: "https://api.aliyundrive.com/v2/share_link/get_share_token") else {
            throw CloudDriveError.invalidShareLink(link.originalURL)
        }
        var tokReq = URLRequest(url: tokURL, timeoutInterval: 10)
        tokReq.httpMethod = "POST"
        tokReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        tokReq.setValue("https://www.alipan.com/", forHTTPHeaderField: "Referer")
        tokReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "share_id": link.shareId,
            "share_pwd": link.passcode ?? ""
        ])
        let (tokData, _) = try await session.data(for: tokReq)
        guard let tokJSON = Self.jsonDict(tokData),
              let shareToken = Self.stringValue(tokJSON["share_token"]), !shareToken.isEmpty else {
            let msg = (Self.jsonDict(tokData)?["message"] as? String) ?? "阿里云盘分享已失效或需要提取码"
            throw CloudDriveError.serverError(msg)
        }

        var collected: [(name: String, fileId: String, size: Int64)] = []
        var queue: [(parentId: String, depth: Int)] = [("root", 0)]
        var visited = 0

        while !queue.isEmpty && visited < 6 && collected.count < 120 {
            let (parentId, depth) = queue.removeFirst()
            visited += 1

            guard let listURL = URL(string: "https://api.aliyundrive.com/adrive/v2/file/list_by_share") else { continue }
            var req = URLRequest(url: listURL, timeoutInterval: 10)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(shareToken, forHTTPHeaderField: "x-share-token")
            req.setValue("https://www.alipan.com/", forHTTPHeaderField: "Referer")
            req.httpBody = try? JSONSerialization.data(withJSONObject: [
                "share_id": link.shareId,
                "parent_file_id": parentId,
                "limit": 100,
                "order_by": "name",
                "order_direction": "ASC"
            ])

            guard let (data, _) = try? await session.data(for: req),
                  let json = Self.jsonDict(data),
                  let items = json["items"] as? [[String: Any]] else {
                continue
            }

            for item in items {
                let fid = Self.stringValue(item["file_id"]) ?? ""
                let name = Self.stringValue(item["name"]) ?? ""
                let type = Self.stringValue(item["type"]) ?? ""
                guard !fid.isEmpty, !name.isEmpty else { continue }
                if type == "folder" {
                    if depth < 2 { queue.append((fid, depth + 1)) }
                } else if CloudMediaFileHelper.isVideoFilename(name) {
                    collected.append((name, fid, Self.int64Value(item["size"]) ?? 0))
                }
            }
        }

        let sorted = collected.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return sorted.enumerated().map { idx, file in
            let sizeTag = file.size > 0 ? " [\(CloudMediaFileHelper.formatByteSize(file.size))]" : ""
            let tok = CloudPanPlayToken(
                provider: .alipan,
                shareId: link.shareId,
                stoken: shareToken,
                fileId: file.fileId,
                fileName: file.name,
                passcode: link.passcode ?? "",
                directURL: link.originalURL
            )
            return EpisodeItem(name: Self.stripExtension(file.name) + sizeTag, url: tok.encodedURLString, index: idx)
        }
    }

    private func resolveAlipanPlayURL(token: CloudPanPlayToken, cred: CloudDriveCredential) async throws -> PlayUrlResult {
        let refreshToken = cred.cookieOrToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !refreshToken.isEmpty else { throw CloudDriveError.credentialRequired(.alipan) }
        let (accessToken, _, _) = try await fetchAlipanAccessToken(refreshToken: refreshToken)

        let headers: [String: String] = [
            "Referer": "https://www.alipan.com/",
            "User-Agent": Self.webUA
        ]

        // 1. Try direct share download link first
        if let dlURL = URL(string: "https://api.aliyundrive.com/v2/file/get_share_link_download_url") {
            var req = URLRequest(url: dlURL, timeoutInterval: 10)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue(token.stoken, forHTTPHeaderField: "x-share-token")
            req.httpBody = try? JSONSerialization.data(withJSONObject: [
                "share_id": token.shareId,
                "file_id": token.fileId,
                "expire_sec": 600
            ])
            if let (data, _) = try? await session.data(for: req),
               let json = Self.jsonDict(data),
               let u = Self.stringValue(json["download_url"]), u.lowercased().hasPrefix("http") {
                return PlayUrlResult(url: u, headers: headers)
            }
        }

        // 2. Fallback to share video preview play info (HLS)
        if let playURL = URL(string: "https://api.aliyundrive.com/v2/file/get_share_link_video_preview_play_info") {
            var req = URLRequest(url: playURL, timeoutInterval: 10)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue(token.stoken, forHTTPHeaderField: "x-share-token")
            req.httpBody = try? JSONSerialization.data(withJSONObject: [
                "share_id": token.shareId,
                "file_id": token.fileId,
                "category": "live_transcoding",
                "get_preview_url": true,
                "template_id": ""
            ])
            if let (data, _) = try? await session.data(for: req),
               let json = Self.jsonDict(data),
               let info = json["video_preview_play_info"] as? [String: Any],
               let list = info["live_transcoding_task_list"] as? [[String: Any]] {
                for task in list.reversed() {
                    if let u = Self.stringValue(task["url"]), u.lowercased().hasPrefix("http") {
                        return PlayUrlResult(url: u, headers: headers)
                    }
                }
            }
        }

        throw CloudDriveError.serverError("阿里云盘未能获取直链，请检查 Refresh Token 是否有效")
    }

    // MARK: - 123Pan & Tianyi Helpers

    private func signIn123Pan(account: String, password: String) async throws -> String {
        guard let url = URL(string: "https://www.123pan.com/b/api/user/sign_in") else { return "" }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("web", forHTTPHeaderField: "platform")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "passport": account,
            "password": password,
            "remember": true
        ])
        let (data, _) = try await session.data(for: req)
        guard let json = Self.jsonDict(data),
              let dataObj = json["data"] as? [String: Any],
              let token = Self.stringValue(dataObj["token"]), !token.isEmpty else {
            let msg = (Self.jsonDict(data)?["message"] as? String) ?? "账号或密码错误"
            throw CloudDriveError.invalidCredential(.pan123, msg)
        }
        return token
    }

    private func expand123PanShare(link: CloudShareLink) async throws -> [EpisodeItem] {
        var comps = URLComponents(string: "https://www.123pan.com/b/api/share/get")
        comps?.queryItems = [
            URLQueryItem(name: "limit", value: "100"),
            URLQueryItem(name: "next", value: "1"),
            URLQueryItem(name: "orderBy", value: "file_name"),
            URLQueryItem(name: "orderDirection", value: "asc"),
            URLQueryItem(name: "shareKey", value: link.shareId),
            URLQueryItem(name: "SharePwd", value: link.passcode ?? ""),
            URLQueryItem(name: "ParentFileId", value: "0"),
            URLQueryItem(name: "Page", value: "1")
        ]
        guard let url = comps?.url else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("web", forHTTPHeaderField: "platform")
        req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")

        let (data, _) = try await session.data(for: req)
        guard let json = Self.jsonDict(data),
              let infoList = (json["data"] as? [String: Any])?["InfoList"] as? [[String: Any]] else {
            return []
        }

        var episodes: [EpisodeItem] = []
        for item in infoList {
            let fileType = Self.intValue(item["Type"]) ?? 0
            let name = Self.stringValue(item["FileName"]) ?? ""
            let fileId = Self.stringValue(item["FileId"]) ?? ""
            let s3KeyFlag = Self.stringValue(item["S3KeyFlag"]) ?? ""
            let etag = Self.stringValue(item["Etag"]) ?? ""
            let size = Self.int64Value(item["Size"]) ?? 0
            guard fileType == 0, !fileId.isEmpty, CloudMediaFileHelper.isVideoFilename(name) else { continue }
            let token = CloudPanPlayToken(
                provider: .pan123,
                shareId: link.shareId,
                stoken: "\(s3KeyFlag)|\(etag)|\(size)",
                fileId: fileId,
                fileName: name,
                passcode: link.passcode ?? "",
                directURL: link.originalURL
            )
            let sizeTag = size > 0 ? " [\(CloudMediaFileHelper.formatByteSize(size))]" : ""
            episodes.append(EpisodeItem(name: Self.stripExtension(name) + sizeTag, url: token.encodedURLString, index: episodes.count))
        }
        return episodes
    }

    private func resolve123PanPlayURL(token: CloudPanPlayToken, cred: CloudDriveCredential) async throws -> PlayUrlResult {
        let parts = token.stoken.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, let dlURL = URL(string: "https://www.123pan.com/b/api/share/download/info") else {
            throw CloudDriveError.serverError("123 云盘文件参数不完整")
        }
        var req = URLRequest(url: dlURL, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("web", forHTTPHeaderField: "platform")
        let tok = cred.cookieOrToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tok.isEmpty {
            req.setValue(tok.hasPrefix("Bearer ") ? tok : "Bearer \(tok)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "ShareKey": token.shareId,
            "FileID": Int(token.fileId) ?? 0,
            "S3keyFlag": parts[0],
            "Etag": parts[1],
            "Size": Int64(parts[2]) ?? 0
        ])
        let (data, _) = try await session.data(for: req)
        if let json = Self.jsonDict(data),
           let rawUrl = Self.stringValue((json["data"] as? [String: Any])?["DownloadURL"]),
           rawUrl.lowercased().hasPrefix("http") {
            return PlayUrlResult(url: rawUrl, headers: ["User-Agent": Self.webUA])
        }
        if !cred.isConfigured {
            throw CloudDriveError.credentialRequired(.pan123)
        }
        throw CloudDriveError.serverError("123 云盘直链解析失败，请稍后重试")
    }

    private func expandTianyiShare(link: CloudShareLink) async throws -> [EpisodeItem] {
        guard let infoURL = URL(string: "https://cloud.189.cn/api/open/share/getShareInfoByCodeV2.action?shareCode=\(link.shareId)") else {
            return []
        }
        var infoReq = URLRequest(url: infoURL, timeoutInterval: 10)
        infoReq.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Accept")
        infoReq.setValue("https://cloud.189.cn/", forHTTPHeaderField: "Referer")
        let (infoData, _) = try await session.data(for: infoReq)
        guard let infoJSON = Self.jsonDict(infoData),
              let shareId = Self.stringValue(infoJSON["shareId"]),
              let fileId = Self.stringValue(infoJSON["fileId"]) else {
            return []
        }
        let shareMode = Self.stringValue(infoJSON["shareMode"]) ?? "3"
        let isFolder = (infoJSON["isFolder"] as? Bool) ?? true

        if !isFolder {
            let name = Self.stringValue(infoJSON["fileName"]) ?? "天翼视频"
            let tok = CloudPanPlayToken(
                provider: .tianyi,
                shareId: shareId,
                stoken: shareMode,
                fileId: fileId,
                fileName: name,
                passcode: link.passcode ?? "",
                directURL: link.originalURL
            )
            return [EpisodeItem(name: Self.stripExtension(name), url: tok.encodedURLString, index: 0)]
        }

        var comps = URLComponents(string: "https://cloud.189.cn/api/open/share/listShareDir.action")
        comps?.queryItems = [
            URLQueryItem(name: "pageNum", value: "1"),
            URLQueryItem(name: "pageSize", value: "100"),
            URLQueryItem(name: "fileId", value: fileId),
            URLQueryItem(name: "shareDirFileId", value: fileId),
            URLQueryItem(name: "isFolder", value: "true"),
            URLQueryItem(name: "shareId", value: shareId),
            URLQueryItem(name: "shareMode", value: shareMode),
            URLQueryItem(name: "orderBy", value: "filename"),
            URLQueryItem(name: "descending", value: "false"),
            URLQueryItem(name: "accessCode", value: link.passcode ?? "")
        ]
        guard let listURL = comps?.url else { return [] }
        var listReq = URLRequest(url: listURL, timeoutInterval: 10)
        listReq.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Accept")
        listReq.setValue("https://cloud.189.cn/", forHTTPHeaderField: "Referer")

        let (listData, _) = try await session.data(for: listReq)
        guard let listJSON = Self.jsonDict(listData),
              let fileList = (listJSON["fileListAO"] as? [String: Any])?["fileList"] as? [[String: Any]] else {
            return []
        }

        var episodes: [EpisodeItem] = []
        for f in fileList {
            let fid = Self.stringValue(f["id"]) ?? ""
            let name = Self.stringValue(f["name"]) ?? ""
            let size = Self.int64Value(f["size"]) ?? 0
            guard !fid.isEmpty, CloudMediaFileHelper.isVideoFilename(name) else { continue }
            let tok = CloudPanPlayToken(
                provider: .tianyi,
                shareId: shareId,
                stoken: shareMode,
                fileId: fid,
                fileName: name,
                passcode: link.passcode ?? "",
                directURL: link.originalURL
            )
            let sizeTag = size > 0 ? " [\(CloudMediaFileHelper.formatByteSize(size))]" : ""
            episodes.append(EpisodeItem(name: Self.stripExtension(name) + sizeTag, url: tok.encodedURLString, index: episodes.count))
        }
        return episodes
    }

    private func resolveTianyiPlayURL(token: CloudPanPlayToken, cred: CloudDriveCredential) async throws -> PlayUrlResult {
        guard cred.isConfigured else { throw CloudDriveError.credentialRequired(.tianyi) }
        var comps = URLComponents(string: "https://cloud.189.cn/api/open/file/getFileDownloadUrl.action")
        comps?.queryItems = [
            URLQueryItem(name: "fileId", value: token.fileId),
            URLQueryItem(name: "dt", value: "1"),
            URLQueryItem(name: "shareId", value: token.shareId)
        ]
        guard let url = comps?.url else { throw CloudDriveError.serverError("天翼下载地址无效") }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Accept")
        req.setValue("https://cloud.189.cn/", forHTTPHeaderField: "Referer")
        if !cred.cookieOrToken.isEmpty {
            req.setValue(cred.cookieOrToken, forHTTPHeaderField: "Cookie")
        }
        let (data, _) = try await session.data(for: req)
        if let json = Self.jsonDict(data),
           let dl = Self.stringValue(json["fileDownloadUrl"]), dl.lowercased().hasPrefix("http") {
            return PlayUrlResult(url: dl, headers: ["Referer": "https://cloud.189.cn/", "User-Agent": Self.webUA])
        }
        throw CloudDriveError.invalidCredential(.tianyi, "未能获取天翼直链，请确认 Cookie 是否有效")
    }

    // MARK: - 4. Native Alist / OpenList Mounted Drive Engine (`apiType == 10`)

    public func testMountedDrive(_ mount: MountedDriveSource) async throws -> String {
        switch mount.kind {
        case .alist:
            let site = mount.toSiteConfig(order: 0)
            let home = try await alistFetchHome(site: site)
            return "Alist / OpenList 连接正常：发现 \(home.categories.count) 个目录、\(home.list.count) 个媒体项"
        case .webdav:
            let site = mount.toSiteConfig(order: 0)
            let home = try await webdavFetchHome(site: site)
            return "WebDAV 片库连接正常：发现 \(home.categories.count) 个目录、\(home.list.count) 个媒体项"
        }
    }

    public func alistFetchHome(site: SiteConfig) async throws -> HomeResult {
        let cfg = Self.extractMountParams(from: site)
        let entries = try await alistListDirectory(cfg: cfg, path: cfg.rootPath, page: 1, perPage: 100)
        var categories: [CategoryItem] = []
        var items: [VodItem] = []

        for entry in entries {
            let fullPath = Self.joinPath(cfg.rootPath, entry.name)
            if entry.isDir {
                categories.append(CategoryItem(typeId: fullPath, typeName: entry.name))
                items.append(
                    VodItem(
                        siteId: site.id,
                        siteName: site.name,
                        vodId: "dir::\(fullPath)",
                        vodName: entry.name,
                        vodPic: entry.thumb,
                        vodRemarks: "文件夹",
                        typeName: "网盘目录"
                    )
                )
            } else if CloudMediaFileHelper.isVideoFilename(entry.name) {
                items.append(
                    VodItem(
                        siteId: site.id,
                        siteName: site.name,
                        vodId: "file::\(fullPath)",
                        vodName: Self.stripExtension(entry.name),
                        vodPic: entry.thumb,
                        vodRemarks: CloudMediaFileHelper.formatByteSize(entry.size),
                        typeName: "直连视频"
                    )
                )
            }
        }
        return HomeResult(categories: categories, filters: [:], list: items)
    }

    public func alistFetchCategory(site: SiteConfig, typeId: String, page: Int) async throws -> CategoryListResult {
        let cfg = Self.extractMountParams(from: site)
        let entries = try await alistListDirectory(cfg: cfg, path: typeId, page: page, perPage: 60)
        var items: [VodItem] = []

        for entry in entries {
            let fullPath = Self.joinPath(typeId, entry.name)
            if entry.isDir {
                items.append(
                    VodItem(
                        siteId: site.id,
                        siteName: site.name,
                        vodId: "dir::\(fullPath)",
                        vodName: entry.name,
                        vodPic: entry.thumb,
                        vodRemarks: "合集 / 文件夹",
                        typeName: "网盘目录"
                    )
                )
            } else if CloudMediaFileHelper.isVideoFilename(entry.name) {
                items.append(
                    VodItem(
                        siteId: site.id,
                        siteName: site.name,
                        vodId: "file::\(fullPath)",
                        vodName: Self.stripExtension(entry.name),
                        vodPic: entry.thumb,
                        vodRemarks: CloudMediaFileHelper.formatByteSize(entry.size),
                        typeName: "直连视频"
                    )
                )
            }
        }
        return CategoryListResult(list: items, page: page, pagecount: entries.count >= 60 ? page + 1 : page)
    }

    public func alistFetchDetail(site: SiteConfig, vodId: String, fallback: VodItem?) async throws -> VodDetail {
        let cfg = Self.extractMountParams(from: site)
        let base = fallback ?? VodItem(siteId: site.id, siteName: site.name, vodId: vodId, vodName: vodId, vodPic: "")

        if vodId.hasPrefix("file::") {
            let path = String(vodId.dropFirst("file::".count))
            let ep = EpisodeItem(name: base.vodName, url: "alist://play?path=\(Self.percentEncode(path))", index: 0)
            return VodDetail(base: base, routes: [PlayRoute(name: "Alist 原画直连", episodes: [ep])])
        }

        let dirPath = vodId.hasPrefix("dir::") ? String(vodId.dropFirst("dir::".count)) : vodId
        let entries = try await alistListDirectory(cfg: cfg, path: dirPath, page: 1, perPage: 200)
        var episodes: [EpisodeItem] = []
        var subDirs: [String] = []

        for entry in entries {
            let fullPath = Self.joinPath(dirPath, entry.name)
            if entry.isDir {
                subDirs.append(fullPath)
            } else if CloudMediaFileHelper.isVideoFilename(entry.name) {
                let sizeTag = entry.size > 0 ? " [\(CloudMediaFileHelper.formatByteSize(entry.size))]" : ""
                episodes.append(
                    EpisodeItem(
                        name: Self.stripExtension(entry.name) + sizeTag,
                        url: "alist://play?path=\(Self.percentEncode(fullPath))",
                        index: episodes.count
                    )
                )
            }
        }

        // If folder only contains subfolders (e.g. Season 1 / Season 2), expand first 3 subfolders as routes
        var routes: [PlayRoute] = []
        if !episodes.isEmpty {
            routes.append(PlayRoute(name: "Alist 原画直连", episodes: episodes))
        }
        for subDir in subDirs.prefix(4) {
            if let subEntries = try? await alistListDirectory(cfg: cfg, path: subDir, page: 1, perPage: 100) {
                let subEps = subEntries
                    .filter { !$0.isDir && CloudMediaFileHelper.isVideoFilename($0.name) }
                    .enumerated()
                    .map { idx, e in
                        let fp = Self.joinPath(subDir, e.name)
                        return EpisodeItem(name: Self.stripExtension(e.name), url: "alist://play?path=\(Self.percentEncode(fp))", index: idx)
                    }
                if !subEps.isEmpty {
                    let routeTitle = subDir.split(separator: "/").last.map(String.init) ?? "子目录"
                    routes.append(PlayRoute(name: routeTitle, episodes: subEps))
                }
            }
        }

        return VodDetail(base: base, routes: routes)
    }

    public func alistResolvePlayURL(site: SiteConfig, rawEpisodeURL: String) async throws -> PlayUrlResult {
        let cfg = Self.extractMountParams(from: site)
        let path: String
        if let comps = URLComponents(string: rawEpisodeURL),
           let p = comps.queryItems?.first(where: { $0.name == "path" })?.value {
            path = p
        } else {
            path = rawEpisodeURL
        }

        let authToken = try await resolveAlistAuthToken(cfg: cfg)
        let base = cfg.serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/fs/get") else {
            throw CloudDriveError.serverError("Alist 地址无效")
        }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !authToken.isEmpty { req.setValue(authToken, forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: ["path": path, "password": cfg.password])

        let (data, _) = try await session.data(for: req)
        guard let json = Self.jsonDict(data),
              let dataObj = json["data"] as? [String: Any],
              let rawUrl = Self.stringValue(dataObj["raw_url"]),
              rawUrl.lowercased().hasPrefix("http") else {
            let msg = (Self.jsonDict(data)?["message"] as? String) ?? "无法获取 Alist 播放直链"
            throw CloudDriveError.serverError(msg)
        }
        return PlayUrlResult(url: rawUrl, headers: ["User-Agent": Self.webUA])
    }

    public func alistSearch(site: SiteConfig, keyword: String, page: Int) async throws -> [VodItem] {
        let cfg = Self.extractMountParams(from: site)
        let authToken = try await resolveAlistAuthToken(cfg: cfg)
        let base = cfg.serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/fs/search") else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !authToken.isEmpty { req.setValue(authToken, forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "parent": cfg.rootPath,
            "keywords": keyword,
            "scope": 0,
            "page": page,
            "per_page": 30,
            "password": cfg.password
        ])
        let (data, _) = try await session.data(for: req)
        guard let json = Self.jsonDict(data),
              let list = (json["data"] as? [String: Any])?["content"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { item -> VodItem? in
            let name = Self.stringValue(item["name"]) ?? ""
            let parent = Self.stringValue(item["parent"]) ?? "/"
            let isDir = (item["is_dir"] as? Bool) ?? false
            guard !name.isEmpty, isDir || CloudMediaFileHelper.isVideoFilename(name) else { return nil }
            let fullPath = Self.joinPath(parent, name)
            return VodItem(
                siteId: site.id,
                siteName: site.name,
                vodId: (isDir ? "dir::" : "file::") + fullPath,
                vodName: isDir ? name : Self.stripExtension(name),
                vodPic: "",
                vodRemarks: isDir ? "网盘目录" : CloudMediaFileHelper.formatByteSize(Self.int64Value(item["size"]) ?? 0)
            )
        }
    }

    private struct AlistEntry {
        let name: String
        let isDir: Bool
        let size: Int64
        let thumb: String
    }

    private func resolveAlistAuthToken(cfg: MountParams) async throws -> String {
        if !cfg.token.isEmpty { return cfg.token }
        guard !cfg.username.isEmpty && !cfg.password.isEmpty else { return "" }

        let key = "\(cfg.serverURL)::\(cfg.username)"
        if let cached = alistTokenCache[key], cached.expiresAt > Date() {
            return cached.token
        }
        let base = cfg.serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/auth/login") else { return "" }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "username": cfg.username,
            "password": cfg.password
        ])
        if let (data, _) = try? await session.data(for: req),
           let json = Self.jsonDict(data),
           let tok = Self.stringValue((json["data"] as? [String: Any])?["token"]), !tok.isEmpty {
            alistTokenCache[key] = (tok, Date().addingTimeInterval(3600 * 12))
            return tok
        }
        return ""
    }

    private func alistListDirectory(cfg: MountParams, path: String, page: Int, perPage: Int) async throws -> [AlistEntry] {
        let authToken = try await resolveAlistAuthToken(cfg: cfg)
        let base = cfg.serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/fs/list") else {
            throw CloudDriveError.serverError("Alist 服务器地址无效")
        }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !authToken.isEmpty { req.setValue(authToken, forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "path": path.isEmpty ? "/" : path,
            "password": cfg.password,
            "page": page,
            "per_page": perPage,
            "refresh": false
        ])

        let (data, resp) = try await session.data(for: req)
        let httpCode = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(httpCode), let json = Self.jsonDict(data) else {
            throw CloudDriveError.serverError("Alist 接口请求失败 (HTTP \(httpCode))")
        }
        if let code = Self.intValue(json["code"]), code != 200 {
            let msg = Self.stringValue(json["message"]) ?? "错误码 \(code)"
            throw CloudDriveError.serverError("Alist: \(msg)")
        }
        let rawList = (json["data"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        return rawList.compactMap { item in
            let name = Self.stringValue(item["name"]) ?? ""
            guard !name.isEmpty else { return nil }
            return AlistEntry(
                name: name,
                isDir: (item["is_dir"] as? Bool) ?? false,
                size: Self.int64Value(item["size"]) ?? 0,
                thumb: Self.stringValue(item["thumb"]) ?? ""
            )
        }
    }

    // MARK: - 5. Native WebDAV Media Library Engine (`apiType == 11`)

    public func webdavFetchHome(site: SiteConfig) async throws -> HomeResult {
        let cfg = Self.extractMountParams(from: site)
        let entries = try await webdavListDirectory(cfg: cfg, relativePath: cfg.rootPath)
        var categories: [CategoryItem] = []
        var items: [VodItem] = []

        for entry in entries {
            if entry.isDir {
                categories.append(CategoryItem(typeId: entry.fullURL, typeName: entry.name))
                items.append(
                    VodItem(
                        siteId: site.id,
                        siteName: site.name,
                        vodId: "dir::\(entry.fullURL)",
                        vodName: entry.name,
                        vodPic: "",
                        vodRemarks: "文件夹",
                        typeName: "WebDAV 目录"
                    )
                )
            } else if CloudMediaFileHelper.isVideoFilename(entry.name) {
                items.append(
                    VodItem(
                        siteId: site.id,
                        siteName: site.name,
                        vodId: "file::\(entry.fullURL)",
                        vodName: Self.stripExtension(entry.name),
                        vodPic: "",
                        vodRemarks: CloudMediaFileHelper.formatByteSize(entry.size),
                        typeName: "WebDAV 直连"
                    )
                )
            }
        }
        return HomeResult(categories: categories, filters: [:], list: items)
    }

    public func webdavFetchCategory(site: SiteConfig, typeId: String) async throws -> CategoryListResult {
        let cfg = Self.extractMountParams(from: site)
        let entries = try await webdavListDirectory(cfg: cfg, directURLString: typeId)
        var items: [VodItem] = []

        for entry in entries {
            if entry.isDir {
                items.append(
                    VodItem(
                        siteId: site.id,
                        siteName: site.name,
                        vodId: "dir::\(entry.fullURL)",
                        vodName: entry.name,
                        vodPic: "",
                        vodRemarks: "合集 / 目录",
                        typeName: "WebDAV 目录"
                    )
                )
            } else if CloudMediaFileHelper.isVideoFilename(entry.name) {
                items.append(
                    VodItem(
                        siteId: site.id,
                        siteName: site.name,
                        vodId: "file::\(entry.fullURL)",
                        vodName: Self.stripExtension(entry.name),
                        vodPic: "",
                        vodRemarks: CloudMediaFileHelper.formatByteSize(entry.size),
                        typeName: "WebDAV 直连"
                    )
                )
            }
        }
        return CategoryListResult(list: items, page: 1, pagecount: 1)
    }

    public func webdavFetchDetail(site: SiteConfig, vodId: String, fallback: VodItem?) async throws -> VodDetail {
        let cfg = Self.extractMountParams(from: site)
        let base = fallback ?? VodItem(siteId: site.id, siteName: site.name, vodId: vodId, vodName: vodId, vodPic: "")

        if vodId.hasPrefix("file::") {
            let fileURL = String(vodId.dropFirst("file::".count))
            let ep = EpisodeItem(name: base.vodName, url: fileURL, index: 0)
            return VodDetail(base: base, routes: [PlayRoute(name: "WebDAV 原画直连", episodes: [ep])])
        }

        let dirURL = vodId.hasPrefix("dir::") ? String(vodId.dropFirst("dir::".count)) : vodId
        let entries = try await webdavListDirectory(cfg: cfg, directURLString: dirURL)
        let episodes = entries
            .filter { !$0.isDir && CloudMediaFileHelper.isVideoFilename($0.name) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .enumerated()
            .map { idx, e in
                let sizeTag = e.size > 0 ? " [\(CloudMediaFileHelper.formatByteSize(e.size))]" : ""
                return EpisodeItem(name: Self.stripExtension(e.name) + sizeTag, url: e.fullURL, index: idx)
            }
        let routes = episodes.isEmpty ? [] : [PlayRoute(name: "WebDAV 原画直连", episodes: episodes)]
        return VodDetail(base: base, routes: routes)
    }

    private static func makeBasicAuthHeader(username: String, password: String) -> String {
        let token = Data("\(username):\(password)".utf8).base64EncodedString()
        return "Basic \(token)"
    }

    public func webdavResolvePlayURL(site: SiteConfig, rawEpisodeURL: String) -> PlayUrlResult {
        let cfg = Self.extractMountParams(from: site)
        var headers: [String: String] = ["User-Agent": Self.webUA]
        if !cfg.username.isEmpty || !cfg.password.isEmpty {
            headers["Authorization"] = Self.makeBasicAuthHeader(username: cfg.username, password: cfg.password)
        }
        return PlayUrlResult(url: rawEpisodeURL, headers: headers)
    }

    private struct WebDAVEntry {
        let name: String
        let fullURL: String
        let isDir: Bool
        let size: Int64
    }

    private func webdavListDirectory(cfg: MountParams, relativePath: String = "/", directURLString: String? = nil) async throws -> [WebDAVEntry] {
        let targetURL: URL
        if let direct = directURLString, let u = URL(string: direct) {
            targetURL = u
        } else {
            let baseTrimmed = cfg.serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard var url = URL(string: baseTrimmed) else {
                throw CloudDriveError.serverError("WebDAV 服务器地址无效")
            }
            let cleanRel = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !cleanRel.isEmpty {
                for seg in cleanRel.split(separator: "/") {
                    url.appendPathComponent(String(seg), isDirectory: true)
                }
            }
            targetURL = url
        }

        var req = URLRequest(url: targetURL, timeoutInterval: 12)
        req.httpMethod = "PROPFIND"
        req.setValue("1", forHTTPHeaderField: "Depth")
        req.setValue("Lgerkino/1.3", forHTTPHeaderField: "User-Agent")
        if !cfg.username.isEmpty || !cfg.password.isEmpty {
            req.setValue(Self.makeBasicAuthHeader(username: cfg.username, password: cfg.password), forHTTPHeaderField: "Authorization")
        }

        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        if code == 401 || code == 403 {
            throw CloudDriveError.serverError("WebDAV 认证失败 (HTTP \(code))，请检查账号和密码")
        }
        guard code == 207 || (200..<300).contains(code) else {
            throw CloudDriveError.serverError("WebDAV 列表读取失败 (HTTP \(code))")
        }

        return Self.parseWebDAVMultistatus(data: data, requestURL: targetURL)
    }

    private static func parseWebDAVMultistatus(data: Data, requestURL: URL) -> [WebDAVEntry] {
        guard let xml = String(data: data, encoding: .utf8) else { return [] }
        guard let respRegex = try? NSRegularExpression(
            pattern: "<(?:[A-Za-z0-9_]+:)?response[^>]*>([\\s\\S]*?)</(?:[A-Za-z0-9_]+:)?response>",
            options: [.caseInsensitive]
        ) else {
            return []
        }

        let ns = xml as NSString
        let reqPathNorm = (requestURL.path.removingPercentEncoding ?? requestURL.path)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        var schemeHost = ""
        if let scheme = requestURL.scheme, let host = requestURL.host {
            let portPart = requestURL.port.map { ":\($0)" } ?? ""
            schemeHost = "\(scheme)://\(host)\(portPart)"
        }

        var entries: [WebDAVEntry] = []
        for match in respRegex.matches(in: xml, range: NSRange(location: 0, length: ns.length)) {
            let block = ns.substring(with: match.range(at: 1))
            guard let rawHref = firstRegexMatch(#"<(?:[A-Za-z0-9_]+:)?href[^>]*>\s*([^<]+?)\s*</(?:[A-Za-z0-9_]+:)?href>"#, in: block) else {
                continue
            }
            let hrefPath = URLComponents(string: rawHref)?.path ?? rawHref
            let decodedPath = (hrefPath.removingPercentEncoding ?? hrefPath)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if decodedPath == reqPathNorm || decodedPath.isEmpty { continue }

            let name = decodedPath.split(separator: "/").last.map(String.init) ?? ""
            guard !name.isEmpty, !name.hasPrefix(".") else { continue }

            let isCollection = block.lowercased().contains("collection") || rawHref.hasSuffix("/")
            let sizeStr = firstRegexMatch(#"<(?:[A-Za-z0-9_]+:)?getcontentlength[^>]*>\s*([0-9]+)\s*</"#, in: block) ?? "0"
            let size = Int64(sizeStr) ?? 0

            let fullURL: String
            if rawHref.lowercased().hasPrefix("http://") || rawHref.lowercased().hasPrefix("https://") {
                fullURL = rawHref
            } else if rawHref.hasPrefix("/") {
                fullURL = schemeHost + rawHref
            } else {
                fullURL = URL(string: rawHref, relativeTo: requestURL)?.absoluteURL.absoluteString ?? (schemeHost + "/" + rawHref)
            }
            entries.append(WebDAVEntry(name: name, fullURL: fullURL, isDir: isCollection, size: size))
        }
        return entries.sorted { lhs, rhs in
            if lhs.isDir != rhs.isDir { return lhs.isDir && !rhs.isDir }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Helpers

    private struct MountParams {
        let serverURL: String
        let rootPath: String
        let username: String
        let password: String
        let token: String
    }

    private static func extractMountParams(from site: SiteConfig) -> MountParams {
        if case .object(let dict) = site.ext {
            return MountParams(
                serverURL: dict["serverURL"]?.stringValue ?? dict["server"]?.stringValue ?? dict["url"]?.stringValue ?? site.api,
                rootPath: dict["rootPath"]?.stringValue ?? "/",
                username: dict["username"]?.stringValue ?? dict["user"]?.stringValue ?? "",
                password: dict["password"]?.stringValue ?? dict["pass"]?.stringValue ?? "",
                token: dict["token"]?.stringValue ?? ""
            )
        }
        if case .string(let extStr) = site.ext, !extStr.isEmpty {
            // TVBox `csp_AList` ext can be `"name$https://alist.example.com"` or `"https://alist.example.com"`
            let candidate: String
            if let dollar = extStr.firstIndex(of: "$") {
                candidate = String(extStr[extStr.index(after: dollar)...]).components(separatedBy: "#").first ?? extStr
            } else {
                candidate = extStr
            }
            if candidate.lowercased().hasPrefix("http") {
                return MountParams(serverURL: candidate, rootPath: "/", username: "", password: "", token: "")
            }
        }
        return MountParams(serverURL: site.api, rootPath: "/", username: "", password: "", token: "")
    }

    private static func joinPath(_ parent: String, _ name: String) -> String {
        let p = parent.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return p.isEmpty ? "/\(name)" : "/\(p)/\(name)"
    }

    private static func percentEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
    }

    private static func stripExtension(_ filename: String) -> String {
        if let dot = filename.lastIndex(of: "."), filename.distance(from: dot, to: filename.endIndex) <= 6 {
            return String(filename[..<dot])
        }
        return filename
    }

    private static func jsonDict(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func stringValue(_ raw: Any?) -> String? {
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = raw as? NSNumber { return n.stringValue }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func int64Value(_ raw: Any?) -> Int64? {
        if let i = raw as? Int64 { return i }
        if let i = raw as? Int { return Int64(i) }
        if let n = raw as? NSNumber { return n.int64Value }
        if let s = raw as? String { return Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func firstRegexMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound else {
            return nil
        }
        return ns.substring(with: m.range(at: 1))
    }
}

// MARK: - Native Cloud-Drive Pan HTML Site Parser (玩偶 / 木偶 / 蜡笔 / 欧歌 / 至臻 / 二小 / 多多 / 闪电)

/// Parses standard MacCMS v10 / 玩偶哥哥-style cloud-drive VOD HTML pages natively in Swift
/// so TVBox cloud-drive sites (`csp_Wogg`, `csp_Mogg`, `csp_Labi`, `csp_Ouge`, etc.) open their
/// homepage, categories, search, and detail pages directly on iPhone & iPad without any PC or JAR!
public enum PanVodHTMLParser {
    public static func parseHomeAndCategories(html: String, baseURL: URL, site: SiteConfig) -> HomeResult {
        let categories = extractCategories(from: html)
        let items = extractVodCards(from: html, baseURL: baseURL, site: site)
        return HomeResult(categories: categories, filters: [:], list: items)
    }

    public static func parseVodList(html: String, baseURL: URL, site: SiteConfig) -> [VodItem] {
        extractVodCards(from: html, baseURL: baseURL, site: site)
    }

    public static func parseDetail(
        html: String,
        baseURL: URL,
        site: SiteConfig,
        vodId: String,
        fallback: VodItem?
    ) -> (detail: VodDetail, shareLinks: [CloudShareLink]) {
        let title = firstCapture(#"<h1[^>]*>([\s\S]*?)</h1>"#, in: html).map(cleanHTMLText)
            ?? firstCapture(#"<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']"#, in: html).map(cleanHTMLText)
            ?? fallback?.vodName ?? "未命名影片"

        let rawPic = firstCapture(#"data-original=["']([^"']+)["']"#, in: html)
            ?? firstCapture(#"<meta[^>]+property=["']og:image["'][^>]+content=["']([^"']+)["']"#, in: html)
            ?? fallback?.vodPic ?? ""
        let pic = resolveURL(rawPic, baseURL: baseURL)

        let synopsis = firstCapture(#"class=["'][^"']*(?:video-info-content|vod_content|detail-sketch|module-info-introduction-content)[^"']*["'][^>]*>([\s\S]*?)</"#, in: html).map(cleanHTMLText)
            ?? firstCapture(#"<meta[^>]+name=["']description["'][^>]+content=["']([^"']+)["']"#, in: html).map(cleanHTMLText)
            ?? fallback?.vodContent

        let baseItem = VodItem(
            siteId: site.id,
            siteName: site.name,
            vodId: vodId,
            vodName: title.isEmpty ? (fallback?.vodName ?? "未命名影片") : title,
            vodPic: pic.isEmpty ? (fallback?.vodPic ?? "") : pic,
            vodRemarks: fallback?.vodRemarks,
            vodYear: fallback?.vodYear,
            vodArea: fallback?.vodArea,
            vodContent: synopsis,
            vodActor: fallback?.vodActor,
            vodDirector: fallback?.vodDirector,
            typeName: fallback?.typeName
        )

        let shareLinks = CloudShareLink.extractAll(from: html)
        // Build fallback routes directly from discovered share links (later expanded by CloudDriveService)
        var routes: [PlayRoute] = []
        var providerCounts: [CloudDriveProvider: Int] = [:]
        for link in shareLinks {
            let count = (providerCounts[link.provider] ?? 0) + 1
            providerCounts[link.provider] = count
            let routeName = count == 1 ? "\(link.provider.displayName)" : "\(link.provider.displayName) #\(count)"
            let ep = EpisodeItem(name: "\(link.provider.shortName)网盘资源", url: link.originalURL, index: 0)
            routes.append(PlayRoute(name: routeName, episodes: [ep]))
        }

        // Also detect direct `.m3u8` / `.mp4` links if present on the page
        if routes.isEmpty,
           let directMedia = firstCapture(#"(https?://[^\s"'<>]+\.(?:m3u8|mp4)(?:\?[^\s"'<>]*)?)"#, in: html) {
            routes.append(PlayRoute(name: "直连线路", episodes: [EpisodeItem(name: "正片", url: directMedia, index: 0)]))
        }

        return (VodDetail(base: baseItem, routes: routes), shareLinks)
    }

    private static func extractCategories(from html: String) -> [CategoryItem] {
        // Matches `/vodtype/1.html`, `/index.php/vod/type/id/1.html`, `/vodshow/1-----------.html`
        let pattern = #"<a[^>]+href=["']([^"']*(?:/vodtype/|/vod/type/id/|/vodshow/)(\d+)[^"']*)["'][^>]*>([\s\S]*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = html as NSString
        var cats: [CategoryItem] = []
        var seen: Set<String> = []
        for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let typeId = ns.substring(with: m.range(at: 2))
            let rawName = cleanHTMLText(ns.substring(with: m.range(at: 3)))
            guard !typeId.isEmpty, !rawName.isEmpty, rawName.count <= 14, !rawName.contains("更多"),
                  seen.insert(typeId).inserted else { continue }
            cats.append(CategoryItem(typeId: typeId, typeName: rawName))
            if cats.count >= 14 { break }
        }
        return cats
    }

    private static func extractVodCards(from html: String, baseURL: URL, site: SiteConfig) -> [VodItem] {
        // Match `<a ... href="/voddetail/123.html" ...> ... </a>` or `/index.php/vod/detail/id/123.html`
        let pattern = #"<a[^>]+href=["']([^"']*(?:/voddetail/|/vod/detail/id/)[^"']+)["'][^>]*>([\s\S]*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = html as NSString
        var items: [VodItem] = []
        var seenIds: Set<String> = []

        for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let href = ns.substring(with: m.range(at: 1))
            let fullTag = ns.substring(with: m.range)
            let inner = ns.substring(with: m.range(at: 2))
            guard seenIds.insert(href).inserted else { continue }

            let title = firstCapture(#"title=["']([^"']+)["']"#, in: fullTag).map(cleanHTMLText)
                ?? firstCapture(#"alt=["']([^"']+)["']"#, in: inner).map(cleanHTMLText)
                ?? cleanHTMLText(inner)
            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty, cleanTitle != "立即播放", cleanTitle != "查看详情" else { continue }

            // Look for image inside link or nearby sibling snippet
            var rawPic = firstCapture(#"data-original=["']([^"']+)["']"#, in: inner)
                ?? firstCapture(#"data-src=["']([^"']+)["']"#, in: inner)
                ?? firstCapture(#"<img[^>]+src=["']([^"']+)["']"#, in: inner)
                ?? ""
            if rawPic.isEmpty {
                let startLoc = max(0, m.range.location - 260)
                let endLoc = min(ns.length, m.range.location + m.range.length + 260)
                let context = ns.substring(with: NSRange(location: startLoc, length: endLoc - startLoc))
                rawPic = firstCapture(#"data-original=["']([^"']+)["']"#, in: context)
                    ?? firstCapture(#"data-src=["']([^"']+)["']"#, in: context)
                    ?? ""
            }
            let pic = resolveURL(rawPic, baseURL: baseURL)
            let remarks = firstCapture(#"class=["'][^"']*(?:module-item-note|pic-text|vod-remarks)[^"']*["'][^>]*>([\s\S]*?)</"#, in: inner).map(cleanHTMLText)

            items.append(
                VodItem(
                    siteId: site.id,
                    siteName: site.name,
                    vodId: resolveURL(href, baseURL: baseURL),
                    vodName: cleanTitle,
                    vodPic: pic,
                    vodRemarks: remarks?.isEmpty == false ? remarks : nil
                )
            )
            if items.count >= 60 { break }
        }
        return items
    }

    private static func resolveURL(_ raw: String, baseURL: URL) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "" }
        if t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") { return t }
        if t.hasPrefix("//") { return "https:\(t)" }
        return URL(string: t, relativeTo: baseURL)?.absoluteURL.absoluteString ?? t
    }

    private static func cleanHTMLText(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound else {
            return nil
        }
        return ns.substring(with: m.range(at: 1))
    }
}
