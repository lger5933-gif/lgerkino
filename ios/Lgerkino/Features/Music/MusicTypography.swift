import SwiftUI
#if canImport(UIKit)
import CoreText
import UIKit
#endif

// MARK: - Editorial CJK + Western Serif Typography System
// English retains Apple New York Serif (Bold / Regular / Italic);
// CJK cascades to publication-grade Songti (title & subtitle) and Kaiti / LXGW WenKai (lyrics) — never PingFang/YaHei.

enum MusicTypographyRole: Hashable {
    case songTitle
    case subtitle
    case lyricActive
    case lyricSecondary
    case lyricTranslation
}

@MainActor
final class MusicTypographyRegistry: ObservableObject {
    static let shared = MusicTypographyRegistry()

    /// Incremented whenever on-demand Apple system CJK fonts finish matching/downloading,
    /// triggering SwiftUI views observing this registry to re-resolve cached fonts immediately.
    @Published private(set) var fontRevision: Int = 0

    private struct CacheKey: Hashable {
        let role: MusicTypographyRole
        let sizeTenths: Int
        let revision: Int
    }

    private var fontCache: [CacheKey: Font] = [:]
    private var didRequestSystemFonts = false

    private init() {}

    /// Triggers one-time CoreText on-demand matching for Apple's official Songti SC and Kaiti SC
    /// system font assets when they are not yet materialized locally on the device.
    func ensureSystemCJKFontsAvailable() {
        #if canImport(UIKit)
        guard !didRequestSystemFonts else { return }
        didRequestSystemFonts = true

        let targetPostScriptNames = [
            "STSongti-SC-Bold",
            "STSongti-SC-Regular",
            "STKaitiSC-Regular"
        ]
        let missing = targetPostScriptNames.filter { UIFont(name: $0, size: 14) == nil }
        guard !missing.isEmpty else { return }

        let descriptors: [CTFontDescriptor] = missing.map { psName in
            let attrs: [CFString: Any] = [kCTFontNameAttribute: psName as CFString]
            return CTFontDescriptorCreateWithAttributes(attrs as CFDictionary)
        }

        CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors as CFArray, nil) { state, _ in
            if state == .didFinish || state == .didFinishDownloading || state == .didMatch {
                Task { @MainActor in
                    MusicTypographyRegistry.shared.invalidateAndRefresh()
                }
            }
            return true
        }
        #endif
    }

    private func invalidateAndRefresh() {
        fontCache.removeAll()
        fontRevision &+= 1
    }

    func font(for role: MusicTypographyRole, size: CGFloat) -> Font {
        let key = CacheKey(
            role: role,
            sizeTenths: Int((size * 10).rounded()),
            revision: fontRevision
        )
        if let cached = fontCache[key] {
            return cached
        }
        let resolved = Self.buildCascadedFont(for: role, size: size)
        fontCache[key] = resolved
        return resolved
    }

    /// Returns true if the string contains any CJK ideographs or full-width CJK punctuation.
    static func containsCJK(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0xF900...0xFAFF).contains(v)
                || (0x3000...0x303F).contains(v)
                || (0xFF00...0xFFEF).contains(v) {
                return true
            }
        }
        return false
    }

    /// Language-aware editorial letter spacing:
    /// - CJK titles: `0.08em` (~1.92pt at 24pt)
    /// - CJK subtitles: `0.05em` (~0.65pt at 13pt)
    /// - CJK lyrics: `0.06em` (~0.90pt at 15pt)
    /// - Pure English preserves original Western serif rhythm.
    static func tracking(for role: MusicTypographyRole, size: CGFloat, text: String) -> CGFloat {
        let hasCJK = containsCJK(text)
        switch role {
        case .songTitle:
            return hasCJK ? size * 0.08 : -0.2
        case .subtitle:
            return hasCJK ? size * 0.05 : 0.0
        case .lyricActive, .lyricSecondary:
            return hasCJK ? size * 0.06 : 0.0
        case .lyricTranslation:
            return hasCJK ? size * 0.04 : 0.0
        }
    }

    private static func buildCascadedFont(for role: MusicTypographyRole, size: CGFloat) -> Font {
        #if canImport(UIKit)
        let uiWeight: UIFont.Weight
        let isItalicWestern: Bool
        switch role {
        case .songTitle:
            uiWeight = .semibold
            isItalicWestern = false
        case .subtitle, .lyricTranslation:
            uiWeight = .regular
            isItalicWestern = false
        case .lyricActive:
            uiWeight = .medium
            isItalicWestern = true
        case .lyricSecondary:
            uiWeight = .regular
            isItalicWestern = true
        }

        // 1. Primary Western font: Apple New York Serif (with true Italic for English lyrics)
        var baseDescriptor = UIFont.systemFont(ofSize: size, weight: uiWeight).fontDescriptor
        if let serifDescriptor = baseDescriptor.withDesign(.serif) {
            baseDescriptor = serifDescriptor
        }
        if isItalicWestern {
            let combinedTraits = baseDescriptor.symbolicTraits.union(.traitItalic)
            if let italicDescriptor = baseDescriptor.withSymbolicTraits(combinedTraits) {
                baseDescriptor = italicDescriptor
            }
        }

        // 2. Prioritized CJK fallback descriptors (never falls back to PingFang SC / YaHei)
        let cascadeNames = resolvedCJKCascadeNames(for: role, size: size)
        if !cascadeNames.isEmpty {
            let cascadeDescriptors = cascadeNames.map { name in
                UIFontDescriptor(fontAttributes: [.name: name])
            }
            baseDescriptor = baseDescriptor.addingAttributes([
                .cascadeList: cascadeDescriptors
            ])
        }

        // Bake all traits directly into UIFont before wrapping in SwiftUI.Font so SwiftUI never strips .cascadeList
        let uiFont = UIFont(descriptor: baseDescriptor, size: size)
        return Font(uiFont)
        #else
        switch role {
        case .songTitle:
            return .system(size: size, weight: .semibold, design: .serif)
        case .subtitle, .lyricTranslation:
            return .system(size: size, weight: .regular, design: .serif)
        case .lyricActive:
            return .system(size: size, weight: .medium, design: .serif).italic()
        case .lyricSecondary:
            return .system(size: size, weight: .regular, design: .serif).italic()
        }
        #endif
    }

    #if canImport(UIKit)
    private static func resolvedCJKCascadeNames(for role: MusicTypographyRole, size: CGFloat) -> [String] {
        let explicitCandidates: [String]
        let familyFallbacks: [(family: String, preferBold: Bool)]

        switch role {
        case .songTitle:
            explicitCandidates = [
                // Bundled / installed open-source Songti (highest priority)
                "NotoSerifSC-SemiBold",
                "NotoSerifSC-Bold",
                "SourceHanSerifCN-SemiBold",
                "SourceHanSerifSC-SemiBold",
                // Apple iOS Songti SC PostScript names
                "STSongti-SC-Bold",
                "SongtiSC-Bold",
                "STSongti-SC-Regular",
                "SongtiSC-Regular",
                "STSong",
                // Preinstalled iOS CJK Mincho Serif (guarantees non-PingFang serif even offline)
                "HiraMinProN-W6",
                "HiraMinProN-W3"
            ]
            familyFallbacks = [
                ("Noto Serif SC", true),
                ("Songti SC", true),
                ("Hiragino Mincho ProN", true)
            ]

        case .subtitle, .lyricTranslation:
            explicitCandidates = [
                "NotoSerifSC-Regular",
                "SourceHanSerifCN-Regular",
                "SourceHanSerifSC-Regular",
                "STSongti-SC-Regular",
                "SongtiSC-Regular",
                "STSongti-SC-Light",
                "STSong",
                "HiraMinProN-W3"
            ]
            familyFallbacks = [
                ("Noto Serif SC", false),
                ("Songti SC", false),
                ("Hiragino Mincho ProN", false)
            ]

        case .lyricActive, .lyricSecondary:
            explicitCandidates = [
                // Bundled / installed open-source Kaiti (LXGW WenKai / 霞鹜文楷)
                "LXGWWenKai-Regular",
                "LXGWWenKaiLite-Regular",
                "LXGWWenKaiGB-Regular",
                "LXGWWenKaiTC-Regular",
                // Apple iOS Kaiti SC PostScript names
                "STKaitiSC-Regular",
                "STKaiti-SC-Regular",
                "KaitiSC-Regular",
                "STKaiti",
                "STFangsong",
                // Editorial Songti fallback while Kaiti downloads (never PingFang)
                "STSongti-SC-Regular",
                "SongtiSC-Regular",
                "STSong",
                "HiraMinProN-W3"
            ]
            familyFallbacks = [
                ("LXGW WenKai", false),
                ("Kaiti SC", false),
                ("Songti SC", false),
                ("Hiragino Mincho ProN", false)
            ]
        }

        var available: [String] = []
        var seen = Set<String>()

        func appendIfInstalled(_ psName: String) {
            guard !seen.contains(psName), UIFont(name: psName, size: size) != nil else { return }
            seen.insert(psName)
            available.append(psName)
        }

        for candidate in explicitCandidates {
            appendIfInstalled(candidate)
        }

        // Also inspect dynamic system family catalogs in case iOS exposes a locale-suffixed PostScript name
        for (family, preferBold) in familyFallbacks {
            let names = UIFont.fontNames(forFamilyName: family)
            guard !names.isEmpty else { continue }
            let sorted = names.sorted { lhs, rhs in
                let lScore = fontMatchScore(lhs, preferBold: preferBold)
                let rScore = fontMatchScore(rhs, preferBold: preferBold)
                return lScore > rScore
            }
            for name in sorted {
                appendIfInstalled(name)
            }
        }

        return available
    }

    private static func fontMatchScore(_ name: String, preferBold: Bool) -> Int {
        let lower = name.lowercased()
        if preferBold {
            if lower.contains("semibold") { return 5 }
            if lower.contains("bold") || lower.contains("w6") { return 4 }
            if lower.contains("medium") { return 3 }
            if lower.contains("regular") || lower.contains("w3") { return 2 }
            return 1
        } else {
            if lower.contains("regular") || lower.contains("w3") { return 5 }
            if lower.contains("light") { return 3 }
            if lower.contains("medium") { return 2 }
            return 1
        }
    }
    #endif
}
