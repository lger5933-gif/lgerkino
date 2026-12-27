import SwiftUI
import UIKit
import XCTest
@testable import Lgerkino

final class OfflineLayoutTests: XCTestCase {
    @MainActor
    func testCompactAndRegularDownloadLayouts() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let records = [
            OfflineDownloadRecord(title: "海风吹过的夏天", subtitle: "第 12 集 · 归途", posterURL: "",
                                  kind: .directFile, sourceURL: "", status: .completed, progress: 1,
                                  byteSize: 320000000, localRelativePath: "sample.mp4"),
            OfflineDownloadRecord(title: "城市漫游指南 · 从河畔出发的旅行", subtitle: "第 3 集", posterURL: "",
                                  kind: .hlsPlaylist, sourceURL: "", status: .paused, progress: 0.38, byteSize: 58000000),
            OfflineDownloadRecord(title: "月光与岛屿", subtitle: "正片", posterURL: "",
                                  kind: .directFile, sourceURL: "", status: .failed, errorMessage: "连接超时，请重试")
        ]
        try Data([1]).write(to: dir.appendingPathComponent("sample.mp4"))
        try JSONEncoder().encode(records).write(to: dir.appendingPathComponent("index.json"))
        let manager = OfflineDownloadManager(rootDirectory: dir)
        for dark in [false, true] {
            let width: CGFloat = dark ? 393 : 320
            let content = OfflineDownloadsView(manager: manager)
                .environment(\.kinoGlassTheme, dark ? .obsidian : .daylight)
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .frame(width: width, height: 860)
            let host = UIHostingController(rootView: content)
            host.overrideUserInterfaceStyle = dark ? .dark : .light
            let view = try XCTUnwrap(host.view)
            view.frame = CGRect(x: 0, y: 0, width: width, height: 860)
            host.beginAppearanceTransition(true, animated: false)
            host.endAppearanceTransition()
            view.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 250_000_000)
            view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: view.bounds).image { context in
                view.layer.render(in: context.cgContext)
            }
            let data = try XCTUnwrap(image.pngData())
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("kino-layout-\(Int(width)).png")
            try data.write(to: url)
            XCTAssertEqual(image.size.width, width)
            host.beginAppearanceTransition(false, animated: false)
            host.endAppearanceTransition()
        }
    }
}
