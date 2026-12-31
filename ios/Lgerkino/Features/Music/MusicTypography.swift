import SwiftUI
#if canImport(UIKit)
import CoreText
import UIKit
#endif

// MARK: - Editorial CJK + Upright Roman Humanist Serif Typography System
// English lyrics & titles use upright Roman humanist serif (New York / Cormorant Garamond fallback — NO italic);
// CJK cascades to Source Han Serif SC / Songti SC SemiBold (titles) and LXGW WenKai / Kaiti SC (lyrics) with +0.03em tracking.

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
        let scriptBucket: Int // 0 = cascaded, 1 = latin-only upright Roman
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
            revision: fontRevision,
            scriptBucket: 0
        )
        if let cached = fontCache[key] {
            return cached
        }
        let resolved = Self.buildCascadedFont(for: role, size: size)
        fontCache[key] = resolved
        return resolved
    }

    /// Upright Roman humanist serif specifically for Latin runs inside mixed CJK/Latin lines.
    func latinUprightFont(for role: MusicTypographyRole, size: CGFloat) -> Font {
        let key = CacheKey(
            role: role,
            sizeTenths: Int((size * 10).rounded()),
            revision: fontRevision,
            scriptBucket: 1
        )
        if let cached = fontCache[key] {
            return cached
        }
        let resolved = Self.buildUprightLatinFont(for: role, size: size)
        fontCache[key] = resolved
        return resolved
    }

    // MARK: - Script Classification Helpers

    /// Returns true if the Unicode scalar is a CJK ideograph or full-width CJK punctuation.
    static func isCJKScalar(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (0x4E00...0x9FFF).contains(v)
            || (0x3400...0x4DBF).contains(v)
            || (0xF900...0xFAFF).contains(v)
            || (0x3000...0x303F).contains(v)
            || (0xFF00...0xFFEF).contains(v)
            || (0x3040...0x30FF).contains(v)
            || (0xAC00...0xD7AF).contains(v)
    }

    /// Returns true if the Unicode scalar is a visible ASCII/Latin letter or digit.
    static func isLatinScalar(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (0x0041...0x005A).contains(v)
            || (0x0061...0x007A).contains(v)
            || (0x0030...0x0039).contains(v)
            || (0x00C0...0x024F).contains(v)
    }

    /// Returns true if the string contains any CJK ideographs or full-width CJK punctuation.
    static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isCJKScalar)
    }

    /// Returns true if the string contains any Latin letters or digits.
    static func containsLatin(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isLatinScalar)
    }

    /// Editorial letter spacing (`+0.03em` on CJK song titles & lyrics; calm upright rhythm for pure Latin).
    static func tracking(for role: MusicTypographyRole, size: CGFloat, text: String) -> CGFloat {
        let hasCJK = containsCJK(text)
        switch role {
        case .songTitle:
            return hasCJK ? size * 0.03 : -0.15
        case .subtitle:
            return hasCJK ? size * 0.03 : 0.0
        case .lyricActive, .lyricSecondary:
            return hasCJK ? size * 0.03 : 0.0
        case .lyricTranslation:
            return hasCJK ? size * 0.03 : 0.0
        }
    }

    // MARK: - Mixed CJK ↔ Latin Optical Lyric Formatter
    // Automatically injects 0.25em optical spacing (`\u{2005}` Four-Per-Em Space) at CJK↔Latin boundaries
    // and applies `-0.5pt` baseline offset on Latin runs inside mixed lines.

    struct MixedLyricRun: Sendable {
        let text: String
        let isLatin: Bool
    }

    /// Tokenizes text into contiguous CJK/neutral and Latin runs, inserting `\u{2005}` (0.25em)
    /// wherever a CJK glyph directly abuts a Latin glyph without existing whitespace.
    static func tokenizeMixedLyric(_ text: String) -> (runs: [MixedLyricRun], isMixed: Bool) {
        guard !text.isEmpty else { return ([], false) }
        let hasCJK = containsCJK(text)
        let hasLatin = containsLatin(text)
        let isMixed = hasCJK && hasLatin

        guard isMixed else {
            return ([MixedLyricRun(text: text, isLatin: hasLatin && !hasCJK)], false)
        }

        enum ScalarClass {
            case cjk
            case latin
            case neutral
        }

        func classify(_ scalar: Unicode.Scalar) -> ScalarClass {
            if isCJKScalar(scalar) { return .cjk }
            if isLatinScalar(scalar) { return .latin }
            return .neutral
        }

        var runs: [MixedLyricRun] = []
        var buffer = ""
        var currentIsLatin = false
        var lastSignificant: ScalarClass? = nil
        var sawWhitespaceSinceSignificant = false
        var isFirst = true

        for scalar in text.unicodeScalars {
            let cls = classify(scalar)
            let isSpace = scalar.properties.isWhitespace

            if isSpace {
                buffer.unicodeScalars.append(scalar)
                sawWhitespaceSinceSignificant = true
                continue
            }

            if cls == .neutral {
                // Keep punctuation attached cleanly to current run (apostrophes/hyphens stay with Latin)
                buffer.unicodeScalars.append(scalar)
                continue
            }

            let nextIsLatin = (cls == .latin)

            if isFirst {
                currentIsLatin = nextIsLatin
                isFirst = false
            } else if let prev = lastSignificant, prev != cls {
                // Flush previous run
                if !buffer.isEmpty {
                    runs.append(MixedLyricRun(text: buffer, isLatin: currentIsLatin))
                    buffer = ""
                }
                // Inject 0.25em Four-Per-Em optical spacer if boundary has no whitespace
                if !sawWhitespaceSinceSignificant {
                    runs.append(MixedLyricRun(text: "\u{2005}", isLatin: false))
                }
                currentIsLatin = nextIsLatin
            } else if nextIsLatin != currentIsLatin {
                if !buffer.isEmpty {
                    runs.append(MixedLyricRun(text: buffer, isLatin: currentIsLatin))
                    buffer = ""
                }
                currentIsLatin = nextIsLatin
            }

            buffer.unicodeScalars.append(scalar)
            lastSignificant = cls
            sawWhitespaceSinceSignificant = false
        }

        if !buffer.isEmpty {
            runs.append(MixedLyricRun(text: buffer, isLatin: currentIsLatin))
        }

        return (runs, true)
    }

    /// Formats a lyric string into a SwiftUI `Text` with:
    /// - Upright Roman humanist serif for Latin runs (no italics)
    /// - Songti / LXGW WenKai / Kaiti for CJK runs
    /// - Automatic `0.25em` optical spacing (`\u{2005}`) at CJK↔Latin boundaries
    /// - `-0.5pt` baseline offset on Latin runs inside mixed CJK+Latin lines
    @MainActor
    static func formattedMixedLyric(
        _ text: String,
        role: MusicTypographyRole = .lyricActive,
        size: CGFloat,
        color: Color,
        baselineOffsetLatin: CGFloat = -0.5
    ) -> Text {
        let baseFont = shared.font(for: role, size: size)
        let latinFont = shared.latinUprightFont(for: role, size: size)
        let kerning = tracking(for: role, size: size, text: text)
        let tokenized = tokenizeMixedLyric(text)

        guard tokenized.isMixed else {
            return Text(text)
                .font(tokenized.runs.first?.isLatin == true ? latinFont : baseFont)
                .kerning(kerning)
                .foregroundColor(color)
        }

        var composed = Text("")
        for run in tokenized.runs {
            if run.isLatin {
                composed = composed + Text(run.text)
                    .font(latinFont)
                    .baselineOffset(baselineOffsetLatin)
                    .foregroundColor(color)
            } else {
                composed = composed + Text(run.text)
                    .font(baseFont)
                    .kerning(kerning)
                    .foregroundColor(color)
            }
        }
        return composed
    }

    /// Formats a word-by-word timed lyric segment cleanly matching its neighboring script context.
    @MainActor
    static func formattedMixedLyricWords(
        words: [MusicLyricWord],
        effectiveTime: TimeInterval,
        role: MusicTypographyRole,
        size: CGFloat,
        sungColor: Color,
        unsungColor: Color,
        lineIsMixed: Bool,
        baselineOffsetLatin: CGFloat = -0.5
    ) -> Text {
        let baseFont = shared.font(for: role, size: size)
        let latinFont = shared.latinUprightFont(for: role, size: size)
        let fullText = words.map(\.text).joined()
        let useLatin = !lineIsMixed && containsLatin(fullText) && !containsCJK(fullText)
        let kerning = tracking(for: role, size: size, text: fullText)

        var composed = Text("")
        var previousTailClass: Bool? = nil // nil = unknown, true = Latin, false = CJK

        for word in words {
            let prog = word.progress(at: effectiveTime)
            let wordColor: Color
            if prog >= 0.99 {
                wordColor = sungColor
            } else if prog > 0.02 {
                // Start at the same opacity as waiting words to avoid a dark flash.
                wordColor = sungColor.opacity(0.76 + prog * 0.24)
            } else {
                wordColor = unsungColor
            }

            if lineIsMixed {
                let firstScalar = word.text.unicodeScalars.first(where: { !$0.properties.isWhitespace })
                let startsWithSpace = word.text.unicodeScalars.first?.properties.isWhitespace ?? false
                if let prevIsLatin = previousTailClass,
                   let first = firstScalar,
                   !startsWithSpace {
                    let curIsLatin = isLatinScalar(first)
                    let curIsCJK = isCJKScalar(first)
                    if (prevIsLatin && curIsCJK) || (!prevIsLatin && curIsLatin) {
                        composed = composed + Text("\u{2005}")
                            .font(baseFont)
                            .foregroundColor(wordColor)
                    }
                }

                let tokenized = tokenizeMixedLyric(word.text)
                for run in tokenized.runs {
                    if run.isLatin {
                        composed = composed + Text(run.text)
                            .font(latinFont)
                            .baselineOffset(baselineOffsetLatin)
                            .foregroundColor(wordColor)
                    } else {
                        composed = composed + Text(run.text)
                            .font(baseFont)
                            .kerning(kerning)
                            .foregroundColor(wordColor)
                    }
                }

                if let lastSig = word.text.unicodeScalars.reversed().first(where: { isLatinScalar($0) || isCJKScalar($0) }) {
                    previousTailClass = isLatinScalar(lastSig)
                }
            } else {
                composed = composed + Text(word.text)
                    .font(useLatin ? latinFont : baseFont)
                    .kerning(kerning)
                    .foregroundColor(wordColor)
            }
        }
        return composed
    }

    // MARK: - Font Builders (Strictly Upright Roman — ZERO .traitItalic!)

    private static func buildUprightLatinFont(for role: MusicTypographyRole, size: CGFloat) -> Font {
        #if canImport(UIKit)
        let uiWeight: UIFont.Weight
        let preferMedium: Bool
        switch role {
        case .songTitle:
            uiWeight = .semibold
            preferMedium = true
        case .subtitle, .lyricTranslation:
            uiWeight = .regular
            preferMedium = false
        case .lyricActive:
            uiWeight = .medium
            preferMedium = true
        case .lyricSecondary:
            uiWeight = .regular
            preferMedium = false
        }

        // Prefer bundled/installed Cormorant Garamond upright Roman for lyrics if present; else Apple New York Serif
        if role == .lyricActive || role == .lyricSecondary {
            let candidates = preferMedium
                ? ["CormorantGaramond-Medium", "CormorantGaramond-SemiBold", "CormorantGaramond-Regular"]
                : ["CormorantGaramond-Regular", "CormorantGaramond-Light"]
            for name in candidates {
                if let custom = UIFont(name: name, size: size) {
                    return Font(custom)
                }
            }
        }

        var descriptor = UIFont.systemFont(ofSize: size, weight: uiWeight).fontDescriptor
        if let serifDescriptor = descriptor.withDesign(.serif) {
            descriptor = serifDescriptor
        }
        // Explicitly strip italic trait if ever inherited — upright Roman humanist serif only.
        let uprightTraits = descriptor.symbolicTraits.subtracting(.traitItalic)
        if let upright = descriptor.withSymbolicTraits(uprightTraits) {
            descriptor = upright
        }
        return Font(UIFont(descriptor: descriptor, size: size))
        #else
        switch role {
        case .songTitle:
            return .system(size: size, weight: .semibold, design: .serif)
        case .lyricActive:
            return .system(size: size, weight: .medium, design: .serif)
        case .subtitle, .lyricSecondary, .lyricTranslation:
            return .system(size: size, weight: .regular, design: .serif)
        }
        #endif
    }

    private static func buildCascadedFont(for role: MusicTypographyRole, size: CGFloat) -> Font {
        #if canImport(UIKit)
        let uiWeight: UIFont.Weight
        switch role {
        case .songTitle:
            uiWeight = .semibold
        case .subtitle, .lyricTranslation:
            uiWeight = .regular
        case .lyricActive:
            uiWeight = .medium
        case .lyricSecondary:
            uiWeight = .regular
        }

        // 1. Primary Western font: Upright Roman humanist serif (Apple New York Serif / Cormorant Garamond fallback — NO italic)
        var baseDescriptor: UIFontDescriptor?
        if role == .lyricActive || role == .lyricSecondary {
            let cormorantCandidates = role == .lyricActive
                ? ["CormorantGaramond-Medium", "CormorantGaramond-Regular"]
                : ["CormorantGaramond-Regular"]
            for name in cormorantCandidates {
                if let custom = UIFont(name: name, size: size) {
                    baseDescriptor = custom.fontDescriptor
                    break
                }
            }
        }

        if baseDescriptor == nil {
            var sysDesc = UIFont.systemFont(ofSize: size, weight: uiWeight).fontDescriptor
            if let serifDescriptor = sysDesc.withDesign(.serif) {
                sysDesc = serifDescriptor
            }
            let uprightTraits = sysDesc.symbolicTraits.subtracting(.traitItalic)
            if let uprightDescriptor = sysDesc.withSymbolicTraits(uprightTraits) {
                sysDesc = uprightDescriptor
            }
            baseDescriptor = sysDesc
        }

        guard var descriptor = baseDescriptor else {
            return .system(size: size, weight: .regular, design: .serif)
        }

        // 2. Prioritized CJK fallback descriptors (Source Han Serif SC / Songti SC SemiBold & LXGW WenKai / Kaiti SC)
        let cascadeNames = resolvedCJKCascadeNames(for: role, size: size)
        if !cascadeNames.isEmpty {
            let cascadeDescriptors = cascadeNames.map { name in
                UIFontDescriptor(fontAttributes: [.name: name])
            }
            descriptor = descriptor.addingAttributes([
                .cascadeList: cascadeDescriptors
            ])
        }

        // Bake all traits directly into UIFont before wrapping in SwiftUI.Font so SwiftUI never strips .cascadeList
        let uiFont = UIFont(descriptor: descriptor, size: size)
        return Font(uiFont)
        #else
        switch role {
        case .songTitle:
            return .system(size: size, weight: .semibold, design: .serif)
        case .lyricActive:
            return .system(size: size, weight: .medium, design: .serif)
        case .subtitle, .lyricSecondary, .lyricTranslation:
            return .system(size: size, weight: .regular, design: .serif)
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
                // Source Han Serif SC / Noto Serif SC SemiBold (highest priority)
                "SourceHanSerifSC-SemiBold",
                "SourceHanSerifCN-SemiBold",
                "NotoSerifSC-SemiBold",
                "NotoSerifSC-Bold",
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
                ("Source Han Serif SC", true),
                ("Noto Serif SC", true),
                ("Songti SC", true),
                ("Hiragino Mincho ProN", true)
            ]

        case .subtitle, .lyricTranslation:
            explicitCandidates = [
                "SourceHanSerifSC-Regular",
                "SourceHanSerifCN-Regular",
                "NotoSerifSC-Regular",
                "STSongti-SC-Regular",
                "SongtiSC-Regular",
                "STSongti-SC-Light",
                "STSong",
                "HiraMinProN-W3"
            ]
            familyFallbacks = [
                ("Source Han Serif SC", false),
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
                "SourceHanSerifSC-Regular",
                "STSongti-SC-Regular",
                "SongtiSC-Regular",
                "STSong",
                "HiraMinProN-W3"
            ]
            familyFallbacks = [
                ("LXGW WenKai", false),
                ("Kaiti SC", false),
                ("Source Han Serif SC", false),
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

        for (family, preferBold) in familyFallbacks {
            let names = UIFont.fontNames(forFamilyName: family)
            guard !names.isEmpty else { continue }
            let sorted = names.sorted { lhs, rhs in
                fontMatchScore(lhs, preferBold: preferBold) > fontMatchScore(rhs, preferBold: preferBold)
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
