import Foundation

struct ColorModeDescriptor: Equatable {
    let bitDepth: Int
    let rawColorMode: String
    let hdrMode: String
    let isYCbCr: Bool

    let dynamicRangeLabel: String
    let encodingLabel: String
    let chromaLabel: String?
    let rangeLabel: String?

    init(bitDepth: Int, rawColorMode: String, hdrMode: String, isYCbCr: Bool? = nil) {
        self.bitDepth = bitDepth
        self.rawColorMode = rawColorMode
        self.hdrMode = hdrMode

        let lower = rawColorMode.lowercased()

        // Dynamic range
        if hdrMode.caseInsensitiveCompare("SDR") != .orderedSame && !hdrMode.isEmpty {
            if hdrMode.lowercased().contains("dolby") {
                self.dynamicRangeLabel = "Dolby Vision"
            } else {
                self.dynamicRangeLabel = hdrMode
            }
        } else if lower.contains("hdr10") {
            self.dynamicRangeLabel = "HDR10"
        } else if lower.contains("dolby") {
            self.dynamicRangeLabel = "Dolby Vision"
        } else if lower.contains("hlg") {
            self.dynamicRangeLabel = "HLG"
        } else {
            self.dynamicRangeLabel = "SDR"
        }

        // Encoding & chroma
        let detectedYCbCr = isYCbCr ?? (lower.contains("ycbcr") || lower.contains("444") || lower.contains("422") || lower.contains("420"))
        self.isYCbCr = detectedYCbCr

        if lower == "auto" {
            self.encodingLabel = "自动"
            self.chromaLabel = nil
            self.rangeLabel = nil
        } else {
            if lower.contains("rgb") {
                self.encodingLabel = "RGB"
                self.chromaLabel = nil
            } else if detectedYCbCr {
                self.encodingLabel = "YCbCr"
                if lower.contains("444") {
                    self.chromaLabel = "4:4:4"
                } else if lower.contains("422") {
                    self.chromaLabel = "4:2:2"
                } else if lower.contains("420") {
                    self.chromaLabel = "4:2:0"
                } else {
                    self.chromaLabel = nil
                }
            } else {
                self.encodingLabel = rawColorMode
                self.chromaLabel = nil
            }

            if lower.contains("full") {
                self.rangeLabel = "全范围"
            } else if lower.contains("limited") {
                self.rangeLabel = "范围有限"
            } else {
                self.rangeLabel = nil
            }
        }
    }

    init(modeInfo: CMLColorModeInfo) {
        self.init(
            bitDepth: modeInfo.bitDepth,
            rawColorMode: modeInfo.colorMode,
            hdrMode: modeInfo.hdrMode,
            isYCbCr: modeInfo.isYCbCr
        )
    }

    var isSDR: Bool {
        dynamicRangeLabel == "SDR"
    }

    var isFullRange: Bool {
        rangeLabel == "全范围"
    }

    var isRGB: Bool {
        encodingLabel == "RGB"
    }

    var shortLabel: String {
        var parts: [String] = ["\(bitDepth) 位", dynamicRangeLabel]
        if let chroma = chromaLabel {
            parts.append("\(encodingLabel) \(chroma)")
        } else {
            parts.append(encodingLabel)
        }
        if let range = rangeLabel {
            parts.append(range)
        }
        return parts.joined(separator: " · ")
    }

    /// Sort key: SDR before HDR, RGB before YCbCr, Full before Limited, higher chroma before lower, higher bitDepth first
    var sortTuple: (Int, Int, Int, Int, Int) {
        let hdrRank = isSDR ? 0 : 1
        let encRank = isRGB ? 0 : 1
        let rangeRank = isFullRange ? 0 : 1
        let chromaRank: Int
        switch chromaLabel {
        case nil: chromaRank = 0
        case "4:4:4": chromaRank = 1
        case "4:2:2": chromaRank = 2
        case "4:2:0": chromaRank = 3
        default: chromaRank = 4
        }
        return (hdrRank, encRank, rangeRank, chromaRank, -bitDepth)
    }
}

struct LockedColorRule: Codable, Equatable {
    let displayUniqueId: String
    var displayName: String
    let colorMode: String
    let bitDepth: Int
    let hdrMode: String

    var descriptor: ColorModeDescriptor {
        ColorModeDescriptor(bitDepth: bitDepth, rawColorMode: colorMode, hdrMode: hdrMode)
    }

    func matches(_ mode: CMLColorModeInfo?) -> Bool {
        guard let mode = mode else { return false }
        return mode.bitDepth == bitDepth &&
            mode.colorMode == colorMode &&
            (hdrMode.isEmpty || mode.hdrMode == hdrMode)
    }
}
