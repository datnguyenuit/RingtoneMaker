//
//  RingtoneWorkflow.swift
//  RingtoneMaker
//
//  Created by Nguyễn Thành Đạt on 25/4/26.
//

import Foundation
import UniformTypeIdentifiers

enum InputType: String, CaseIterable, Identifiable, Codable {
    case midi = "MIDI"
    case audio = "Audio"
    case sheet = "Sheet"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .midi:
            return "pianokeys"
        case .audio:
            return "waveform"
        case .sheet:
            return "music.quarternote.3"
        }
    }
}

enum MarimbaStyle: String, CaseIterable, Identifiable, Codable {
    case organic = "Organic"
    case classic = "Classic"
    case cute = "Cute"
    case chill = "Chill"
    case fast = "Fast"

    var id: String { rawValue }

    var accent: String {
        switch self {
        case .organic:
            return "Natural"
        case .classic:
            return "Amber"
        case .cute:
            return "Peach"
        case .chill:
            return "Teal"
        case .fast:
            return "Coral"
        }
    }
}

enum MIDIRemixMode: String, CaseIterable, Identifiable, Codable {
    case none = "None"
    case softBand = "Soft Band"
    case sparkle = "Sparkle"
    case cinematic = "Cinematic"

    var id: String { rawValue }

}

enum VisualizerStyle: String, CaseIterable, Identifiable, Codable {
    case circularBars = "circularBars"
    case horizontalBars = "horizontalBars"
    case linearStroke = "linearStroke"
    case concentricRings = "concentricRings"
    case blob = "blob"
    case mirrorBars = "mirrorBars"
    case neonTunnel = "neonTunnel"
    case particleOrbit = "particleOrbit"
    case spectrumGrid = "spectrumGrid"
    case ribbonWave = "ribbonWave"

    var id: String { rawValue }
}

enum VisualizerColorPalette: String, CaseIterable, Identifiable, Codable {
    case iconNeon = "iconNeon"
    case aurora = "aurora"
    case candy = "candy"
    case ocean = "ocean"
    case sunset = "sunset"
    case monoGlow = "monoGlow"

    var id: String { rawValue }
}

enum VideoOverlayTint: String, CaseIterable, Identifiable, Codable {
    case none = "none"
    case softDark = "softDark"
    case neonPink = "neonPink"
    case cyanBlue = "cyanBlue"
    case sunset = "sunset"
    case deepViolet = "deepViolet"

    var id: String { rawValue }
}

struct SMVWavePreset: Equatable {
    let fileName: String
    let sensitivity: String
    let colors: [String]
    let pointCount: Int
    let shapeType: String
    let bassScale: Double

    var summary: String {
        "\(fileName) • \(shapeType) • \(pointCount) points • \(sensitivity)"
    }

    var suggestedStyle: VisualizerStyle {
        switch shapeType.lowercased() {
        case "circle", "circular", "radial":
            return .circularBars
        case "line", "stroke", "path":
            return .linearStroke
        default:
            return .horizontalBars
        }
    }

    static func load(from url: URL) throws -> SMVWavePreset {
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data)
        guard let root = object as? [String: Any] else {
            throw SMVPresetError.invalidRoot
        }

        let canvasPreset = root["canvasPreset"] as? [String: Any]
        let visualizer = canvasPreset?["visualizer"] as? [String: Any]
        let sensitivity = canvasPreset?["spectrumSensitivity"] as? String ?? "medium"
        let bassScale = visualizer?["bassScale"] as? Double ?? 1

        let visualizerPreset = root["visualizerPreset"] as? [String: Any]
        let configurations = visualizerPreset?["configurations"] as? [[String: Any]] ?? []
        let colors = configurations
            .compactMap { $0["color"] as? String }
            .filter { !$0.isEmpty }
        let firstShape = configurations.first?["shape"] as? [String: Any]
        let shapeType = firstShape?["type"] as? String ?? "wave"
        let pointCount = configurations
            .compactMap { $0["pointCount"] as? Int }
            .max() ?? 48

        return SMVWavePreset(
            fileName: url.lastPathComponent,
            sensitivity: sensitivity,
            colors: colors.isEmpty ? ["#ffb703", "#219ebc"] : Array(colors.prefix(4)),
            pointCount: pointCount,
            shapeType: shapeType,
            bassScale: bassScale
        )
    }
}

