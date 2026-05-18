//
//  RingtoneHistory.swift
//  RingtoneMaker
//
//  Created by Codex on 3/5/26.
//

import Foundation
import Combine

enum RingtoneHistoryKind: String, Codable {
    case imported
    case audioExport
    case videoExport
}

struct RingtoneHistoryItem: Codable, Identifiable, Equatable {
    let id: UUID
    let kind: RingtoneHistoryKind
    let fileName: String
    let createdAt: Date
    let inputType: InputType
    let duration: Double?
    let sourcePath: String
    let outputPath: String?
    let exportFormat: ExportFormat?
    let videoAspectRatio: VideoAspectRatio?
    let visualizerStyle: VisualizerStyle?
    let visualizerPalette: VisualizerColorPalette?
    let videoOverlayTint: VideoOverlayTint?
    let rotatesAvatar: Bool?
    let usesIntro: Bool?
    let useCustomIntroDuration: Bool?
    let customIntroDuration: Double?

    var sourceURL: URL {
        URL(fileURLWithPath: sourcePath)
    }

    var outputURL: URL? {
        outputPath.map(URL.init(fileURLWithPath:))
    }
}

@MainActor
final class RingtoneHistoryStore: ObservableObject {
    @Published private(set) var items: [RingtoneHistoryItem] = []

    private let storageKey = "localRingtoneHistoryItems"
    private let maxItems = 20

    init() {
        load()
    }

    func addImportedDraft(_ draft: RingtoneDraft) {
        guard let sourceURL = draft.importedFileURL else { return }

        do {
            let persistedSource = try persistFile(sourceURL, folderName: "Sources")
            let item = RingtoneHistoryItem(
                id: UUID(),
                kind: .imported,
                fileName: draft.fileName,
                createdAt: Date(),
                inputType: draft.inputType,
                duration: draft.sanitizedImportedDuration,
                sourcePath: persistedSource.path,
                outputPath: nil,
                exportFormat: nil,
                videoAspectRatio: nil,
                visualizerStyle: draft.visualizerStyle,
                visualizerPalette: draft.visualizerPalette,
                videoOverlayTint: draft.videoOverlayTint,
                rotatesAvatar: draft.rotatesAvatar,
                usesIntro: draft.usesIntro,
                useCustomIntroDuration: draft.useCustomIntroDuration,
                customIntroDuration: draft.sanitizedCustomIntroDuration
            )
            insert(item)
        } catch {
            assertionFailure("Could not save local import history: \(error.localizedDescription)")
        }
    }

    func addExportedDraft(_ draft: RingtoneDraft, outputURL: URL, kind: RingtoneHistoryKind) {
        guard let sourceURL = draft.importedFileURL else { return }

        do {
            let persistedSource = try persistFile(sourceURL, folderName: "Sources")
            let persistedOutput = try persistFile(outputURL, folderName: "Exports")
            let item = RingtoneHistoryItem(
                id: UUID(),
                kind: kind,
                fileName: draft.fileName,
                createdAt: Date(),
                inputType: draft.inputType,
                duration: draft.sanitizedImportedDuration,
                sourcePath: persistedSource.path,
                outputPath: persistedOutput.path,
                exportFormat: kind == .audioExport ? draft.exportFormat : nil,
                videoAspectRatio: kind == .videoExport ? draft.videoAspectRatio : nil,
                visualizerStyle: draft.visualizerStyle,
                visualizerPalette: draft.visualizerPalette,
                videoOverlayTint: draft.videoOverlayTint,
                rotatesAvatar: draft.rotatesAvatar,
                usesIntro: draft.usesIntro,
                useCustomIntroDuration: draft.useCustomIntroDuration,
                customIntroDuration: draft.sanitizedCustomIntroDuration
            )
            insert(item)
        } catch {
            assertionFailure("Could not save local export history: \(error.localizedDescription)")
        }
    }

    func draft(from item: RingtoneHistoryItem) -> RingtoneDraft? {
        guard FileManager.default.fileExists(atPath: item.sourcePath) else {
            remove(item)
            return nil
        }

        var restored = RingtoneDraft()
        restored.fileName = item.fileName
        restored.importedFileURL = item.sourceURL
        restored.inputType = item.inputType
        restored.importedDuration = item.duration
        restored.trimStart = 0
        restored.trimDuration = item.duration ?? restored.trimDuration
        restored.useFullDuration = true
        restored.usesIntro = item.usesIntro ?? true
        restored.useCustomIntroDuration = item.useCustomIntroDuration ?? false
        restored.customIntroDuration = item.customIntroDuration ?? restored.customIntroDuration
        if let exportFormat = item.exportFormat {
            restored.exportFormat = exportFormat
        }
        if let videoAspectRatio = item.videoAspectRatio {
            restored.videoAspectRatio = videoAspectRatio
        }
        if let visualizerStyle = item.visualizerStyle {
            restored.visualizerStyle = visualizerStyle
        }
        if let visualizerPalette = item.visualizerPalette {
            restored.visualizerPalette = visualizerPalette
        }
        if let videoOverlayTint = item.videoOverlayTint {
            restored.videoOverlayTint = videoOverlayTint
        }
        if let rotatesAvatar = item.rotatesAvatar {
            restored.rotatesAvatar = rotatesAvatar
        }
        restored.alignTrimWindow()
        return restored
    }

    func remove(_ item: RingtoneHistoryItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items = []
        save()
    }

    private func insert(_ item: RingtoneHistoryItem) {
        items.removeAll { existing in
            existing.fileName == item.fileName
                && existing.inputType == item.inputType
                && existing.kind == item.kind
        }
        items.insert(item, at: 0)
        if items.count > maxItems {
            items = Array(items.prefix(maxItems))
        }
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else {
            items = []
            return
        }

        items = (try? JSONDecoder().decode([RingtoneHistoryItem].self, from: data)) ?? []
    }

    private func save() {
        let data = try? JSONEncoder().encode(items)
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    private func persistFile(_ sourceURL: URL, folderName: String) throws -> URL {
        let directory = try historyDirectory().appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let safeName = sourceURL.lastPathComponent.replacingOccurrences(of: "/", with: "-")
        let destinationURL = directory
            .appendingPathComponent("\(UUID().uuidString)-\(safeName)")

        try? FileManager.default.removeItem(at: destinationURL)
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        return destinationURL
    }

    private func historyDirectory() throws -> URL {
        guard let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let directory = baseURL.appendingPathComponent("RingtoneMakerHistory", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