enum SMVPresetError: LocalizedError {
    case invalidRoot

    var errorDescription: String? {
        "File SMV không đúng cấu trúc JSON preset."
    }
}

enum ExportFormat: String, CaseIterable, Identifiable, Codable {
    case mp3 = "MP3"
    case m4r = "M4R"

    var id: String { rawValue }

    var isImplemented: Bool {
        true
    }
}

enum VideoAspectRatio: String, CaseIterable, Identifiable, Codable {
    case portrait = "9:16"
    case landscape = "16:9"
    case square = "1:1"

    var id: String { rawValue }

    var pixelSize: (width: Int, height: Int) {
        switch self {
        case .portrait:
            return (1080, 1920)
        case .landscape:
            return (1920, 1080)
        case .square:
            return (1080, 1080)
        }
    }
}

enum VideoQuality: String, CaseIterable, Identifiable, Codable {
    case hd720 = "HD 720p"
    case hd1080 = "HD 1080p"

    var id: String { rawValue }
}

enum VideoFrameRate: Int, CaseIterable, Identifiable, Codable {
    case fps30 = 30
    case fps60 = 60

    var id: Int { rawValue }
    var label: String { "\(rawValue)" }
}

enum VisualBackgroundKind: String, Equatable {
    case image
    case video
}

struct VisualBackgroundMedia: Equatable {
    let url: URL
    let kind: VisualBackgroundKind
}

struct RingtoneDraft: Equatable {
    var fileName: String = "ringtone_sketch.mid"
    var importedFileURL: URL?
    var inputType: InputType = .midi
    var trimStart: Double = 0
    var trimDuration: Double = 22
    var useFullDuration: Bool = true
    var usesIntro: Bool = true
    var useCustomIntroDuration: Bool = false
    var customIntroDuration: Double = 2.5
    var style: MarimbaStyle = .organic
    var remixMode: MIDIRemixMode = .none
    var wavePreset: SMVWavePreset?
    var visualizerStyle: VisualizerStyle = .circularBars
    var visualizerPalette: VisualizerColorPalette = .iconNeon
    var videoOverlayTint: VideoOverlayTint = .deepViolet
    var videoAspectRatio: VideoAspectRatio = .portrait
    var videoQuality: VideoQuality = .hd1080
    var videoFrameRate: VideoFrameRate = .fps30
    var videoCompressionQuality: Double = 0.7
    var backgroundImageURL: URL?
    var backgroundMedia: [VisualBackgroundMedia] = []
    var avatarImageURL: URL?
    var rotatesAvatar = true
    var exportFormat: ExportFormat = .m4r
    var isSaved = false
    var isShared = false
    var importedDuration: Double?

    var previewTitle: String {
        remixMode == .none ? "\(style.rawValue) Tone" : "\(style.rawValue) Tone + \(remixMode.rawValue)"
    }

    var trimDescription: String {
        if useFullDuration {
            return "Full song"
        }

        return "\(Self.clockLabel(trimDuration)) from \(Self.clockLabel(trimStart))"
    }

    var exportFileName: String {
        let baseName = fileName.split(separator: ".").first.map(String.init) ?? "ringtone"
        let remixSuffix = remixMode == .none ? "" : "_\(remixMode.rawValue.lowercased().replacingOccurrences(of: " ", with: "_"))"
        return "\(baseName)_\(style.rawValue.lowercased())\(remixSuffix).\(exportFormat.rawValue.lowercased())"
    }

    var videoFileName: String {
        let baseName = fileName.split(separator: ".").first.map(String.init) ?? "ringtone"
        return "\(baseName)_visualizer_\(videoAspectRatio.rawValue.replacingOccurrences(of: ":", with: "x")).mp4"
    }

    var canExport: Bool {
        let durationIsAllowed = trimDuration > 0
        return durationIsAllowed && supportsExport && supportsSelectedExportFormat && selectedRangeIsValid
    }

    var supportsPreview: Bool {
        importedFileURL != nil
    }

    var supportsExport: Bool {
        importedFileURL != nil
    }

    var supportsSelectedExportFormat: Bool {
        exportFormat.isImplemented
    }

    var importSummary: String {
        if let importedDuration = sanitizedImportedDuration {
            return "\(fileName) • \(Self.clockLabel(importedDuration))"
        }

        return fileName
    }

    mutating func applyImportedFile(_ url: URL) {
        importedFileURL = url
        fileName = url.lastPathComponent
        inputType = InputType.detect(from: url) ?? inputType
        trimStart = 0
        useFullDuration = true
        useCustomIntroDuration = false
        customIntroDuration = 2.5
        importedDuration = nil
        isSaved = false
        isShared = false
    }

    var trimEnd: Double {
        trimStart + trimDuration
    }

    var sanitizedImportedDuration: Double? {
        guard let importedDuration, importedDuration.isFinite, importedDuration > 0 else {
            return nil
        }
        return importedDuration
    }

    var trimRangeSummary: String {
        "\(Self.clockLabel(trimStart)) - \(Self.clockLabel(trimEnd))"
    }

    static func clockLabel(_ seconds: Double) -> String {
        let rounded = max(Int(seconds.rounded()), 0)
        let minutes = rounded / 60
        let secondsPart = rounded % 60
        return String(format: "%d:%02d", minutes, secondsPart)
    }

    var maxTrimStart: Double {
        guard let importedDuration = sanitizedImportedDuration, trimDuration.isFinite else { return 0 }
        return max(importedDuration - trimDuration, 0)
    }

    var hasAdjustableTrimStart: Bool {
        maxTrimStart >= 1
    }

    var supportsIntroCustomization: Bool {
        importedFileURL != nil
    }

    var sanitizedCustomIntroDuration: Double {
        min(max(customIntroDuration, 0.4), 8.0)
    }

    var selectedRangeIsValid: Bool {
        guard trimStart.isFinite, trimDuration.isFinite else { return false }
        guard let importedDuration = sanitizedImportedDuration else { return supportsExport }
        return trimStart >= 0 && trimEnd <= importedDuration + 0.001
    }

    mutating func alignTrimWindow() {
        guard let importedDuration = sanitizedImportedDuration else {
            trimStart = 0
            trimDuration = 22
            return
        }

        if useFullDuration {
            trimStart = 0
            trimDuration = min(max(trimDuration, 0.1), importedDuration)
            return
        }

        trimDuration = min(max(trimDuration, 0.5), importedDuration)
        trimStart = min(max(trimStart, 0), max(importedDuration - trimDuration, 0))
        customIntroDuration = sanitizedCustomIntroDuration
    }

    static func snapshotDemo() -> RingtoneDraft {
        var draft = RingtoneDraft()
        draft.fileName = "Aurora Loop.mid"
        draft.importedFileURL = Bundle.main.url(forResource: "iPhoneOpeningRingtone", withExtension: "mid")
            ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("snapshot-demo.mid")
        draft.inputType = .midi
        draft.importedDuration = 44
        draft.trimStart = 8
        draft.trimDuration = 26
        draft.useFullDuration = false
        draft.usesIntro = true
        draft.useCustomIntroDuration = true
        draft.customIntroDuration = 2.4
        draft.style = .organic
        draft.remixMode = .softBand
        draft.visualizerStyle = .particleOrbit
        draft.visualizerPalette = .iconNeon
        draft.videoOverlayTint = .deepViolet
        draft.videoAspectRatio = .portrait
        draft.videoQuality = .hd1080
        draft.videoFrameRate = .fps30
        draft.videoCompressionQuality = 0.82
        draft.exportFormat = .m4r
        return draft
    }
}

extension InputType {
    static func detect(from url: URL) -> InputType? {
        let ext = url.pathExtension.lowercased()

        switch ext {
        case "mid", "midi":
            return .midi
        case "wav", "mp3", "m4a", "aac", "aiff", "caf":
            return .audio
        case "json", "pdf", "png", "jpg", "jpeg":
            return .sheet
        default:
            if let fileType = UTType(filenameExtension: ext) {
                if fileType.conforms(to: .audio) {
                    return .audio
                }
                if fileType.conforms(to: .midi) {
                    return .midi
                }
                if fileType.conforms(to: .pdf) || fileType.conforms(to: .image) {
                    return .sheet
                }
                if fileType.conforms(to: .json) {
                    return .sheet
                }
            }

            return nil
        }
    }
}
