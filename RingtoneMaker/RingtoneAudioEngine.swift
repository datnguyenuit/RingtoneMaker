//
//  RingtoneAudioEngine.swift
//  RingtoneMaker
//
//  Created by Nguyễn Thành Đạt on 25/4/26.
//

@preconcurrency import AVFoundation
import AudioToolbox
import Combine
import Foundation
import Photos
import UIKit
import Vision

@MainActor
final class RingtoneAudioEngine: NSObject, ObservableObject {
    @Published private(set) var isPreviewing = false
    @Published private(set) var isPreparingPreview = false
    @Published private(set) var exportedURL: URL?
    @Published private(set) var statusMessage = AppLanguage.vietnamese.text("status.noImport")
    @Published private(set) var exportError: String?
    @Published private(set) var isExportingAudio = false
    @Published private(set) var isExportingVideo = false
    @Published private(set) var previewDiagnostics: [String] = []
    @Published private(set) var playbackProgress: Double = 0
    @Published private(set) var playbackElapsed: Double = 0
    @Published private(set) var playbackTimelinePosition: Double = 0
    @Published private(set) var playbackLevel: Double = 0
    @Published private(set) var trimPlaybackStart: Double = 0
    @Published private(set) var trimPlaybackDuration: Double = 0
    @Published private(set) var isPreviewingTrimSegment = false
    var language: AppLanguage = .vietnamese {
        didSet {
            if oldValue != language, !isPreviewing, !isPreparingPreview, exportedURL == nil, exportError == nil {
                statusMessage = tr("status.noImport")
            }
        }
    }

    private var audioPlayer: AVAudioPlayer?
    private var midiEngine: AVAudioEngine?
    private var midiSampler: AVAudioUnitSampler?
    private var midiSequencer: AVAudioSequencer?
    private var playbackTimer: AnyCancellable?
    private var playbackStartOffset: Double = 0
    private var playbackTimelineStart: Double = 0
    private var playbackDuration: Double = 0
    private var playbackStopGeneration = 0
    private var sheetArrangementCache: [URL: SheetMusicArrangement] = [:]
    private let midiIntroCrossfadeDuration = 0.34
    private let introTransitionOverlapDuration = 0.08
    private let introTransitionBodySettleDuration = 0.35
    private let introTransitionLeadingSilenceTrimLimit = 0.85

    private func tr(_ key: String) -> String {
        language.text(key)
    }

    private func tr(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: language.text(key), locale: Locale(identifier: language.rawValue), arguments: arguments)
    }

    func importFile(from sourceURL: URL, into draft: inout RingtoneDraft) throws {
        let storedURL = try copyImportedFile(from: sourceURL)
        draft.applyImportedFile(storedURL)
        previewDiagnostics = []
        appendPreviewDiagnostic("Imported file: \(storedURL.lastPathComponent)")
        appendPreviewDiagnostic("Input type: \(draft.inputType.rawValue)")

        if draft.inputType == .audio {
            let duration = try audioDuration(for: storedURL)
            guard duration.isFinite, duration > 0 else {
                throw AudioEngineError.invalidImportedDuration
            }
            draft.importedDuration = duration
            draft.trimDuration = duration
            draft.trimStart = 0
            draft.useFullDuration = true
            draft.alignTrimWindow()
            appendPreviewDiagnostic("Audio duration: \(duration)s")
            statusMessage = tr("status.audioImported")
        } else if draft.inputType == .midi {
            let duration = try midiDuration(for: storedURL)
            guard duration.isFinite, duration > 0 else {
                throw AudioEngineError.invalidImportedDuration
            }
            draft.importedDuration = duration
            draft.trimDuration = duration
            draft.trimStart = 0
            draft.useFullDuration = true
            draft.alignTrimWindow()
            appendPreviewDiagnostic("MIDI duration: \(duration)s")
            statusMessage = tr("status.midiImported")
        } else {
            let arrangement = try sheetArrangement(for: storedURL, style: draft.style)
            sheetArrangementCache[storedURL] = arrangement
            draft.importedDuration = arrangement.duration
            draft.trimDuration = arrangement.duration
            draft.trimStart = 0
            draft.useFullDuration = true
            draft.alignTrimWindow()
            appendPreviewDiagnostic("Sheet chords: \(arrangement.chordNames.joined(separator: ", "))")
            appendPreviewDiagnostic("Sheet melody notes: \(arrangement.melodyNotes.count)")
            if arrangement.hasDetectedMelody {
                statusMessage = tr("status.sheetMelody", arrangement.melodyNotes.count)
            } else {
                statusMessage = tr("status.sheetChords", arrangement.chordNames.count)
            }
        }

        exportedURL = nil
        exportError = nil
        stopPreview()
    }

    func togglePreview(for draft: RingtoneDraft) {
        guard draft.supportsPreview, let url = draft.importedFileURL else {
            exportError = tr("error.previewSourceRequired")
            return
        }

        if isPreviewing || isPreparingPreview {
            appendPreviewDiagnostic("Play button tapped while previewing; stopping current preview.")
            stopPreview()
            return
        }

        isPreparingPreview = true
        isPreviewingTrimSegment = false
        exportError = nil
        statusMessage = tr("status.previewPreparing")

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            self?.startPreview(for: draft, url: url)
        }
    }

    func toggleTrimSegmentPreview(for draft: RingtoneDraft) {
        guard draft.supportsPreview, let url = draft.importedFileURL else {
            exportError = tr("error.previewSourceRequired")
            return
        }

        if isPreviewing || isPreparingPreview {
            appendPreviewDiagnostic("Trim segment preview tapped while previewing; stopping current preview.")
            stopPreview()
            return
        }

        isPreparingPreview = true
        isPreviewingTrimSegment = true
        trimPlaybackStart = draft.trimStart
        trimPlaybackDuration = draft.trimDuration
        exportError = nil
        statusMessage = tr("status.previewPreparing")

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            self?.startTrimSegmentPreview(for: draft, url: url)
        }
    }

    private func startPreview(for draft: RingtoneDraft, url: URL) {
        guard isPreparingPreview else { return }

        defer {
            isPreparingPreview = false
        }

        appendPreviewDiagnostic("========== PLAY TAPPED ==========")
        appendPreviewDiagnostic("Preview request: \(draft.inputType.rawValue)")
        appendPreviewDiagnostic("Style: \(draft.style.rawValue)")
        appendPreviewDiagnostic("Intro enabled: \(draft.usesIntro)")
        appendPreviewDiagnostic("Trim range: \(draft.trimRangeSummary)")
        appendPreviewDiagnostic("Trim seconds: start=\(draft.trimStart), duration=\(draft.trimDuration)")
        let importedDurationText = draft.sanitizedImportedDuration.map { String(format: "%.2fs", $0) } ?? "unknown"
        appendPreviewDiagnostic("Imported duration: \(importedDurationText)")
        appendPreviewDiagnostic("File URL: \(url.path)")

        switch draft.inputType {
        case .audio:
            do {
                if draft.usesIntro {
                    let previewURL = try renderAudioWithIntroToAudioFile(from: url, draft: draft)
                    appendPreviewDiagnostic("Rendered audio intro preview file: \(previewURL.path)")
                    try playRenderedMainPreview(
                        from: previewURL,
                        diagnosticLabel: "Audio intro",
                        statusMessage: tr("status.previewAudio", draft.trimRangeSummary)
                    )
                } else {
                    try configurePlaybackSession()
                    audioPlayer = try AVAudioPlayer(contentsOf: url)
                    audioPlayer?.delegate = self
                    audioPlayer?.currentTime = draft.trimStart
                    audioPlayer?.volume = 1
                    audioPlayer?.isMeteringEnabled = true
                    audioPlayer?.prepareToPlay()
                    appendPreviewDiagnostic("Audio player duration: \(audioPlayer?.duration ?? 0)s")
                    appendPreviewDiagnostic("Audio player currentTime: \(audioPlayer?.currentTime ?? 0)s")
                    guard audioPlayer?.play() == true else {
                        throw AudioEngineError.previewPlaybackFailed
                    }
                    appendPreviewDiagnostic("Audio player started successfully.")
                    isPreviewing = true
                    startPlaybackProgress(startOffset: draft.trimStart, timelineStart: draft.trimStart, duration: draft.trimDuration)
                    statusMessage = tr("status.previewAudio", draft.trimRangeSummary)
                    scheduleStop(after: draft.trimDuration)
                }
            } catch {
                appendPreviewDiagnostic("Audio preview failed: \(error.localizedDescription)")
                exportError = tr("error.previewAudio", error.localizedDescription)
                statusMessage = tr("status.previewFailed")
            }
        case .midi:
            do {
                let previewURL = draft.usesIntro
                    ? try renderMIDIWithIntroToAudioFile(from: url, draft: draft)
                    : try renderMIDIToAudioFile(from: url, draft: draft)
                appendPreviewDiagnostic("Rendered MIDI preview file: \(previewURL.path)")
                try playRenderedMainPreview(
                    from: previewURL,
                    diagnosticLabel: draft.usesIntro ? "MIDI intro" : "MIDI",
                    statusMessage: tr("status.previewMidi", draft.trimRangeSummary)
                )
            } catch {
                appendPreviewDiagnostic("MIDI preview failed: \(error.localizedDescription)")
                exportError = tr("error.previewMIDI", error.localizedDescription)
                statusMessage = tr("status.previewFailed")
            }
        case .sheet:
            do {
                let sheetURL = draft.usesIntro
                    ? try renderSheetWithIntroToAudioFile(from: url, draft: draft)
                    : try renderSheetToAudioFile(from: url, draft: draft)
                appendPreviewDiagnostic("Rendered sheet preview file: \(sheetURL.path)")
                try playRenderedMainPreview(
                    from: sheetURL,
                    diagnosticLabel: draft.usesIntro ? "Sheet intro" : "Sheet",
                    statusMessage: tr("status.previewSheet", draft.trimRangeSummary)
                )
            } catch {
                appendPreviewDiagnostic("Sheet preview failed: \(error.localizedDescription)")
                exportError = tr("error.previewSheet", error.localizedDescription)
                statusMessage = tr("status.previewFailed")
            }
        }
    }

    private func playRenderedMainPreview(from url: URL, diagnosticLabel: String, statusMessage: String) throws {
        try configurePlaybackSession()
        audioPlayer = try AVAudioPlayer(contentsOf: url)
        audioPlayer?.delegate = self
        audioPlayer?.volume = 1
        audioPlayer?.isMeteringEnabled = true
        audioPlayer?.prepareToPlay()
        appendPreviewDiagnostic("\(diagnosticLabel) audio player duration: \(audioPlayer?.duration ?? 0)s")
        guard audioPlayer?.play() == true else {
            throw AudioEngineError.previewPlaybackFailed
        }
        appendPreviewDiagnostic("\(diagnosticLabel) preview started successfully.")
        isPreviewing = true
        startPlaybackProgress(startOffset: 0, timelineStart: 0, duration: audioPlayer?.duration ?? 0)
        self.statusMessage = statusMessage
    }

    private func startTrimSegmentPreview(for draft: RingtoneDraft, url: URL) {
        guard isPreparingPreview else { return }

        defer {
            isPreparingPreview = false
        }

        appendPreviewDiagnostic("========== TRIM SEGMENT PREVIEW TAPPED ==========")
        appendPreviewDiagnostic("Segment preview request: \(draft.inputType.rawValue)")
        appendPreviewDiagnostic("Segment range: \(draft.trimRangeSummary)")
        appendPreviewDiagnostic("Segment seconds: start=\(draft.trimStart), duration=\(draft.trimDuration)")

        switch draft.inputType {
        case .audio:
            do {
                try configurePlaybackSession()
                audioPlayer = try AVAudioPlayer(contentsOf: url)
                audioPlayer?.delegate = self
                audioPlayer?.currentTime = draft.trimStart
                audioPlayer?.volume = 1
                audioPlayer?.isMeteringEnabled = true
                audioPlayer?.prepareToPlay()
                guard audioPlayer?.play() == true else {
                    throw AudioEngineError.previewPlaybackFailed
                }
                appendPreviewDiagnostic("Audio trim segment preview started.")
                isPreviewing = true
                trimPlaybackStart = draft.trimStart
                trimPlaybackDuration = draft.trimDuration
                startPlaybackProgress(startOffset: draft.trimStart, timelineStart: draft.trimStart, duration: draft.trimDuration)
                statusMessage = tr("status.previewCut", draft.trimRangeSummary)
                scheduleStop(after: draft.trimDuration)
            } catch {
                appendPreviewDiagnostic("Audio trim segment preview failed: \(error.localizedDescription)")
                exportError = tr("error.previewAudio", error.localizedDescription)
                statusMessage = tr("status.previewFailed")
            }
        case .midi:
            do {
                let segmentURL = try renderMIDIToAudioFile(from: url, draft: draft)
                appendPreviewDiagnostic("Rendered MIDI trim segment only: \(segmentURL.path)")
                try playRenderedTrimSegment(from: segmentURL, draft: draft)
            } catch {
                appendPreviewDiagnostic("MIDI trim segment preview failed: \(error.localizedDescription)")
                exportError = tr("error.previewMIDI", error.localizedDescription)
                statusMessage = tr("status.previewFailed")
            }
        case .sheet:
            do {
                let segmentURL = try renderSheetToAudioFile(from: url, draft: draft)
                appendPreviewDiagnostic("Rendered sheet trim segment only: \(segmentURL.path)")
                try playRenderedTrimSegment(from: segmentURL, draft: draft)
            } catch {
                appendPreviewDiagnostic("Sheet trim segment preview failed: \(error.localizedDescription)")
                exportError = tr("error.previewSheet", error.localizedDescription)
                statusMessage = tr("status.previewFailed")
            }
        }
    }

    private func playRenderedTrimSegment(from url: URL, draft: RingtoneDraft) throws {
        try configurePlaybackSession()
        audioPlayer = try AVAudioPlayer(contentsOf: url)
        audioPlayer?.delegate = self
        audioPlayer?.volume = 1
        audioPlayer?.isMeteringEnabled = true
        audioPlayer?.prepareToPlay()
        appendPreviewDiagnostic("Trim segment audio player duration: \(audioPlayer?.duration ?? 0)s")
        guard audioPlayer?.play() == true else {
            throw AudioEngineError.previewPlaybackFailed
        }
        appendPreviewDiagnostic("Trim segment preview started successfully.")
        isPreviewing = true
        trimPlaybackStart = draft.trimStart
        trimPlaybackDuration = audioPlayer?.duration ?? draft.trimDuration
        startPlaybackProgress(startOffset: 0, timelineStart: draft.trimStart, duration: audioPlayer?.duration ?? draft.trimDuration)
        statusMessage = tr("status.previewCut", draft.trimRangeSummary)
    }

    func playFullFilePreview(for draft: RingtoneDraft) {
        guard draft.inputType == .audio, let url = draft.importedFileURL else {
            exportError = tr("error.fullFileAudioOnly")
            return
        }

        if isPreviewing {
            stopPreview()
        }

        appendPreviewDiagnostic("Full-file preview request: \(url.lastPathComponent)")

        do {
            try configurePlaybackSession()
            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.delegate = self
            audioPlayer?.currentTime = 0
            audioPlayer?.volume = 1
            audioPlayer?.isMeteringEnabled = true
            audioPlayer?.prepareToPlay()
            appendPreviewDiagnostic("Full-file duration: \(audioPlayer?.duration ?? 0)s")
            guard audioPlayer?.play() == true else {
                throw AudioEngineError.previewPlaybackFailed
            }
            appendPreviewDiagnostic("Full-file audio player started successfully.")
            isPreviewing = true
            startPlaybackProgress(startOffset: 0, timelineStart: 0, duration: audioPlayer?.duration ?? 0)
            statusMessage = tr("status.fullPreview")
        } catch {
            appendPreviewDiagnostic("Full-file audio preview failed: \(error.localizedDescription)")
            exportError = tr("error.fullFileAudioFailed", error.localizedDescription)
            statusMessage = tr("status.fullPreviewFailed")
        }
    }

    func stopPreview() {
        stopPlaybackProgress(reset: true)
        isPreviewingTrimSegment = false
        trimPlaybackStart = 0
        trimPlaybackDuration = 0
        audioPlayer?.stop()
        audioPlayer = nil
        midiSequencer?.stop()
        midiEngine?.stop()
        midiSequencer = nil
        midiSampler = nil
        midiEngine = nil
        isPreviewing = false
        isPreparingPreview = false
        appendPreviewDiagnostic("Preview stopped.")
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private func startPlaybackProgress(startOffset: Double, timelineStart: Double, duration: Double) {
        playbackStopGeneration += 1
        playbackStartOffset = max(startOffset, 0)
        playbackTimelineStart = max(timelineStart, 0)
        playbackDuration = max(duration, 0.001)
        updatePlaybackProgress()
        playbackTimer?.cancel()
        playbackTimer = Timer
            .publish(every: 0.05, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.updatePlaybackProgress()
            }
    }

    private func updatePlaybackProgress() {
        guard let audioPlayer else {
            playbackElapsed = 0
            playbackProgress = 0
            playbackTimelinePosition = 0
            return
        }

        let elapsed = min(max(audioPlayer.currentTime - playbackStartOffset, 0), playbackDuration)
        playbackElapsed = elapsed
        playbackProgress = min(max(elapsed / playbackDuration, 0), 1)
        playbackTimelinePosition = playbackTimelineStart + elapsed
        playbackLevel = smoothedMeterLevel(from: audioPlayer)
    }

    private func stopPlaybackProgress(reset: Bool) {
        playbackStopGeneration += 1
        playbackTimer?.cancel()
        playbackTimer = nil
        if reset {
            playbackElapsed = 0
            playbackProgress = 0
            playbackTimelinePosition = 0
            playbackLevel = 0
            trimPlaybackStart = 0
            trimPlaybackDuration = 0
        }
    }

    private func smoothedMeterLevel(from player: AVAudioPlayer) -> Double {
        player.updateMeters()
        let channelCount = max(player.numberOfChannels, 1)
        let peakPower = (0..<channelCount)
            .map { player.averagePower(forChannel: $0) }
            .max() ?? -80
        let normalized = min(max((Double(peakPower) + 55) / 55, 0), 1)
        let shaped = pow(normalized, 1.45)
        return playbackLevel * 0.58 + shaped * 0.42
    }

    func exportAudio(for draft: RingtoneDraft) async {
        exportError = nil
        exportedURL = nil
        isExportingAudio = true
        defer {
            isExportingAudio = false
        }

        guard draft.supportsExport, let inputURL = draft.importedFileURL else {
            exportError = tr("error.exportSourceRequired")
            return
        }

        do {
            let pcmURL = try renderDraftAudioToPCMFile(inputURL: inputURL, draft: draft)

            switch draft.exportFormat {
            case .m4r:
                statusMessage = tr("status.exportingM4R")
                exportedURL = try await exportM4R(from: pcmURL)
            case .mp3:
                statusMessage = tr("status.encodingMP3")
                exportedURL = try exportMP3(from: pcmURL, draft: draft)
            }
            statusMessage = tr("status.exportDone")
        } catch {
            exportError = tr("error.exportFailed", error.localizedDescription)
        }
    }

    func exportVideo(for draft: RingtoneDraft) async {
        exportError = nil
        exportedURL = nil
        isExportingVideo = true
        defer {
            isExportingVideo = false
        }

        guard draft.supportsExport, let inputURL = draft.importedFileURL else {
            exportError = tr("error.videoSourceRequired")
            return
        }

        do {
            let videoSize = videoPixelSize(for: draft)
            appendPreviewDiagnostic(
                "Video export request: \(draft.videoAspectRatio.rawValue), \(draft.videoQuality.rawValue), \(draft.videoFrameRate.label) FPS -> \(videoSize.width)x\(videoSize.height)"
            )
            statusMessage = tr("status.renderVideoAudio")
            let pcmURL = try renderDraftAudioToPCMFile(inputURL: inputURL, draft: draft)
            statusMessage = tr("status.renderVideo")
            let videoURL = try await exportVisualizerVideo(audioURL: pcmURL, draft: draft)
            exportedURL = videoURL
            statusMessage = tr("status.savingVideoToPhotos")
            do {
                try await saveVideoToPhotos(videoURL)
                statusMessage = tr("status.videoSavedToPhotos")
            } catch {
                appendPreviewDiagnostic("Save video to Photos failed: \(error.localizedDescription)")
                statusMessage = tr("status.videoDone")
                exportError = tr("error.saveVideoToPhotos", error.localizedDescription)
            }
        } catch {
            exportError = tr("error.videoFailed", error.localizedDescription)
        }
    }

    private func saveVideoToPhotos(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw AudioEngineError.photoLibraryDenied
        }

        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }

    func trimWaveformLevels(for draft: RingtoneDraft, sampleCount: Int = 120) async -> [Double] {
        guard draft.supportsPreview, let inputURL = draft.importedFileURL else {
            return []
        }

        do {
            let analysisURL: URL
            switch draft.inputType {
            case .audio:
                analysisURL = inputURL
            case .midi:
                var waveformDraft = draft
                waveformDraft.trimStart = 0
                waveformDraft.trimDuration = draft.sanitizedImportedDuration ?? draft.trimDuration
                analysisURL = try renderMIDIToAudioFile(from: inputURL, draft: waveformDraft)
            case .sheet:
                var waveformDraft = draft
                waveformDraft.trimStart = 0
                waveformDraft.trimDuration = draft.sanitizedImportedDuration ?? draft.trimDuration
                analysisURL = try renderSheetToAudioFile(from: inputURL, draft: waveformDraft)
            }

            let levels = try waveformLevels(from: analysisURL, sampleCount: sampleCount)
            appendPreviewDiagnostic("Trim waveform levels generated: \(levels.count)")
            return levels
        } catch {
            appendPreviewDiagnostic("Trim waveform analysis failed: \(error.localizedDescription)")
            return []
        }
    }

    private func renderDraftAudioToPCMFile(inputURL: URL, draft: RingtoneDraft) throws -> URL {
        switch draft.inputType {
        case .audio:
            statusMessage = tr("status.renderVideoAudio")
            if draft.usesIntro {
                return try renderAudioWithIntroToAudioFile(from: inputURL, draft: draft)
            }
            return try renderAudioSegmentToPCMFile(from: inputURL, draft: draft)
        case .midi:
            statusMessage = tr("status.renderVideoAudio")
            if draft.usesIntro {
                return try renderMIDIWithIntroToAudioFile(from: inputURL, draft: draft)
            }
            return try renderMIDIToAudioFile(from: inputURL, draft: draft)
        case .sheet:
            statusMessage = tr("status.renderVideoAudio")
            if draft.usesIntro {
                return try renderSheetWithIntroToAudioFile(from: inputURL, draft: draft)
            }
            return try renderSheetToAudioFile(from: inputURL, draft: draft)
        }
    }

    private func audioDuration(for url: URL) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        return Double(file.length) / file.processingFormat.sampleRate
    }

    private func waveformLevels(from url: URL, sampleCount: Int) throws -> [Double] {
        let file = try AVAudioFile(forReading: url)
        let frameCount = max(Int(file.length), 1)
        let outputCount = max(sampleCount, 1)
        let framesPerBucket = max(Int(ceil(Double(frameCount) / Double(outputCount))), 1)
        let bufferCapacity: AVAudioFrameCount = 8_192
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: bufferCapacity) else {
            return []
        }

        var peaks = [Double](repeating: 0, count: outputCount)
        var absoluteFrame = 0

        while absoluteFrame < frameCount {
            try file.read(into: buffer, frameCount: min(bufferCapacity, AVAudioFrameCount(frameCount - absoluteFrame)))
            let framesRead = Int(buffer.frameLength)
            guard framesRead > 0 else { break }

            if let floatChannels = buffer.floatChannelData {
                let channelCount = max(Int(buffer.format.channelCount), 1)
                for frame in 0..<framesRead {
                    var framePeak: Float = 0
                    for channel in 0..<channelCount {
                        framePeak = max(framePeak, abs(floatChannels[channel][frame]))
                    }
                    let bucket = min((absoluteFrame + frame) / framesPerBucket, outputCount - 1)
                    peaks[bucket] = max(peaks[bucket], Double(framePeak))
                }
            } else if let int16Channels = buffer.int16ChannelData {
                let channelCount = max(Int(buffer.format.channelCount), 1)
                for frame in 0..<framesRead {
                    var framePeak = 0
                    for channel in 0..<channelCount {
                        framePeak = max(framePeak, abs(Int(int16Channels[channel][frame])))
                    }
                    let bucket = min((absoluteFrame + frame) / framesPerBucket, outputCount - 1)
                    peaks[bucket] = max(peaks[bucket], Double(framePeak) / Double(Int16.max))
                }
            }

            absoluteFrame += framesRead
        }

        let smoothed = smoothWaveformLevels(peaks)
        let maxPeak = max(smoothed.max() ?? 0, 0.0001)
        return smoothed.map { min(max(sqrt($0 / maxPeak), 0.05), 1.0) }
    }

    private func smoothWaveformLevels(_ levels: [Double]) -> [Double] {
        guard levels.count > 2 else { return levels }
        return levels.indices.map { index in
            let previous = levels[max(index - 1, levels.startIndex)]
            let current = levels[index]
            let next = levels[min(index + 1, levels.index(before: levels.endIndex))]
            return previous * 0.22 + current * 0.56 + next * 0.22
        }
    }

    private func midiDuration(for url: URL) throws -> Double {
        let engine = AVAudioEngine()
        let sequencer = AVAudioSequencer(audioEngine: engine)
        try sequencer.load(from: url, options: [])
        return sequencer.tracks
            .map(\.lengthInSeconds)
            .max() ?? 0
    }

    private func renderMIDIToAudioFile(from url: URL, draft: RingtoneDraft) throws -> URL {
        try renderMIDIToAudioFile(
            from: url,
            startTime: draft.trimStart,
            duration: draft.trimDuration,
            style: draft.style,
            remixMode: draft.remixMode
        )
    }

    private func renderMIDIToAudioFile(
        from url: URL,
        startTime: Double,
        duration: Double,
        style: MarimbaStyle = .classic,
        remixMode: MIDIRemixMode = .none
    ) throws -> URL {
        guard let soundBankURL = systemSoundBankURL else {
            throw AudioEngineError.missingSoundBank
        }
        appendPreviewDiagnostic("Using bundled sound bank: \(soundBankURL.lastPathComponent)")

        let engine = AVAudioEngine()
        let sampler = AVAudioUnitSampler()
        engine.attach(sampler)

        let sampleRate = 44_100.0
        let outputFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        engine.connect(sampler, to: engine.mainMixerNode, format: outputFormat)
        engine.mainMixerNode.outputVolume = 0.9

        try sampler.loadSoundBankInstrument(
            at: soundBankURL,
            program: 12,
            bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
            bankLSB: UInt8(kAUSampler_DefaultBankLSB)
        )

        let remixLayers = try midiRemixLayers(
            for: url,
            startTime: startTime,
            duration: duration,
            style: style,
            mode: remixMode
        )
        var remixSamplers: [Int: AVAudioUnitSampler] = [:]
        for layer in remixLayers {
            let layerSampler = AVAudioUnitSampler()
            engine.attach(layerSampler)
            engine.connect(layerSampler, to: engine.mainMixerNode, format: outputFormat)
            try layerSampler.loadSoundBankInstrument(
                at: soundBankURL,
                program: layer.program,
                bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                bankLSB: UInt8(kAUSampler_DefaultBankLSB)
            )
            remixSamplers[layer.channel] = layerSampler
        }
        if remixLayers.isEmpty {
            appendPreviewDiagnostic("MIDI remix: None.")
        } else {
            appendPreviewDiagnostic("MIDI remix: \(remixMode.rawValue) using \(remixLayers.map(\.name).joined(separator: ", ")).")
        }

        let sequencer = AVAudioSequencer(audioEngine: engine)
        try sequencer.load(from: url, options: [])
        for track in sequencer.tracks {
            track.destinationAudioUnit = sampler
            track.isLoopingEnabled = false
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("caf")
        try? FileManager.default.removeItem(at: outputURL)

        let totalFrames = AVAudioFramePosition((duration * sampleRate).rounded(.up))
        try engine.enableManualRenderingMode(.offline, format: outputFormat, maximumFrameCount: 4_096)
        let outputFile = try AVAudioFile(forWriting: outputURL, settings: outputFormat.settings)
        let buffer = AVAudioPCMBuffer(
            pcmFormat: engine.manualRenderingFormat,
            frameCapacity: engine.manualRenderingMaximumFrameCount
        )!

        try engine.start()
        sequencer.prepareToPlay()
        sequencer.currentPositionInSeconds = startTime
        try sequencer.start()

        let remixEvents = remixLayers
            .flatMap(\.events)
            .sorted { lhs, rhs in
                if lhs.time == rhs.time {
                    return lhs.isOn && !rhs.isOn
                }
                return lhs.time < rhs.time
            }
        var nextRemixEventIndex = 0
        var renderedFrames: AVAudioFramePosition = 0
        var framesRemaining = totalFrames
        while framesRemaining > 0 {
            while nextRemixEventIndex < remixEvents.count {
                let eventFrame = AVAudioFramePosition((remixEvents[nextRemixEventIndex].time * sampleRate).rounded(.down))
                guard eventFrame <= renderedFrames else { break }

                let event = remixEvents[nextRemixEventIndex]
                if let layerSampler = remixSamplers[Int(event.channel)] {
                    if event.isOn {
                        layerSampler.startNote(event.note, withVelocity: event.velocity, onChannel: event.channel)
                    } else {
                        layerSampler.stopNote(event.note, onChannel: event.channel)
                    }
                }
                nextRemixEventIndex += 1
            }

            let framesToRender = min(AVAudioFrameCount(framesRemaining), buffer.frameCapacity)
            let status = try engine.renderOffline(framesToRender, to: buffer)

            switch status {
            case .success:
                try outputFile.write(from: buffer)
                framesRemaining -= AVAudioFramePosition(buffer.frameLength)
                renderedFrames += AVAudioFramePosition(buffer.frameLength)
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                continue
            case .error:
                throw AudioEngineError.manualRenderingFailed
            @unknown default:
                throw AudioEngineError.manualRenderingFailed
            }
        }

        sequencer.stop()
        engine.stop()
        engine.disableManualRenderingMode()

        return outputURL
    }

    private func renderMIDIWithIntroToAudioFile(from url: URL, draft: RingtoneDraft) throws -> URL {
        guard draft.usesIntro else {
            appendPreviewDiagnostic("MIDI intro disabled; rendering selected MIDI only.")
            return try renderMIDIToAudioFile(from: url, draft: draft)
        }

        guard let introURL = bundledMIDIIntroURL else {
            appendPreviewDiagnostic("MIDI intro not found; rendering selected MIDI only.")
            return try renderMIDIToAudioFile(from: url, draft: draft)
        }

        let introDuration = resolvedIntroDuration(introURL: introURL, draft: draft) {
            adaptiveMIDIIntroDuration(
                introURL: introURL,
                bodyURL: url,
                bodyStartTime: draft.trimStart
            )
        }
        appendPreviewDiagnostic("Using MIDI intro: \(introURL.lastPathComponent) cut at \(String(format: "%.2f", introDuration))s")
        let introAudioURL = try renderMIDIToAudioFile(from: introURL, startTime: 0, duration: introDuration)
        let bodyAudioURL = try renderMIDIToAudioFile(
            from: url,
            startTime: draft.trimStart,
            duration: draft.trimDuration,
            style: draft.style,
            remixMode: draft.remixMode
        )
        let outputURL = try concatenateAudioFiles(
            introURL: introAudioURL,
            bodyURL: bodyAudioURL,
            crossfadeDuration: midiIntroCrossfadeDuration
        )
        appendPreviewDiagnostic("Merged intro + MIDI with \(String(format: "%.2f", midiIntroCrossfadeDuration))s crossfade.")
        return outputURL
    }

    private func renderAudioWithIntroToAudioFile(from url: URL, draft: RingtoneDraft) throws -> URL {
        guard draft.usesIntro else {
            appendPreviewDiagnostic("Audio intro disabled; rendering selected audio only.")
            return try renderAudioSegmentToPCMFile(from: url, draft: draft)
        }

        guard let introURL = bundledMIDIIntroURL else {
            appendPreviewDiagnostic("Audio intro not found; rendering selected audio only.")
            return try renderAudioSegmentToPCMFile(from: url, draft: draft)
        }

        let introDuration = resolvedIntroDuration(introURL: introURL, draft: draft) {
            min(fallbackMIDIIntroDuration(for: introURL), 2.5)
        }
        appendPreviewDiagnostic("Using audio intro: \(introURL.lastPathComponent) cut at \(String(format: "%.2f", introDuration))s")

        let introAudioURL = try renderMIDIToAudioFile(from: introURL, startTime: 0, duration: introDuration)
        let introFormat = try AVAudioFile(forReading: introAudioURL).processingFormat
        let bodyAudioURL = try renderAudioSegmentToPCMFile(from: url, draft: draft, outputFormat: introFormat)
        let outputURL = try concatenateAudioFiles(
            introURL: introAudioURL,
            bodyURL: bodyAudioURL,
            crossfadeDuration: midiIntroCrossfadeDuration
        )
        appendPreviewDiagnostic("Merged intro + audio with \(String(format: "%.2f", midiIntroCrossfadeDuration))s crossfade.")
        return outputURL
    }

    private func renderSheetWithIntroToAudioFile(from url: URL, draft: RingtoneDraft) throws -> URL {
        guard draft.usesIntro else {
            appendPreviewDiagnostic("Sheet intro disabled; rendering selected sheet only.")
            return try renderSheetToAudioFile(from: url, draft: draft)
        }

        guard let introURL = bundledMIDIIntroURL else {
            appendPreviewDiagnostic("Sheet intro not found; rendering selected sheet only.")
            return try renderSheetToAudioFile(from: url, draft: draft)
        }

        let introDuration = resolvedIntroDuration(introURL: introURL, draft: draft) {
            let arrangement = try? sheetArrangement(for: url, style: draft.style)
            let firstSheetNote = arrangement?
                .noteEvents(startTime: draft.trimStart, duration: draft.trimDuration)
                .first { $0.isOn }?
                .note
            return adaptiveMIDIIntroDuration(
                introURL: introURL,
                firstBodyNote: firstSheetNote
            )
        }
        appendPreviewDiagnostic("Using sheet intro: \(introURL.lastPathComponent) cut at \(String(format: "%.2f", introDuration))s")

        let introAudioURL = try renderMIDIToAudioFile(from: introURL, startTime: 0, duration: introDuration)
        let bodyAudioURL = try renderSheetToAudioFile(from: url, draft: draft)
        let outputURL = try concatenateAudioFiles(
            introURL: introAudioURL,
            bodyURL: bodyAudioURL,
            crossfadeDuration: midiIntroCrossfadeDuration
        )
        appendPreviewDiagnostic("Merged intro + sheet with \(String(format: "%.2f", midiIntroCrossfadeDuration))s crossfade.")
        return outputURL
    }

    private func resolvedIntroDuration(
        introURL: URL,
        draft: RingtoneDraft,
        automaticDuration: () -> Double
    ) -> Double {
        if draft.useCustomIntroDuration {
            let fullIntroDuration = fallbackMIDIIntroDuration(for: introURL)
            let customDuration = min(draft.sanitizedCustomIntroDuration, fullIntroDuration)
            appendPreviewDiagnostic(
                "Manual intro timing: user cut \(String(format: "%.2f", customDuration))s, intro max \(String(format: "%.2f", fullIntroDuration))s."
            )
            return customDuration
        }

        return automaticDuration()
    }

    private func adaptiveMIDIIntroDuration(
        introURL: URL,
        bodyURL: URL,
        bodyStartTime: Double
    ) -> Double {
        let fullIntroDuration = fallbackMIDIIntroDuration(for: introURL)

        do {
            let bodyNotes = try midiNotes(in: bodyURL)
            guard let firstBodyNote = melodyEntryNote(in: bodyNotes, bodyStartTime: bodyStartTime) else {
                appendPreviewDiagnostic("No MIDI body note found; using fallback intro cut.")
                return min(fullIntroDuration, 2.5)
            }

            let introNotes = melodicTransitionNotes(from: try midiNotes(in: introURL))
                .filter { $0.startTime <= fullIntroDuration }
            guard !introNotes.isEmpty else {
                appendPreviewDiagnostic("No MIDI intro note found; using fallback intro cut.")
                return min(fullIntroDuration, 2.5)
            }

            let candidate = introNotes
                .filter { $0.endTime >= 0.4 }
                .min { lhs, rhs in
                    introTransitionScore(introNote: lhs, bodyNote: firstBodyNote, fullIntroDuration: fullIntroDuration)
                        < introTransitionScore(introNote: rhs, bodyNote: firstBodyNote, fullIntroDuration: fullIntroDuration)
                } ?? introNotes.last!
            let cutTime = min(max(candidate.endTime + 0.08, 0.6), fullIntroDuration)
            appendPreviewDiagnostic(
                "MIDI transition: intro note \(noteName(for: candidate.note))(\(candidate.note)) -> first user note \(noteName(for: firstBodyNote.note))(\(firstBodyNote.note)), intro cut \(String(format: "%.2f", cutTime))s"
            )
            return cutTime
        } catch {
            appendPreviewDiagnostic("MIDI transition analysis failed: \(error.localizedDescription); using fallback intro cut.")
            return min(fullIntroDuration, 2.5)
        }
    }

    private func adaptiveMIDIIntroDuration(
        introURL: URL,
        firstBodyNote: UInt8?
    ) -> Double {
        let fullIntroDuration = fallbackMIDIIntroDuration(for: introURL)
        guard let firstBodyNote else {
            appendPreviewDiagnostic("No sheet body note found; using fallback intro cut.")
            return min(fullIntroDuration, 2.5)
        }

        do {
            let introNotes = melodicTransitionNotes(from: try midiNotes(in: introURL))
                .filter { $0.startTime <= fullIntroDuration }
            guard !introNotes.isEmpty else {
                appendPreviewDiagnostic("No MIDI intro note found; using fallback intro cut.")
                return min(fullIntroDuration, 2.5)
            }

            let bodyPitchClass = Int(firstBodyNote % 12)
            let candidate = introNotes
                .filter { $0.endTime >= 0.4 }
                .min { lhs, rhs in
                    introTransitionScore(introNote: lhs, bodyPitchClass: bodyPitchClass, fullIntroDuration: fullIntroDuration)
                        < introTransitionScore(introNote: rhs, bodyPitchClass: bodyPitchClass, fullIntroDuration: fullIntroDuration)
                } ?? introNotes.last!
            let cutTime = min(max(candidate.endTime + 0.08, 0.6), fullIntroDuration)
            appendPreviewDiagnostic(
                "Sheet transition: intro note \(noteName(for: candidate.note))(\(candidate.note)) -> first sheet note \(noteName(for: firstBodyNote))(\(firstBodyNote)), intro cut \(String(format: "%.2f", cutTime))s"
            )
            return cutTime
        } catch {
            appendPreviewDiagnostic("Sheet transition analysis failed: \(error.localizedDescription); using fallback intro cut.")
            return min(fullIntroDuration, 2.5)
        }
    }

    private func fallbackMIDIIntroDuration(for introURL: URL) -> Double {
        do {
            return min(max(try midiDuration(for: introURL), 0.5), 8.0)
        } catch {
            appendPreviewDiagnostic("Could not read MIDI intro duration: \(error.localizedDescription); using 2.5s fallback.")
            return 2.5
        }
    }

    private func melodyEntryNote(in notes: [MIDINoteSummary], bodyStartTime: Double) -> MIDINoteSummary? {
        let audibleNotes = notes
            .filter { $0.startTime + 0.001 >= bodyStartTime }
            .sorted { lhs, rhs in
                if lhs.startTime == rhs.startTime {
                    return lhs.note > rhs.note
                }
                return lhs.startTime < rhs.startTime
            }
        guard let firstStartTime = audibleNotes.first?.startTime else {
            return nil
        }

        let entryWindow = audibleNotes.filter { abs($0.startTime - firstStartTime) <= 0.03 }
        return entryWindow.max { lhs, rhs in
            if lhs.velocity == rhs.velocity {
                return lhs.note < rhs.note
            }
            return lhs.velocity < rhs.velocity
        }
    }

    private func melodicTransitionNotes(from notes: [MIDINoteSummary]) -> [MIDINoteSummary] {
        let sortedNotes = notes.sorted {
            if abs($0.startTime - $1.startTime) <= 0.015 {
                return $0.note > $1.note
            }
            return $0.startTime < $1.startTime
        }
        var groups: [[MIDINoteSummary]] = []
        for note in sortedNotes {
            if let first = groups.last?.first, abs(note.startTime - first.startTime) <= 0.015 {
                groups[groups.count - 1].append(note)
            } else {
                groups.append([note])
            }
        }

        return groups.compactMap { group in
            group.max { lhs, rhs in
                if lhs.note == rhs.note {
                    return lhs.duration < rhs.duration
                }
                return lhs.note < rhs.note
            }
        }
    }

    private func noteName(for midiNote: UInt8) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let note = Int(midiNote)
        let octave = note / 12 - 1
        return "\(names[note % 12])\(octave)"
    }

    private func midiRemixLayers(
        for url: URL,
        startTime: Double,
        duration: Double,
        style: MarimbaStyle,
        mode: MIDIRemixMode
    ) throws -> [MIDIRemixLayer] {
        guard mode != .none else { return [] }

        let sourceNotes = try midiNotes(in: url)
            .filter { $0.endTime >= startTime && $0.startTime <= startTime + duration }
            .sorted { lhs, rhs in
                if lhs.startTime == rhs.startTime {
                    return lhs.note > rhs.note
                }
                return lhs.startTime < rhs.startTime
            }
        guard !sourceNotes.isEmpty else { return [] }

        let relativeNotes = midiRelativeNotes(from: sourceNotes, startTime: startTime, duration: duration)
        let plan = MIDIHarmonicPlan(notes: relativeNotes, duration: duration, style: style)
        appendPreviewDiagnostic(
            "MIDI arranger: beat \(String(format: "%.2f", plan.beatSeconds))s, bars \(plan.segments.count), harmony-led remix."
        )

        switch mode {
        case .none:
            return []
        case .softBand:
            return [
                midiRemixLayer(name: "Soft Bass", program: 32, channel: 1, events: midiBassEvents(from: plan, duration: duration, everyBars: 1, velocityScale: 0.70)),
                midiRemixLayer(name: "Warm Pad", program: 89, channel: 2, events: midiPadEvents(from: plan, duration: duration, everyBars: 2, holdBars: 2, velocityScale: 0.62))
            ]
        case .sparkle:
            return [
                midiRemixLayer(name: "Phrase Bells", program: 9, channel: 1, events: midiBellEvents(from: plan, duration: duration, everyBars: 2)),
                midiRemixLayer(name: "Anchor Bass", program: 32, channel: 2, events: midiBassEvents(from: plan, duration: duration, everyBars: 2, velocityScale: 0.54))
            ]
        case .cinematic:
            return [
                midiRemixLayer(name: "Round Bass", program: 32, channel: 1, events: midiBassEvents(from: plan, duration: duration, everyBars: 1, velocityScale: 0.78, addFifthPickup: true)),
                midiRemixLayer(name: "Warm Pad", program: 89, channel: 2, events: midiPadEvents(from: plan, duration: duration, everyBars: 2, holdBars: 2, velocityScale: 0.66)),
                midiRemixLayer(name: "Soft Strings", program: 48, channel: 3, events: midiPadEvents(from: plan, duration: duration, everyBars: 4, holdBars: 4, velocityScale: 0.48, octaveOffset: -12))
            ]
        }
    }

    private func midiRelativeNotes(
        from notes: [MIDINoteSummary],
        startTime: Double,
        duration: Double
    ) -> [MIDINoteSummary] {
        notes.compactMap { note in
            let clippedStart = max(note.startTime - startTime, 0)
            let clippedEnd = min(note.endTime - startTime, duration)
            guard clippedEnd > clippedStart else { return nil }
            return MIDINoteSummary(
                note: note.note,
                startTime: clippedStart,
                duration: max(clippedEnd - clippedStart, 0.03),
                velocity: note.velocity
            )
        }
    }

    private func midiRemixLayer(
        name: String,
        program: UInt8,
        channel: UInt8,
        events: [SheetMusicArrangement.NoteEvent]
    ) -> MIDIRemixLayer {
        let mappedEvents = events.map {
            SheetMusicArrangement.NoteEvent(
                time: $0.time,
                note: $0.note,
                velocity: $0.velocity,
                isOn: $0.isOn,
                channel: channel
            )
        }
        return MIDIRemixLayer(name: name, program: program, channel: Int(channel), events: mappedEvents)
    }

    private func midiBassEvents(
        from plan: MIDIHarmonicPlan,
        duration: Double,
        everyBars: Int,
        velocityScale: Double,
        addFifthPickup: Bool = false
    ) -> [SheetMusicArrangement.NoteEvent] {
        var events: [SheetMusicArrangement.NoteEvent] = []

        for (index, segment) in plan.segments.enumerated() where index.isMultiple(of: max(everyBars, 1)) {
            let noteLength = min(segment.duration * 0.72, duration - segment.startTime)
            guard noteLength > 0 else { continue }

            let velocity = midiVelocity(base: 42, energy: segment.energy, scale: velocityScale, range: 24...58)
            events.append(.init(time: segment.startTime, note: segment.bassNote, velocity: velocity, isOn: true, channel: 1))
            events.append(.init(time: segment.startTime + noteLength, note: segment.bassNote, velocity: 0, isOn: false, channel: 1))

            if addFifthPickup {
                let pickupStart = segment.startTime + segment.duration * 0.50
                let pickupLength = min(segment.duration * 0.34, duration - pickupStart)
                if pickupLength > 0 {
                    let fifth = MIDIHarmonicPlan.note(forPitchClass: (segment.rootPitchClass + 7) % 12, preferredOctaveBase: 36, lowerBound: 30, upperBound: 54)
                    let pickupVelocity = UInt8(max(Int(velocity) - 8, 20))
                    events.append(.init(time: pickupStart, note: fifth, velocity: pickupVelocity, isOn: true, channel: 1))
                    events.append(.init(time: pickupStart + pickupLength, note: fifth, velocity: 0, isOn: false, channel: 1))
                }
            }
        }

        return events
    }

    private func midiBellEvents(
        from plan: MIDIHarmonicPlan,
        duration: Double,
        everyBars: Int
    ) -> [SheetMusicArrangement.NoteEvent] {
        var events: [SheetMusicArrangement.NoteEvent] = []

        for (index, segment) in plan.segments.enumerated() where (index + 1).isMultiple(of: max(everyBars, 1)) {
            let anchorNote = segment.melodyAnchor?.note ?? segment.chordNotes.last ?? segment.rootNote
            let bellNote = UInt8(min(Int(anchorNote) + 12, 104))
            let phraseStart = segment.startTime + segment.duration * 0.68
            let anchorStart = (segment.melodyAnchor?.endTime ?? phraseStart) + plan.beatSeconds * 0.12
            let relativeStart = min(max(anchorStart, phraseStart), max(segment.startTime, duration - 0.12))
            guard relativeStart < duration else { continue }

            let noteLength = min(0.16, duration - relativeStart)
            let velocity = midiVelocity(base: 38, energy: segment.energy, scale: 0.82, range: 22...58)
            events.append(.init(time: relativeStart, note: bellNote, velocity: velocity, isOn: true, channel: 1))
            events.append(.init(time: relativeStart + noteLength, note: bellNote, velocity: 0, isOn: false, channel: 1))

            let echoStart = relativeStart + plan.beatSeconds * 0.48
            if echoStart < duration {
                let echoLength = min(0.12, duration - echoStart)
                events.append(.init(time: echoStart, note: bellNote, velocity: UInt8(max(Int(velocity) - 16, 12)), isOn: true, channel: 1))
                events.append(.init(time: echoStart + echoLength, note: bellNote, velocity: 0, isOn: false, channel: 1))
            }
        }

        return events
    }

    private func midiPadEvents(
        from plan: MIDIHarmonicPlan,
        duration: Double,
        everyBars: Int,
        holdBars: Int,
        velocityScale: Double,
        octaveOffset: Int = 0
    ) -> [SheetMusicArrangement.NoteEvent] {
        var events: [SheetMusicArrangement.NoteEvent] = []

        for (index, segment) in plan.segments.enumerated() where index.isMultiple(of: max(everyBars, 1)) {
            let relativeStart = min(segment.startTime + plan.beatSeconds * 0.04, duration)
            let noteLength = min(segment.duration * Double(max(holdBars, 1)) * 0.92, duration - relativeStart)
            guard noteLength > 0 else { continue }

            let velocity = midiVelocity(base: 28, energy: segment.energy, scale: velocityScale, range: 14...42)
            for sourceNote in segment.chordNotes.prefix(3) {
                let padNote = UInt8(min(max(Int(sourceNote) + octaveOffset, 38), 88))
                events.append(.init(time: relativeStart, note: padNote, velocity: velocity, isOn: true, channel: 2))
                events.append(.init(time: relativeStart + noteLength, note: padNote, velocity: 0, isOn: false, channel: 2))
            }
        }

        return events
    }

    private func midiVelocity(base: Int, energy: Double, scale: Double, range: ClosedRange<Int>) -> UInt8 {
        let value = Int((Double(base) + energy * 20) * scale)
        return UInt8(min(max(value, range.lowerBound), range.upperBound))
    }

    private func groupedOnsets(from notes: [MIDINoteSummary]) -> [[MIDINoteSummary]] {
        var groups: [[MIDINoteSummary]] = []
        for note in notes {
            if let lastGroup = groups.last, let first = lastGroup.first, abs(note.startTime - first.startTime) <= 0.04 {
                groups[groups.count - 1].append(note)
            } else {
                groups.append([note])
            }
        }
        return groups
    }

    private func introTransitionScore(
        introNote: MIDINoteSummary,
        bodyNote: MIDINoteSummary,
        fullIntroDuration: Double
    ) -> Double {
        introTransitionScore(
            introNote: introNote,
            bodyPitchClass: bodyNote.pitchClass,
            fullIntroDuration: fullIntroDuration
        )
    }

    private func introTransitionScore(
        introNote: MIDINoteSummary,
        bodyPitchClass: Int,
        fullIntroDuration: Double
    ) -> Double {
        let pitchClassDistance = circularPitchClassDistance(introNote.pitchClass, bodyPitchClass)
        let preferredPitchScore: Double
        switch pitchClassDistance {
        case 0:
            preferredPitchScore = 0
        case 5, 7:
            preferredPitchScore = 0.7
        case 3, 4, 8, 9:
            preferredPitchScore = 1.2
        default:
            preferredPitchScore = Double(pitchClassDistance)
        }

        let durationScore = introNote.endTime < 0.7 ? 1.6 : 0
        let positionScore = abs((introNote.endTime / max(fullIntroDuration, 0.1)) - 0.58) * 1.4
        return preferredPitchScore + durationScore + positionScore
    }

    private func circularPitchClassDistance(_ lhs: Int, _ rhs: Int) -> Int {
        let distance = abs(lhs - rhs) % 12
        return min(distance, 12 - distance)
    }

    private func midiNotes(in url: URL) throws -> [MIDINoteSummary] {
        var sequence: MusicSequence?
        var status = NewMusicSequence(&sequence)
        guard status == noErr, let sequence else {
            throw AudioEngineError.midiAnalysisFailed(status)
        }
        defer {
            DisposeMusicSequence(sequence)
        }

        status = MusicSequenceFileLoad(sequence, url as CFURL, .midiType, MusicSequenceLoadFlags())
        guard status == noErr else {
            throw AudioEngineError.midiAnalysisFailed(status)
        }

        var trackCount: UInt32 = 0
        status = MusicSequenceGetTrackCount(sequence, &trackCount)
        guard status == noErr else {
            throw AudioEngineError.midiAnalysisFailed(status)
        }

        var notes: [MIDINoteSummary] = []
        for trackIndex in 0..<trackCount {
            var track: MusicTrack?
            status = MusicSequenceGetIndTrack(sequence, trackIndex, &track)
            guard status == noErr, let track else {
                throw AudioEngineError.midiAnalysisFailed(status)
            }

            var iterator: MusicEventIterator?
            status = NewMusicEventIterator(track, &iterator)
            guard status == noErr, let iterator else {
                throw AudioEngineError.midiAnalysisFailed(status)
            }
            defer {
                DisposeMusicEventIterator(iterator)
            }

            var hasCurrentEvent: DarwinBoolean = false
            status = MusicEventIteratorHasCurrentEvent(iterator, &hasCurrentEvent)
            guard status == noErr else {
                throw AudioEngineError.midiAnalysisFailed(status)
            }

            while hasCurrentEvent.boolValue {
                var timestamp = MusicTimeStamp()
                var eventType = MusicEventType()
                var eventData: UnsafeRawPointer?
                var eventDataSize: UInt32 = 0
                status = MusicEventIteratorGetEventInfo(iterator, &timestamp, &eventType, &eventData, &eventDataSize)
                guard status == noErr else {
                    throw AudioEngineError.midiAnalysisFailed(status)
                }

                if eventType == kMusicEventType_MIDINoteMessage, let eventData {
                    let message = eventData.assumingMemoryBound(to: MIDINoteMessage.self).pointee
                    var startSeconds: Float64 = 0
                    var endSeconds: Float64 = 0
                    status = MusicSequenceGetSecondsForBeats(sequence, timestamp, &startSeconds)
                    guard status == noErr else {
                        throw AudioEngineError.midiAnalysisFailed(status)
                    }
                    status = MusicSequenceGetSecondsForBeats(sequence, timestamp + MusicTimeStamp(message.duration), &endSeconds)
                    guard status == noErr else {
                        throw AudioEngineError.midiAnalysisFailed(status)
                    }
                    notes.append(
                        MIDINoteSummary(
                            note: message.note,
                            startTime: startSeconds,
                            duration: max(endSeconds - startSeconds, 0.02),
                            velocity: message.velocity
                        )
                    )
                }

                status = MusicEventIteratorNextEvent(iterator)
                guard status == noErr else {
                    throw AudioEngineError.midiAnalysisFailed(status)
                }
                status = MusicEventIteratorHasCurrentEvent(iterator, &hasCurrentEvent)
                guard status == noErr else {
                    throw AudioEngineError.midiAnalysisFailed(status)
                }
            }
        }

        return notes.sorted { lhs, rhs in
            if lhs.startTime == rhs.startTime {
                return lhs.note < rhs.note
            }
            return lhs.startTime < rhs.startTime
        }
    }

    private func concatenateAudioFiles(
        introURL: URL,
        bodyURL: URL,
        crossfadeDuration: Double
    ) throws -> URL {
        let introFile = try AVAudioFile(forReading: introURL)
        let bodyFile = try AVAudioFile(forReading: bodyURL)
        let format = introFile.processingFormat
        guard
            format.channelCount == bodyFile.processingFormat.channelCount,
            abs(format.sampleRate - bodyFile.processingFormat.sampleRate) < 0.5
        else {
            throw AudioEngineError.incompatibleAudioFormats
        }

        guard
            let introBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(introFile.length)),
            let bodyBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(bodyFile.length))
        else {
            throw AudioEngineError.cannotCreatePCMBuffer
        }

        try introFile.read(into: introBuffer)
        try bodyFile.read(into: bodyBuffer)

        let introFrames = Int(introBuffer.frameLength)
        let bodyFrames = Int(bodyBuffer.frameLength)
        let tailFadeFrames = min(
            Int((crossfadeDuration * format.sampleRate).rounded(.down)),
            max(introFrames - 1, 0),
            max(bodyFrames - 1, 0)
        )
        let bodyStartFrame = leadingSilenceTrimFrame(
            channels: bodyBuffer.floatChannelData,
            frames: bodyFrames,
            sampleRate: format.sampleRate,
            channelCount: Int(format.channelCount)
        )
        let effectiveBodyFrames = max(bodyFrames - bodyStartFrame, 0)
        let overlapFrames = min(
            Int((introTransitionOverlapDuration * format.sampleRate).rounded(.down)),
            max(tailFadeFrames, 0),
            max(introFrames - 1, 0),
            max(effectiveBodyFrames - 1, 0)
        )
        let settleFrames = min(
            Int((introTransitionBodySettleDuration * format.sampleRate).rounded(.down)),
            max(effectiveBodyFrames - 1, 0)
        )
        let outputFrames = introFrames + effectiveBodyFrames - overlapFrames
        appendPreviewDiagnostic(
            "Merge durations: intro=\(String(format: "%.2f", Double(introFrames) / format.sampleRate))s, body=\(String(format: "%.2f", Double(bodyFrames) / format.sampleRate))s, bodyTrim=\(String(format: "%.2f", Double(bodyStartFrame) / format.sampleRate))s, output=\(String(format: "%.2f", Double(outputFrames) / format.sampleRate))s."
        )
        guard
            outputFrames > 0,
            let outputBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(outputFrames)),
            let introChannels = introBuffer.floatChannelData,
            let bodyChannels = bodyBuffer.floatChannelData,
            let outputChannels = outputBuffer.floatChannelData
        else {
            throw AudioEngineError.cannotCreatePCMBuffer
        }

        outputBuffer.frameLength = AVAudioFrameCount(outputFrames)
        let channelCount = Int(format.channelCount)
        let bodyLevelScale = transitionBodyLevelScale(
            introChannels: introChannels,
            bodyChannels: bodyChannels,
            introFrames: introFrames,
            bodyStartFrame: bodyStartFrame,
            bodyFrames: effectiveBodyFrames,
            fadeFrames: tailFadeFrames,
            sampleRate: format.sampleRate,
            channelCount: channelCount
        )
        for channel in 0..<channelCount {
            for frame in 0..<outputFrames {
                let introFrame = frame
                let bodyFrame = frame - (introFrames - overlapFrames)
                let sourceBodyFrame = bodyStartFrame + bodyFrame
                let introSample = introFrame < introFrames ? introChannels[channel][introFrame] : 0
                let bodySample = bodyFrame >= 0 && sourceBodyFrame >= 0 && sourceBodyFrame < bodyFrames ? bodyChannels[channel][sourceBodyFrame] : 0
                let introGain = introTailGain(frame: frame, introFrames: introFrames, tailFadeFrames: tailFadeFrames)

                if overlapFrames > 0, frame >= introFrames - overlapFrames, frame < introFrames {
                    let bodyGain = bodyOverlapGain(bodyFrame: bodyFrame, overlapFrames: overlapFrames)
                    outputChannels[channel][frame] = introSample * introGain + bodySample * bodyGain * bodyScale(
                        bodyFrame: bodyFrame,
                        settleFrames: settleFrames,
                        initialScale: bodyLevelScale
                    )
                } else if bodyFrame >= 0 {
                    outputChannels[channel][frame] = bodySample * bodyScale(
                        bodyFrame: bodyFrame,
                        settleFrames: settleFrames,
                        initialScale: bodyLevelScale
                    )
                } else {
                    outputChannels[channel][frame] = introSample * introGain
                }
            }
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("caf")
        try? FileManager.default.removeItem(at: outputURL)
        let outputFile = try AVAudioFile(forWriting: outputURL, settings: format.settings)
        try outputFile.write(from: outputBuffer)
        appendPreviewDiagnostic(
            "Smooth transition: introTailFade=\(String(format: "%.2f", crossfadeDuration))s, overlap=\(String(format: "%.2f", Double(overlapFrames) / format.sampleRate))s, bodyLevelScale=\(String(format: "%.2f", bodyLevelScale))"
        )
        return outputURL
    }

    private func introTailGain(frame: Int, introFrames: Int, tailFadeFrames: Int) -> Float {
        guard tailFadeFrames > 0, frame >= introFrames - tailFadeFrames else {
            return 1
        }

        let progress = Float(frame - (introFrames - tailFadeFrames)) / Float(tailFadeFrames)
        let shapedProgress = smoothTransitionProgress(progress)
        return Float(cos(Double(shapedProgress) * .pi / 2))
    }

    private func bodyOverlapGain(bodyFrame: Int, overlapFrames: Int) -> Float {
        guard overlapFrames > 0 else { return 1 }
        let progress = Float(min(max(bodyFrame, 0), overlapFrames)) / Float(overlapFrames)
        let shapedProgress = smoothTransitionProgress(progress)
        return Float(sin(Double(shapedProgress) * .pi / 2))
    }

    private func smoothTransitionProgress(_ progress: Float) -> Float {
        let clamped = min(max(progress, 0), 1)
        return clamped * clamped * (3 - 2 * clamped)
    }

    private func bodyScale(bodyFrame: Int, settleFrames: Int, initialScale: Float) -> Float {
        guard settleFrames > 0, initialScale < 0.999 else {
            return initialScale
        }

        let progress = smoothTransitionProgress(Float(min(max(bodyFrame, 0), settleFrames)) / Float(settleFrames))
        return initialScale + (1 - initialScale) * progress
    }

    private func transitionBodyLevelScale(
        introChannels: UnsafePointer<UnsafeMutablePointer<Float>>,
        bodyChannels: UnsafePointer<UnsafeMutablePointer<Float>>,
        introFrames: Int,
        bodyStartFrame: Int,
        bodyFrames: Int,
        fadeFrames: Int,
        sampleRate: Double,
        channelCount: Int
    ) -> Float {
        let analysisFrames = min(
            Int((0.35 * sampleRate).rounded(.down)),
            max(fadeFrames, 1),
            introFrames,
            bodyFrames
        )
        guard analysisFrames > 0 else { return 1 }

        let introStart = max(introFrames - analysisFrames, 0)
        let introRMS = rms(channels: introChannels, startFrame: introStart, frameCount: analysisFrames, channelCount: channelCount)
        let bodyRMS = rms(channels: bodyChannels, startFrame: bodyStartFrame, frameCount: analysisFrames, channelCount: channelCount)
        guard bodyRMS > 0.0001 else { return 1 }

        let targetRMS = max(introRMS, 0.045)
        let scale = sqrt(targetRMS / bodyRMS)
        return Float(min(max(scale, 0.84), 1.08))
    }

    private func leadingSilenceTrimFrame(
        channels: UnsafePointer<UnsafeMutablePointer<Float>>?,
        frames: Int,
        sampleRate: Double,
        channelCount: Int
    ) -> Int {
        guard let channels, frames > 0, channelCount > 0 else {
            return 0
        }

        let maxTrimFrame = min(
            Int((introTransitionLeadingSilenceTrimLimit * sampleRate).rounded(.down)),
            max(frames - 1, 0)
        )
        guard maxTrimFrame > 0 else { return 0 }

        let threshold: Float = 0.0035
        let windowSize = max(128, Int((0.012 * sampleRate).rounded(.down)))
        var frame = 0
        while frame < maxTrimFrame {
            let count = min(windowSize, maxTrimFrame - frame)
            var peak: Float = 0
            for channel in 0..<channelCount {
                for offset in 0..<count {
                    peak = max(peak, abs(channels[channel][frame + offset]))
                }
            }

            if peak >= threshold {
                let safetyFrames = Int((0.025 * sampleRate).rounded(.down))
                return max(frame - safetyFrames, 0)
            }
            frame += count
        }

        return 0
    }

    private func rms(
        channels: UnsafePointer<UnsafeMutablePointer<Float>>,
        startFrame: Int,
        frameCount: Int,
        channelCount: Int
    ) -> Double {
        guard frameCount > 0, channelCount > 0 else { return 0 }

        var sum = 0.0
        for channel in 0..<channelCount {
            for frame in startFrame..<(startFrame + frameCount) {
                let sample = Double(channels[channel][frame])
                sum += sample * sample
            }
        }

        return sqrt(sum / Double(frameCount * channelCount))
    }

    private func renderAudioSegmentToPCMFile(
        from url: URL,
        draft: RingtoneDraft,
        outputFormat requestedOutputFormat: AVAudioFormat? = nil
    ) throws -> URL {
        let inputFile = try AVAudioFile(forReading: url)
        let inputFormat = inputFile.processingFormat
        let outputFormat = requestedOutputFormat ?? inputFormat
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("caf")
        try? FileManager.default.removeItem(at: outputURL)

        let outputFile = try AVAudioFile(forWriting: outputURL, settings: outputFormat.settings)
        let startFrame = AVAudioFramePosition((draft.trimStart * inputFormat.sampleRate).rounded(.down))
        let requestedFrames = AVAudioFramePosition((draft.trimDuration * inputFormat.sampleRate).rounded(.up))
        let availableFrames = max(inputFile.length - startFrame, 0)
        let framesRemaining = min(requestedFrames, availableFrames)

        inputFile.framePosition = startFrame
        let shouldConvert = abs(inputFormat.sampleRate - outputFormat.sampleRate) >= 0.5
            || inputFormat.channelCount != outputFormat.channelCount
        var pendingFrames = framesRemaining
        let chunkSize = AVAudioFrameCount(min(max(pendingFrames, 1), 4_096))
        let converter = shouldConvert ? AVAudioConverter(from: inputFormat, to: outputFormat) : nil

        while pendingFrames > 0 {
            let currentChunk = AVAudioFrameCount(min(pendingFrames, AVAudioFramePosition(chunkSize)))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: currentChunk) else {
                throw AudioEngineError.cannotCreatePCMBuffer
            }

            try inputFile.read(into: buffer, frameCount: currentChunk)
            guard buffer.frameLength > 0 else { break }
            if let converter {
                try writeConvertedAudioBuffer(buffer, converter: converter, outputFormat: outputFormat, to: outputFile)
            } else {
                try outputFile.write(from: buffer)
            }
            pendingFrames -= AVAudioFramePosition(buffer.frameLength)
        }

        return outputURL
    }

    private func writeConvertedAudioBuffer(
        _ inputBuffer: AVAudioPCMBuffer,
        converter: AVAudioConverter,
        outputFormat: AVAudioFormat,
        to outputFile: AVAudioFile
    ) throws {
        let ratio = outputFormat.sampleRate / max(inputBuffer.format.sampleRate, 1)
        let outputCapacity = AVAudioFrameCount(max(32, ceil(Double(inputBuffer.frameLength) * ratio) + 64))
        var didProvideInput = false

        while true {
            guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputCapacity) else {
                throw AudioEngineError.cannotCreatePCMBuffer
            }

            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                if didProvideInput {
                    outStatus.pointee = .noDataNow
                    return nil
                }

                didProvideInput = true
                outStatus.pointee = .haveData
                return inputBuffer
            }

            if let conversionError {
                throw conversionError
            }

            if outputBuffer.frameLength > 0 {
                try outputFile.write(from: outputBuffer)
            }

            switch status {
            case .haveData:
                continue
            case .inputRanDry, .endOfStream:
                return
            case .error:
                throw AudioEngineError.manualRenderingFailed
            @unknown default:
                return
            }
        }
    }

    private func renderSheetToAudioFile(from url: URL, draft: RingtoneDraft) throws -> URL {
        let arrangement = try sheetArrangement(for: url, style: draft.style)
        let sampleRate = 44_100.0
        let outputFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("caf")
        try? FileManager.default.removeItem(at: outputURL)

        guard let soundBankURL = systemSoundBankURL else {
            appendPreviewDiagnostic("System sound bank missing; using built-in synthesized fallback.")
            return try renderSynthesizedMarimbaFile(
                events: arrangement.noteEvents(startTime: draft.trimStart, duration: draft.trimDuration),
                duration: draft.trimDuration,
                outputVolume: arrangement.outputVolume
            )
        }
        appendPreviewDiagnostic("Using bundled sound bank: \(soundBankURL.lastPathComponent)")

        let engine = AVAudioEngine()
        let sampler = AVAudioUnitSampler()
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: outputFormat)
        engine.mainMixerNode.outputVolume = arrangement.outputVolume

        try sampler.loadSoundBankInstrument(
            at: soundBankURL,
            program: 12,
            bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
            bankLSB: UInt8(kAUSampler_DefaultBankLSB)
        )

        let remixLayers = sheetRemixLayers(
            for: arrangement,
            startTime: draft.trimStart,
            duration: draft.trimDuration,
            mode: draft.remixMode
        )
        var remixSamplers: [Int: AVAudioUnitSampler] = [:]
        for layer in remixLayers {
            let layerSampler = AVAudioUnitSampler()
            engine.attach(layerSampler)
            engine.connect(layerSampler, to: engine.mainMixerNode, format: outputFormat)
            try layerSampler.loadSoundBankInstrument(
                at: soundBankURL,
                program: layer.program,
                bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                bankLSB: UInt8(kAUSampler_DefaultBankLSB)
            )
            remixSamplers[layer.channel] = layerSampler
        }
        if remixLayers.isEmpty {
            appendPreviewDiagnostic("Remix layers disabled; rendering melody only.")
        } else {
            appendPreviewDiagnostic("Sheet remix: \(draft.remixMode.rawValue) using \(remixLayers.map(\.name).joined(separator: ", ")).")
        }

        try engine.enableManualRenderingMode(.offline, format: outputFormat, maximumFrameCount: 512)
        let outputFile = try AVAudioFile(forWriting: outputURL, settings: outputFormat.settings)
        let buffer = AVAudioPCMBuffer(
            pcmFormat: engine.manualRenderingFormat,
            frameCapacity: engine.manualRenderingMaximumFrameCount
        )!

        let events = arrangement.noteEvents(
            startTime: draft.trimStart,
            duration: draft.trimDuration
        )
        let allEvents = (events + remixLayers.flatMap(\.events)).sorted { lhs, rhs in
            if lhs.time == rhs.time {
                return lhs.isOn && !rhs.isOn
            }
            return lhs.time < rhs.time
        }
        var nextEventIndex = 0
        var renderedFrames: AVAudioFramePosition = 0
        let totalFrames = AVAudioFramePosition((draft.trimDuration * sampleRate).rounded(.up))

        try engine.start()
        while renderedFrames < totalFrames {
            while nextEventIndex < allEvents.count {
                let eventFrame = AVAudioFramePosition((allEvents[nextEventIndex].time * sampleRate).rounded(.down))
                guard eventFrame <= renderedFrames else { break }

                let event = allEvents[nextEventIndex]
                let targetSampler = event.channel == 0 ? sampler : remixSamplers[Int(event.channel)]
                if event.isOn {
                    targetSampler?.startNote(event.note, withVelocity: event.velocity, onChannel: event.channel)
                } else {
                    targetSampler?.stopNote(event.note, onChannel: event.channel)
                }
                nextEventIndex += 1
            }

            let framesRemaining = totalFrames - renderedFrames
            let framesToRender = min(AVAudioFrameCount(framesRemaining), buffer.frameCapacity)
            let status = try engine.renderOffline(framesToRender, to: buffer)

            switch status {
            case .success:
                try outputFile.write(from: buffer)
                renderedFrames += AVAudioFramePosition(buffer.frameLength)
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                continue
            case .error:
                throw AudioEngineError.manualRenderingFailed
            @unknown default:
                throw AudioEngineError.manualRenderingFailed
            }
        }

        engine.stop()
        engine.disableManualRenderingMode()
        if arrangement.hasDetectedMelody {
            appendPreviewDiagnostic("Rendered sheet from \(arrangement.melodyNotes.count) detected melody notes.")
        } else {
            appendPreviewDiagnostic("Rendered sheet from chords: \(arrangement.chordNames.joined(separator: " - "))")
        }

        return outputURL
    }

    private func sheetRemixLayers(
        for arrangement: SheetMusicArrangement,
        startTime: Double,
        duration: Double,
        mode: MIDIRemixMode
    ) -> [MIDIRemixLayer] {
        guard mode != .none else { return [] }

        let sourceEvents = arrangement.remixEvents(startTime: startTime, duration: duration)
        let bassEvents = sourceEvents.filter { $0.channel == 1 }
        let padEvents = sourceEvents.filter { $0.channel == 2 }
        let sparkleEvents = sourceEvents.filter { $0.channel == 3 }

        switch mode {
        case .none:
            return []
        case .softBand:
            return [
                midiRemixLayer(name: "Soft Bass", program: 32, channel: 1, events: bassEvents),
                midiRemixLayer(name: "Warm Pad", program: 89, channel: 2, events: padEvents)
            ].filter { !$0.events.isEmpty }
        case .sparkle:
            let sparseBass = bassEvents.enumerated().compactMap { index, event in
                index.isMultiple(of: 4) || !event.isOn ? event : nil
            }
            return [
                midiRemixLayer(name: "Phrase Bells", program: 9, channel: 1, events: sparkleEvents),
                midiRemixLayer(name: "Anchor Bass", program: 32, channel: 2, events: sparseBass)
            ].filter { !$0.events.isEmpty }
        case .cinematic:
            let stringEvents = padEvents.map { event in
                SheetMusicArrangement.NoteEvent(
                    time: event.time,
                    note: UInt8(min(max(Int(event.note) - 12, 36), 84)),
                    velocity: event.isOn ? UInt8(max(Int(event.velocity) - 8, 12)) : 0,
                    isOn: event.isOn,
                    channel: 3
                )
            }
            return [
                midiRemixLayer(name: "Round Bass", program: 32, channel: 1, events: bassEvents),
                midiRemixLayer(name: "Warm Pad", program: 89, channel: 2, events: padEvents),
                midiRemixLayer(name: "Soft Strings", program: 48, channel: 3, events: stringEvents)
            ].filter { !$0.events.isEmpty }
        }
    }

    private func renderSynthesizedMarimbaFile(
        events: [SheetMusicArrangement.NoteEvent],
        duration: Double,
        outputVolume: Float
    ) throws -> URL {
        let sampleRate = 44_100.0
        let totalFrames = max(1, Int((duration * sampleRate).rounded(.up)))
        var left = [Float](repeating: 0, count: totalFrames)
        var right = [Float](repeating: 0, count: totalFrames)
        let notes = synthNotes(from: events, fallbackEndTime: duration)

        for note in notes {
            let startFrame = max(0, Int((note.startTime * sampleRate).rounded(.down)))
            let endFrame = min(totalFrames, Int(((note.endTime + 0.9) * sampleRate).rounded(.up)))
            guard startFrame < endFrame else { continue }

            let frequency = frequency(forMIDINote: note.note)
            let baseAmplitude = Double(note.velocity) / 127.0 * 0.36 * Double(outputVolume)
            let pan = Double(Int(note.note) % 5 - 2) * 0.08
            let leftGain = Float(1.0 - max(pan, 0))
            let rightGain = Float(1.0 + min(pan, 0))

            for frame in startFrame..<endFrame {
                let time = Double(frame) / sampleRate
                let elapsed = time - note.startTime
                guard elapsed >= 0 else { continue }

                let attack = min(elapsed / 0.008, 1)
                let decay = exp(-elapsed * 5.8)
                let release = time > note.endTime ? exp(-(time - note.endTime) * 10.0) : 1
                let envelope = attack * decay * release
                guard envelope > 0.0003 else { continue }

                let phase = 2 * Double.pi * frequency * elapsed
                let tone = sin(phase)
                    + 0.42 * sin(phase * 2.01)
                    + 0.22 * sin(phase * 3.92)
                    + 0.12 * sin(phase * 5.01)
                let sample = Float(tone * baseAmplitude * envelope)
                left[frame] += sample * leftGain
                right[frame] += sample * rightGain
            }
        }

        let outputFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("caf")
        try? FileManager.default.removeItem(at: outputURL)

        let outputFile = try AVAudioFile(forWriting: outputURL, settings: outputFormat.settings)
        let chunkSize = 4_096
        var frame = 0
        while frame < totalFrames {
            let count = min(chunkSize, totalFrames - frame)
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: outputFormat,
                frameCapacity: AVAudioFrameCount(count)
            ) else {
                throw AudioEngineError.cannotCreatePCMBuffer
            }

            buffer.frameLength = AVAudioFrameCount(count)
            guard let channels = buffer.floatChannelData else {
                throw AudioEngineError.cannotCreatePCMBuffer
            }

            for index in 0..<count {
                channels[0][index] = max(-0.95, min(0.95, left[frame + index]))
                channels[1][index] = max(-0.95, min(0.95, right[frame + index]))
            }

            try outputFile.write(from: buffer)
            frame += count
        }

        appendPreviewDiagnostic("Rendered built-in synthesized file: \(outputURL.path)")
        appendPreviewDiagnostic("Synth note count: \(notes.count)")
        return outputURL
    }

    private func makeRemixLayerSamplers(
        soundBankURL: URL,
        engine: AVAudioEngine,
        outputFormat: AVAudioFormat,
        style: MarimbaStyle
    ) throws -> [AVAudioUnitSampler] {
        let layerPrograms: [UInt8]
        switch style {
        case .organic:
            layerPrograms = [32, 48, 10]
        case .classic:
            layerPrograms = [32, 48, 10]
        case .cute:
            layerPrograms = [32, 89, 14]
        case .chill:
            layerPrograms = [32, 89, 92]
        case .fast:
            layerPrograms = [33, 80, 10]
        }

        return try layerPrograms.map { program in
            let sampler = AVAudioUnitSampler()
            engine.attach(sampler)
            engine.connect(sampler, to: engine.mainMixerNode, format: outputFormat)
            try sampler.loadSoundBankInstrument(
                at: soundBankURL,
                program: program,
                bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                bankLSB: UInt8(kAUSampler_DefaultBankLSB)
            )
            return sampler
        }
    }

    private func synthNotes(
        from events: [SheetMusicArrangement.NoteEvent],
        fallbackEndTime: Double
    ) -> [SynthNote] {
        var activeNotes: [UInt8: (startTime: Double, velocity: UInt8)] = [:]
        var notes: [SynthNote] = []

        for event in events.sorted(by: { $0.time < $1.time }) {
            if event.isOn {
                activeNotes[event.note] = (event.time, event.velocity)
            } else if let activeNote = activeNotes.removeValue(forKey: event.note) {
                notes.append(
                    SynthNote(
                        note: event.note,
                        velocity: activeNote.velocity,
                        startTime: activeNote.startTime,
                        endTime: max(event.time, activeNote.startTime + 0.08)
                    )
                )
            }
        }

        for (note, activeNote) in activeNotes {
            notes.append(
                SynthNote(
                    note: note,
                    velocity: activeNote.velocity,
                    startTime: activeNote.startTime,
                    endTime: min(fallbackEndTime, activeNote.startTime + 0.25)
                )
            )
        }

        return notes
    }

    private func frequency(forMIDINote note: UInt8) -> Double {
        440.0 * pow(2.0, (Double(note) - 69.0) / 12.0)
    }

    private func sheetArrangement(for url: URL, style: MarimbaStyle) throws -> SheetMusicArrangement {
        if let cached = sheetArrangementCache[url], cached.style == style {
            return cached
        }

        if url.pathExtension.lowercased() == "json" {
            let arrangement = try aiSheetArrangement(for: url, style: style)
            sheetArrangementCache[url] = arrangement
            return arrangement
        }

        let recognizedText = try recognizeText(in: url)
        let chordNames = SheetMusicArrangement.extractChordNames(from: recognizedText)
        let detectionResult = (try? SheetMusicNoteDetector.detectNotes(in: url, style: style))
            ?? SheetMusicNoteDetector.Result(melodyNotes: [], diagnostics: ["Sheet note detection failed before diagnostics."])
        for diagnostic in detectionResult.diagnostics {
            appendPreviewDiagnostic(diagnostic)
        }
        let melodyNotes = detectionResult.melodyNotes
        let arrangement = SheetMusicArrangement(chordNames: chordNames, style: style, melodyNotes: melodyNotes)
        if !melodyNotes.isEmpty {
            appendPreviewDiagnostic(
                "Sheet melody cleanup: \(melodyNotes.count) -> \(arrangement.melodyNotes.count), duration=\(String(format: "%.2f", arrangement.duration))s"
            )
            appendPreviewDiagnostic("Sheet melody aligned to intro pulse: 136 BPM, grid=\(String(format: "%.3f", 60.0 / 136.0 / 2.0))s")
            appendPreviewDiagnostic(
                "Sheet cleaned rhythm sample: \(arrangement.melodyNotes.prefix(8).map { String(format: "%.2f/%.2f/%d", $0.startTime, $0.duration, $0.pitch) }.joined(separator: ", "))"
            )
        }
        sheetArrangementCache[url] = arrangement
        return arrangement
    }

    private func aiSheetArrangement(for url: URL, style: MarimbaStyle) throws -> SheetMusicArrangement {
        let data = try Data(contentsOf: url)
        let score = try JSONDecoder().decode(AISheetScore.self, from: data)
        let tempo = max(score.tempo ?? 92, 40)
        let secondsPerBeat = 60.0 / Double(tempo)
        let melodyNotes = try score.notes.map { note in
            SheetMelodyNote(
                startTime: max(note.startBeat, 0) * secondsPerBeat,
                duration: max(note.durationBeats, 0.125) * secondsPerBeat,
                pitch: try Self.midiPitch(fromAIName: note.pitch),
                velocity: UInt8(min(max(note.velocity ?? 88, 1), 127))
            )
        }
        let chordNames = score.chords.map(\.name)
        appendPreviewDiagnostic("AI sheet title: \(score.title ?? url.deletingPathExtension().lastPathComponent)")
        appendPreviewDiagnostic("AI sheet tempo: \(tempo) BPM")
        appendPreviewDiagnostic("AI sheet notes: \(melodyNotes.count)")
        appendPreviewDiagnostic("AI sheet chords: \(chordNames.joined(separator: ", "))")
        return SheetMusicArrangement(chordNames: chordNames, style: style, melodyNotes: melodyNotes)
    }

    private static func midiPitch(fromAIName rawPitch: String) throws -> UInt8 {
        let pattern = #"^([A-Ga-g])([#b]?)(-?\d+)$"#
        guard
            let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: rawPitch, range: NSRange(rawPitch.startIndex..<rawPitch.endIndex, in: rawPitch)),
            match.numberOfRanges == 4,
            let letterRange = Range(match.range(at: 1), in: rawPitch),
            let accidentalRange = Range(match.range(at: 2), in: rawPitch),
            let octaveRange = Range(match.range(at: 3), in: rawPitch),
            let octave = Int(rawPitch[octaveRange])
        else {
            throw AudioEngineError.invalidAISheet("Pitch không hợp lệ: \(rawPitch). Dùng dạng C4, F#4 hoặc Bb3.")
        }

        let pitchClass: Int
        switch rawPitch[letterRange].uppercased() {
        case "C":
            pitchClass = 0
        case "D":
            pitchClass = 2
        case "E":
            pitchClass = 4
        case "F":
            pitchClass = 5
        case "G":
            pitchClass = 7
        case "A":
            pitchClass = 9
        case "B":
            pitchClass = 11
        default:
            pitchClass = 0
        }

        let accidental = String(rawPitch[accidentalRange])
        let adjustedPitchClass = pitchClass + (accidental == "#" ? 1 : accidental == "b" ? -1 : 0)
        let midi = (octave + 1) * 12 + adjustedPitchClass
        guard (0...127).contains(midi) else {
            throw AudioEngineError.invalidAISheet("Pitch ngoài MIDI range: \(rawPitch).")
        }
        return UInt8(midi)
    }

    private func recognizeText(in url: URL) throws -> [String] {
        guard let image = UIImage(contentsOfFile: url.path)?.cgImage else {
            throw AudioEngineError.unsupportedSheetImage
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.01

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        let observations = request.results ?? []
        return observations
            .sorted { lhs, rhs in
                let yDelta = abs(lhs.boundingBox.midY - rhs.boundingBox.midY)
                if yDelta > 0.025 {
                    return lhs.boundingBox.midY > rhs.boundingBox.midY
                }
                return lhs.boundingBox.minX < rhs.boundingBox.minX
            }
            .compactMap { $0.topCandidates(1).first?.string }
    }

    private func exportM4R(from sourceURL: URL) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw AudioEngineError.cannotCreateExporter
        }

        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        let m4aURL = baseURL.appendingPathExtension("m4a")
        let outputURL = baseURL.appendingPathExtension("m4r")

        try? FileManager.default.removeItem(at: m4aURL)
        try? FileManager.default.removeItem(at: outputURL)

        exporter.outputURL = m4aURL
        exporter.outputFileType = .m4a
        try await exporter.export(to: m4aURL, as: .m4a)
        try FileManager.default.moveItem(at: m4aURL, to: outputURL)

        return outputURL
    }

    private func exportMP3(from sourceURL: URL, draft: RingtoneDraft) throws -> URL {
        let sourceFile = try AVAudioFile(forReading: sourceURL)
        let clientFormat = sourceFile.processingFormat
        guard let outputFormat = makeMP3Format(sampleRate: clientFormat.sampleRate, channels: clientFormat.channelCount) else {
            throw AudioEngineError.unsupportedMP3Format
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mp3")
        try? FileManager.default.removeItem(at: outputURL)

        var extAudioFile: ExtAudioFileRef?
        var result = ExtAudioFileCreateWithURL(
            outputURL as CFURL,
            kAudioFileMP3Type,
            outputFormat.streamDescription,
            nil,
            AudioFileFlags.eraseFile.rawValue,
            &extAudioFile
        )
        guard result == noErr, let extAudioFile else {
            throw AudioEngineError.mp3EncodingFailed(result)
        }
        defer { ExtAudioFileDispose(extAudioFile) }

        var clientDescription = clientFormat.streamDescription.pointee
        result = ExtAudioFileSetProperty(
            extAudioFile,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &clientDescription
        )
        guard result == noErr else {
            throw AudioEngineError.mp3EncodingFailed(result)
        }

        let bitrate: UInt32 = 192_000
        if let converter = try? audioConverter(from: extAudioFile) {
            var mutableBitrate = bitrate
            AudioConverterSetProperty(
                converter,
                kAudioConverterEncodeBitRate,
                UInt32(MemoryLayout<UInt32>.size),
                &mutableBitrate
            )
        }

        let framesPerChunk = AVAudioFrameCount(4_096)
        while true {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: clientFormat, frameCapacity: framesPerChunk) else {
                throw AudioEngineError.cannotCreatePCMBuffer
            }
            try sourceFile.read(into: buffer, frameCount: framesPerChunk)
            guard buffer.frameLength > 0 else { break }

            result = ExtAudioFileWrite(extAudioFile, buffer.frameLength, buffer.audioBufferList)
            guard result == noErr else {
                throw AudioEngineError.mp3EncodingFailed(result)
            }
        }

        return outputURL
    }

    private func exportVisualizerVideo(audioURL: URL, draft: RingtoneDraft) async throws -> URL {
        let audioAsset = AVURLAsset(url: audioURL)
        let duration = max(try audioDuration(for: audioURL), 0.5)
        let silentVideoURL = try await renderVisualizerVideoOnly(duration: duration, draft: draft, audioURL: audioURL)

        let videoAsset = AVURLAsset(url: silentVideoURL)
        let composition = AVMutableComposition()

        guard
            let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first,
            let compositionVideoTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            )
        else {
            throw AudioEngineError.videoEncodingFailed
        }

        let timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 600))
        try compositionVideoTrack.insertTimeRange(timeRange, of: videoTrack, at: .zero)
        compositionVideoTrack.preferredTransform = try await videoTrack.load(.preferredTransform)

        if
            let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first,
            let compositionAudioTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            )
        {
            try compositionAudioTrack.insertTimeRange(timeRange, of: audioTrack, at: .zero)
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mp4")
        try? FileManager.default.removeItem(at: outputURL)

        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw AudioEngineError.cannotCreateExporter
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        try await exporter.export(to: outputURL, as: .mp4)
        return outputURL
    }

    private func renderVisualizerVideoOnly(duration: Double, draft: RingtoneDraft, audioURL: URL) async throws -> URL {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mp4")
        try? FileManager.default.removeItem(at: outputURL)

        let size = videoPixelSize(for: draft)
        appendPreviewDiagnostic("Rendering visualizer frames: \(size.width)x\(size.height), duration=\(String(format: "%.2f", duration))s")
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: videoBitrate(for: draft),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: size.width,
            kCVPixelBufferHeightKey as String: size.height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: attributes
        )

        guard writer.canAdd(input) else {
            throw AudioEngineError.videoEncodingFailed
        }
        writer.add(input)

        guard writer.startWriting() else {
            throw writer.error ?? AudioEngineError.videoEncodingFailed
        }
        writer.startSession(atSourceTime: .zero)

        let fps = draft.videoFrameRate.rawValue
        let frameCount = max(1, Int((duration * Double(fps)).rounded(.up)))
        let audioEnvelope = (try? audioEnvelopeLevels(for: audioURL, duration: duration, fps: fps)) ?? Array(repeating: 0.45, count: frameCount)
        let backgroundProvider = await VideoBackgroundFrameProvider(draft: draft, duration: duration)
        let avatarImage = draft.avatarImageURL.flatMap { UIImage(contentsOfFile: $0.path) }

        for frame in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(2))
            }
            let time = Double(frame) / Double(fps)
            let audioLevel = audioEnvelope[min(frame, audioEnvelope.count - 1)]
            guard let pixelBuffer = makeVideoPixelBuffer(width: size.width, height: size.height) else {
                throw AudioEngineError.videoEncodingFailed
            }
            drawVisualizerFrame(
                into: pixelBuffer,
                size: CGSize(width: size.width, height: size.height),
                time: time,
                duration: duration,
                audioLevel: audioLevel,
                draft: draft,
                backgroundImage: await backgroundProvider.image(at: time),
                avatarImage: avatarImage
            )
            let presentationTime = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
            guard adaptor.append(pixelBuffer, withPresentationTime: presentationTime) else {
                throw writer.error ?? AudioEngineError.videoEncodingFailed
            }
        }

        input.markAsFinished()
        writer.finishWriting {}
        while writer.status == .writing {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard writer.status == .completed else {
            throw writer.error ?? AudioEngineError.videoEncodingFailed
        }
        return outputURL
    }

    private func audioEnvelopeLevels(for audioURL: URL, duration: Double, fps: Int) throws -> [Double] {
        let file = try AVAudioFile(forReading: audioURL)
        let format = file.processingFormat
        let videoFrameCount = max(1, Int((duration * Double(fps)).rounded(.up)))
        let audioFramesPerVideoFrame = max(1, AVAudioFrameCount((format.sampleRate / Double(max(fps, 1))).rounded(.up)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: audioFramesPerVideoFrame) else {
            throw AudioEngineError.cannotCreatePCMBuffer
        }

        var rawLevels: [Double] = []
        rawLevels.reserveCapacity(videoFrameCount)
        for _ in 0..<videoFrameCount {
            try file.read(into: buffer, frameCount: audioFramesPerVideoFrame)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else {
                rawLevels.append(0)
                continue
            }

            var sum: Double = 0
            let channelCount = Int(format.channelCount)
            let frameLength = Int(buffer.frameLength)
            for channel in 0..<channelCount {
                for frame in 0..<frameLength {
                    let sample = Double(channels[channel][frame])
                    sum += sample * sample
                }
            }
            let divisor = max(channelCount * frameLength, 1)
            rawLevels.append(sqrt(sum / Double(divisor)))
        }

        let maxLevel = max(rawLevels.max() ?? 0, 0.0001)
        let normalized = rawLevels.map { pow(min(max($0 / maxLevel, 0), 1), 0.58) }
        guard normalized.count > 2 else { return normalized }

        return normalized.indices.map { index in
            let previous = normalized[max(index - 1, normalized.startIndex)]
            let current = normalized[index]
            let next = normalized[min(index + 1, normalized.index(before: normalized.endIndex))]
            return previous * 0.20 + current * 0.60 + next * 0.20
        }
    }

    private func makeVideoPixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let options: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32ARGB,
            options as CFDictionary,
            &pixelBuffer
        )
        return pixelBuffer
    }

    private func drawVisualizerFrame(
        into pixelBuffer: CVPixelBuffer,
        size: CGSize,
        time: Double,
        duration: Double,
        audioLevel: Double,
        draft: RingtoneDraft,
        backgroundImage: UIImage?,
        avatarImage: UIImage?
    ) {
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixelBuffer),
                width: Int(size.width),
                height: Int(size.height),
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
            )
        else { return }

        let rect = CGRect(origin: .zero, size: size)
        drawVideoBackground(in: context, rect: rect, image: backgroundImage, draft: draft)
        drawVideoOrnaments(in: context, size: size)

        let center = videoPreviewWaveCenter(for: size, draft: draft)
        let waveDiameter = videoPreviewWaveDiameter(for: size, draft: draft)
        let avatarRadius = waveDiameter * 0.25
        let reactiveDiameter = waveDiameter * CGFloat(1 + videoAudioBoost(level: audioLevel) * 0.05)
        let reactiveAvatarRadius = avatarRadius * CGFloat(1 + videoAudioBoost(level: audioLevel) * 0.070)
        switch draft.visualizerStyle {
        case .circularBars:
            drawPreviewCircularRing(in: context, center: center, diameter: reactiveDiameter, time: time, audioLevel: audioLevel, draft: draft)
            drawPreviewCircularBars(in: context, center: center, diameter: reactiveDiameter, time: time, audioLevel: audioLevel, draft: draft)
            drawAvatar(in: context, center: center, radius: reactiveAvatarRadius, image: avatarImage, time: time, draft: draft)
        case .horizontalBars:
            drawAvatar(in: context, center: CGPoint(x: center.x, y: center.y - waveDiameter * 0.22), radius: reactiveAvatarRadius, image: avatarImage, time: time, draft: draft)
            drawHorizontalWaveform(in: context, size: size, centerY: center.y + waveDiameter * 0.34, time: time, amplitude: 0.20 + videoAudioBoost(level: audioLevel) * 0.95, draft: draft)
        case .linearStroke:
            drawAvatar(in: context, center: CGPoint(x: center.x, y: center.y - waveDiameter * 0.20), radius: reactiveAvatarRadius, image: avatarImage, time: time, draft: draft)
            drawLinearStrokeWaveform(in: context, size: size, centerY: center.y + waveDiameter * 0.34, time: time, amplitude: 0.18 + videoAudioBoost(level: audioLevel) * 0.92, draft: draft)
        case .concentricRings:
            drawConcentricRings(in: context, center: center, diameter: reactiveDiameter, time: time, audioLevel: audioLevel, draft: draft)
            drawAvatar(in: context, center: center, radius: reactiveAvatarRadius, image: avatarImage, time: time, draft: draft)
        case .blob:
            drawBlobVisualizer(in: context, center: center, diameter: reactiveDiameter, time: time, audioLevel: audioLevel, draft: draft)
            drawAvatar(in: context, center: center, radius: reactiveAvatarRadius, image: avatarImage, time: time, draft: draft)
        case .mirrorBars:
            drawMirrorBarsVisualizer(in: context, center: center, diameter: reactiveDiameter, time: time, audioLevel: audioLevel, draft: draft)
            drawAvatar(in: context, center: center, radius: reactiveAvatarRadius, image: avatarImage, time: time, draft: draft)
        case .neonTunnel:
            drawNeonTunnelVisualizer(in: context, center: center, diameter: reactiveDiameter, time: time, audioLevel: audioLevel, draft: draft)
            drawAvatar(in: context, center: center, radius: reactiveAvatarRadius, image: avatarImage, time: time, draft: draft)
        case .particleOrbit:
            drawParticleOrbitVisualizer(in: context, center: center, diameter: reactiveDiameter, time: time, audioLevel: audioLevel, draft: draft)
            drawAvatar(in: context, center: center, radius: reactiveAvatarRadius, image: avatarImage, time: time, draft: draft)
        case .spectrumGrid:
            drawAvatar(in: context, center: CGPoint(x: center.x, y: center.y - waveDiameter * 0.22), radius: reactiveAvatarRadius * 0.9, image: avatarImage, time: time, draft: draft)
            drawSpectrumGridVisualizer(in: context, size: size, center: CGPoint(x: center.x, y: center.y + waveDiameter * 0.30), diameter: reactiveDiameter, time: time, audioLevel: audioLevel, draft: draft)
        case .ribbonWave:
            drawAvatar(in: context, center: CGPoint(x: center.x, y: center.y - waveDiameter * 0.22), radius: reactiveAvatarRadius, image: avatarImage, time: time, draft: draft)
            drawRibbonWaveVisualizer(in: context, size: size, centerY: center.y + waveDiameter * 0.34, time: time, audioLevel: audioLevel, draft: draft)
        }
    }

    private func drawVideoBackground(in context: CGContext, rect: CGRect, image: UIImage?, draft: RingtoneDraft) {
        if let cgImage = image?.cgImage {
            context.saveGState()
            context.clip(to: rect)
            let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
            let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
            let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            let drawRect = CGRect(
                x: rect.midX - drawSize.width / 2,
                y: rect.midY - drawSize.height / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            context.draw(cgImage, in: drawRect)
            drawVideoOverlayTint(in: context, rect: rect, tint: draft.videoOverlayTint)
            context.restoreGState()
            return
        }

        let base = draft.videoOverlayTint.backgroundUIColorPair
        let colors = [base.0.cgColor, base.1.cgColor] as CFArray
        let locations: [CGFloat] = [0, 1]
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations)!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: rect.width, y: rect.height), options: [])
    }

    private func drawVideoOverlayTint(in context: CGContext, rect: CGRect, tint: VideoOverlayTint) {
        let overlay = tint.overlayUIColorPair
        guard overlay.0.cgColor.alpha > 0 || overlay.1.cgColor.alpha > 0 else { return }

        let colors = [overlay.0.cgColor, overlay.1.cgColor] as CFArray
        let locations: [CGFloat] = [0, 1]
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations)!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: rect.width, y: rect.height), options: [])
    }

    private func drawVideoOrnaments(in context: CGContext, size: CGSize) {
        let blobs: [(CGPoint, CGFloat, UIColor)] = [
            (CGPoint(x: size.width * 0.17, y: size.height * 0.24), min(size.width, size.height) * 0.22, UIColor.systemYellow.withAlphaComponent(0.18)),
            (CGPoint(x: size.width * 0.88, y: size.height * 0.18), min(size.width, size.height) * 0.16, UIColor.systemPink.withAlphaComponent(0.28)),
            (CGPoint(x: size.width * 0.08, y: size.height * 0.74), min(size.width, size.height) * 0.20, UIColor.systemTeal.withAlphaComponent(0.16))
        ]

        for blob in blobs {
            context.setFillColor(blob.2.cgColor)
            let rect = CGRect(
                x: blob.0.x - blob.1,
                y: blob.0.y - blob.1,
                width: blob.1 * 2,
                height: blob.1 * 2
            )
            context.fillEllipse(in: rect)
        }
    }

    private func videoPreviewWaveCenter(for size: CGSize, draft: RingtoneDraft) -> CGPoint {
        switch draft.videoAspectRatio {
        case .portrait:
            return CGPoint(x: size.width / 2, y: size.height * 0.47)
        case .landscape:
            return CGPoint(x: size.width / 2, y: size.height * 0.46)
        case .square:
            return CGPoint(x: size.width / 2, y: size.height * 0.46)
        }
    }

    private func videoPreviewWaveDiameter(for size: CGSize, draft: RingtoneDraft) -> CGFloat {
        let shortSide = min(size.width, size.height)
        switch draft.videoAspectRatio {
        case .portrait:
            return shortSide * 0.55
        case .landscape:
            return shortSide * 0.58
        case .square:
            return shortSide * 0.52
        }
    }

    private func drawPreviewCircularRing(in context: CGContext, center: CGPoint, diameter: CGFloat, time: Double, audioLevel: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        let dotCount = 64
        let radius = diameter / 2
        let dotRadius = max(2, diameter * CGFloat(0.010 + videoAudioBoost(level: audioLevel) * 0.004))
        let rotation = CGFloat(time * 0.31)

        for index in 0..<dotCount {
            let angle = (CGFloat(index) / CGFloat(dotCount)) * .pi * 2 + rotation
            let point = CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
            let color = UIColor(cgColor: colors[index % colors.count]).withAlphaComponent(0.78).cgColor
            context.setFillColor(color)
            context.fillEllipse(in: CGRect(x: point.x - dotRadius, y: point.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
        }
    }

    private func drawPreviewCircularBars(in context: CGContext, center: CGPoint, diameter: CGFloat, time: Double, audioLevel: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        let barCount = 44
        let radius = diameter * 0.79
        let width = max(4, diameter * 0.018)
        context.setLineCap(.round)

        for index in 0..<barCount {
            let angle = (CGFloat(index) / CGFloat(barCount)) * .pi * 2
            let pulse = CGFloat(videoWavePulse(index: index, time: time, level: audioLevel))
            let length = diameter * (0.07 + pulse * 0.22)
            let start = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            let end = CGPoint(x: center.x + cos(angle) * (radius + length), y: center.y + sin(angle) * (radius + length))
            context.setStrokeColor(UIColor(cgColor: colors[index % colors.count]).withAlphaComponent(0.96).cgColor)
            context.setLineWidth(width)
            context.move(to: start)
            context.addLine(to: end)
            context.strokePath()
        }
    }

    private func drawAvatar(in context: CGContext, center: CGPoint, radius: CGFloat, image: UIImage?, time: Double, draft: RingtoneDraft) {
        let avatarRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        context.saveGState()
        let clippedRect = avatarRect.insetBy(dx: 4, dy: 4)
        context.addEllipse(in: clippedRect)
        context.clip()
        if draft.rotatesAvatar {
            context.translateBy(x: clippedRect.midX, y: clippedRect.midY)
            context.rotate(by: CGFloat(time * 0.38))
            context.translateBy(x: -clippedRect.midX, y: -clippedRect.midY)
        }
        if let image {
            let drawRect = aspectFillRect(imageSize: image.size, targetRect: clippedRect)
            UIGraphicsPushContext(context)
            image.draw(in: drawRect)
            UIGraphicsPopContext()
        } else {
            context.setFillColor(UIColor(red: 0.14, green: 0.13, blue: 0.24, alpha: 1).cgColor)
            context.fill(avatarRect)
            drawText(
                "♪",
                in: avatarRect.offsetBy(dx: 0, dy: radius * 0.06),
                context: context,
                font: UIFont.systemFont(ofSize: radius * 1.0, weight: .bold),
                color: UIColor.white.withAlphaComponent(0.92)
            )
        }
        context.restoreGState()

        if image != nil {
            context.setStrokeColor(UIColor.white.withAlphaComponent(0.12).cgColor)
            context.setLineWidth(max(1, radius * 0.018))
            context.strokeEllipse(in: clippedRect)
        }
    }

    private func aspectFillRect(imageSize: CGSize, targetRect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, targetRect.width > 0, targetRect.height > 0 else {
            return targetRect
        }

        let scale = max(targetRect.width / imageSize.width, targetRect.height / imageSize.height)
        let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: targetRect.midX - drawSize.width / 2,
            y: targetRect.midY - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )
    }

    private func drawCircularWaveform(in context: CGContext, center: CGPoint, radius: CGFloat, time: Double, amplitude: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        let barCount = max(48, min(draft.wavePreset?.pointCount ?? 72, 120))
        context.setLineCap(.round)
        for index in 0..<barCount {
            let angle = (CGFloat(index) / CGFloat(barCount)) * .pi * 2
            let wave = CGFloat(0.45 + 0.55 * abs(sin(Double(index) * 0.37 + time * 4.2)))
            let length = CGFloat(20 + 78 * amplitude) * wave
            let start = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            let end = CGPoint(x: center.x + cos(angle) * (radius + length), y: center.y + sin(angle) * (radius + length))
            context.setStrokeColor(colors[index % colors.count])
            context.setLineWidth(5)
            context.move(to: start)
            context.addLine(to: end)
            context.strokePath()
        }
    }

    private func drawHorizontalWaveform(in context: CGContext, size: CGSize, centerY: CGFloat, time: Double, amplitude: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        let barCount = max(38, min(draft.wavePreset?.pointCount ?? 58, 100))
        let width = size.width * 0.78
        let startX = (size.width - width) / 2
        let step = width / CGFloat(barCount)
        context.setLineCap(.round)
        for index in 0..<barCount {
            let x = startX + CGFloat(index) * step
            let wave = CGFloat(0.28 + 0.72 * abs(sin(Double(index) * 0.31 + time * 5.2)))
            let height = CGFloat(16 + 116 * amplitude) * wave
            context.setStrokeColor(colors[index % colors.count])
            context.setLineWidth(max(3, step * 0.48))
            context.move(to: CGPoint(x: x, y: centerY - height / 2))
            context.addLine(to: CGPoint(x: x, y: centerY + height / 2))
            context.strokePath()
        }
    }

    private func drawLinearStrokeWaveform(in context: CGContext, size: CGSize, centerY: CGFloat, time: Double, amplitude: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        let width = size.width * 0.72
        let startX = (size.width - width) / 2
        let points = 72
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(colors.first ?? UIColor.systemOrange.cgColor)
        context.setLineWidth(max(7, min(size.width, size.height) * 0.012))
        for index in 0..<points {
            let x = startX + width * CGFloat(index) / CGFloat(points - 1)
            let wave = CGFloat(sin(Double(index) * 0.36 + time * 3.6))
            let y = centerY - wave * CGFloat(72 * amplitude)
            if index == 0 {
                context.move(to: CGPoint(x: x, y: y))
            } else {
                context.addLine(to: CGPoint(x: x, y: y))
            }
        }
        context.strokePath()
    }

    private func videoWavePulse(index: Int, time: Double, level: Double) -> Double {
        let ripple = 0.38 + 0.62 * abs(sin(time * 4.2 + Double(index) * 0.41))
        return 0.10 + videoAudioBoost(level: level) * 0.92 * ripple
    }

    private func videoAudioBoost(level: Double) -> Double {
        0.16 + pow(min(max(level, 0), 1), 0.65) * 0.94
    }

    private func drawConcentricRings(in context: CGContext, center: CGPoint, diameter: CGFloat, time: Double, audioLevel: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        let pulse = CGFloat(videoAudioBoost(level: audioLevel))
        for index in 0..<5 {
            let scale = CGFloat(0.46 + Double(index) * 0.19) + pulse * 0.07
            let radius = diameter * scale
            let rect = CGRect(x: center.x - radius / 2, y: center.y - radius / 2, width: radius, height: radius)
            context.setStrokeColor(UIColor(cgColor: colors[index % colors.count]).withAlphaComponent(0.48 + CGFloat(index) * 0.09).cgColor)
            context.setLineWidth(CGFloat(4 + index * 2))
            context.strokeEllipse(in: rect)
        }
    }

    private func drawBlobVisualizer(in context: CGContext, center: CGPoint, diameter: CGFloat, time: Double, audioLevel: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        for index in 0..<4 {
            let pulse = CGFloat(videoAudioBoost(level: audioLevel)) * CGFloat(0.82 + 0.18 * abs(sin(time * 2.2 + Double(index))))
            let width = diameter * CGFloat(0.62 + Double(index) * 0.16) * (1 + pulse * 0.18)
            let height = diameter * CGFloat(0.52 + Double(index) * 0.13) * (1 - pulse * 0.09)
            let rect = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: CGFloat(Double(index) * 0.62 + time * 0.16))
            context.translateBy(x: -center.x, y: -center.y)
            context.setFillColor(UIColor(cgColor: colors[index % colors.count]).withAlphaComponent(0.20).cgColor)
            context.fillEllipse(in: rect)
            context.restoreGState()
        }
    }

    private func drawMirrorBarsVisualizer(in context: CGContext, center: CGPoint, diameter: CGFloat, time: Double, audioLevel: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        let barCount = 22
        let step = diameter * 0.040
        let barWidth = max(4, diameter * 0.018)
        let baseGap = diameter * 0.33
        context.setLineCap(.round)

        for side in [-1, 1] {
            for index in 0..<barCount {
                let distance = CGFloat(index) * step
                let pulse = CGFloat(videoWavePulse(index: index, time: time, level: audioLevel))
                let height = diameter * (0.08 + pulse * 0.34)
                let x = center.x + CGFloat(side) * (baseGap + distance)
                let y1 = center.y - height / 2
                let y2 = center.y + height / 2
                context.setStrokeColor(UIColor(cgColor: colors[index % colors.count]).withAlphaComponent(0.92).cgColor)
                context.setLineWidth(barWidth)
                context.move(to: CGPoint(x: x, y: y1))
                context.addLine(to: CGPoint(x: x, y: y2))
                context.strokePath()
            }
        }
    }

    private func drawNeonTunnelVisualizer(in context: CGContext, center: CGPoint, diameter: CGFloat, time: Double, audioLevel: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        let boost = CGFloat(videoAudioBoost(level: audioLevel))
        for index in 0..<9 {
            let scale = CGFloat(0.42 + Double(index) * 0.095) + boost * 0.030
            let width = diameter * scale
            let rect = CGRect(x: center.x - width / 2, y: center.y - width / 2, width: width, height: width)
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: CGFloat(time * 0.11 + Double(index) * 0.13))
            context.translateBy(x: -center.x, y: -center.y)
            context.setStrokeColor(UIColor(cgColor: colors[index % colors.count]).withAlphaComponent(0.30 + CGFloat(index) * 0.060).cgColor)
            context.setLineWidth(max(3, diameter * CGFloat(0.006 + Double(index) * 0.0007)))
            context.strokeEllipse(in: rect)
            context.restoreGState()
        }
    }

    private func drawParticleOrbitVisualizer(in context: CGContext, center: CGPoint, diameter: CGFloat, time: Double, audioLevel: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        let count = 64
        for index in 0..<count {
            let pulse = CGFloat(videoWavePulse(index: index, time: time, level: audioLevel))
            let angle = CGFloat(Double(index) * .pi * 2 / Double(count) + time * 0.75)
            let radius = diameter * (0.45 + pulse * 0.16)
            let dotRadius = max(3, diameter * (0.010 + pulse * 0.020))
            let point = CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
            context.setFillColor(UIColor(cgColor: colors[index % colors.count]).withAlphaComponent(0.58 + pulse * 0.34).cgColor)
            context.fillEllipse(in: CGRect(x: point.x - dotRadius, y: point.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
        }
    }

    private func drawSpectrumGridVisualizer(in context: CGContext, size: CGSize, center: CGPoint, diameter: CGFloat, time: Double, audioLevel: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        let columns = 14
        let rows = 5
        let cell = max(8, min(size.width, size.height) * 0.020)
        let gap = cell * 0.70
        let totalWidth = CGFloat(columns) * cell + CGFloat(columns - 1) * gap
        let totalHeight = CGFloat(rows) * cell + CGFloat(rows - 1) * gap
        let origin = CGPoint(x: center.x - totalWidth / 2, y: center.y - totalHeight / 2)

        for row in 0..<rows {
            for column in 0..<columns {
                let index = row * columns + column
                let pulse = CGFloat(videoWavePulse(index: index, time: time, level: audioLevel))
                let scale = 0.58 + pulse * 0.72
                let side = cell * scale
                let rect = CGRect(
                    x: origin.x + CGFloat(column) * (cell + gap) + (cell - side) / 2,
                    y: origin.y + CGFloat(row) * (cell + gap) + (cell - side) / 2,
                    width: side,
                    height: side
                )
                context.setFillColor(UIColor(cgColor: colors[index % colors.count]).withAlphaComponent(0.18 + pulse * 0.76).cgColor)
                context.addPath(UIBezierPath(roundedRect: rect, cornerRadius: side * 0.25).cgPath)
                context.fillPath()
            }
        }
    }

    private func drawRibbonWaveVisualizer(in context: CGContext, size: CGSize, centerY: CGFloat, time: Double, audioLevel: Double, draft: RingtoneDraft) {
        let colors = videoCGColors(from: draft)
        let width = size.width * 0.78
        let startX = (size.width - width) / 2
        let points = 84
        let boost = CGFloat(videoAudioBoost(level: audioLevel))
        context.setLineCap(.round)
        context.setLineJoin(.round)

        for layer in 0..<4 {
            let layerOffset = CGFloat(layer - 1) * min(size.width, size.height) * 0.045
            context.setStrokeColor(UIColor(cgColor: colors[layer % colors.count]).withAlphaComponent(0.50 + CGFloat(layer) * 0.11).cgColor)
            context.setLineWidth(max(4, min(size.width, size.height) * CGFloat(0.008 + Double(layer) * 0.0015)))
            for index in 0..<points {
                let x = startX + width * CGFloat(index) / CGFloat(points - 1)
                let wave = CGFloat(sin(time * (2.6 + Double(layer) * 0.35) + Double(index) * 0.24 + Double(layer)))
                let y = centerY + layerOffset - wave * min(size.width, size.height) * (0.050 + boost * 0.105)
                if index == 0 {
                    context.move(to: CGPoint(x: x, y: y))
                } else {
                    context.addLine(to: CGPoint(x: x, y: y))
                }
            }
            context.strokePath()
        }
    }

    private func drawText(
        _ text: String,
        in rect: CGRect,
        context: CGContext,
        font: UIFont,
        color: UIColor,
        alignment: NSTextAlignment = .center
    ) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail

        let attributedText = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: style
            ]
        )

        context.saveGState()
        UIGraphicsPushContext(context)
        attributedText.draw(in: rect)
        UIGraphicsPopContext()
        context.restoreGState()
    }

    private func videoCGColors(from draft: RingtoneDraft) -> [CGColor] {
        draft.visualizerPalette.uiColors.map { $0.cgColor }
    }

    private func videoPixelSize(for draft: RingtoneDraft) -> (width: Int, height: Int) {
        let base = draft.videoAspectRatio.pixelSize
        guard draft.videoQuality == .hd720 else { return base }

        switch draft.videoAspectRatio {
        case .portrait:
            return (720, 1280)
        case .landscape:
            return (1280, 720)
        case .square:
            return (720, 720)
        }
    }

    private func videoBitrate(for draft: RingtoneDraft) -> Int {
        let size = videoPixelSize(for: draft)
        let pixels = Double(size.width * size.height)
        let fpsFactor = Double(draft.videoFrameRate.rawValue) / 30
        return Int(pixels * 4.2 * fpsFactor * max(0.35, min(draft.videoCompressionQuality, 1.0)))
    }

    private func audioConverter(from extAudioFile: ExtAudioFileRef) throws -> AudioConverterRef {
        var converter: AudioConverterRef?
        var size = UInt32(MemoryLayout<AudioConverterRef?>.size)
        let result = ExtAudioFileGetProperty(
            extAudioFile,
            kExtAudioFileProperty_AudioConverter,
            &size,
            &converter
        )
        guard result == noErr, let converter else {
            throw AudioEngineError.mp3EncodingFailed(result)
        }
        return converter
    }

    private func makeMP3Format(sampleRate: Double, channels: AVAudioChannelCount) -> AVAudioFormat? {
        var description = AudioStreamBasicDescription()
        description.mSampleRate = sampleRate
        description.mFormatID = kAudioFormatMPEGLayer3
        description.mChannelsPerFrame = UInt32(min(max(channels, 1), 2))

        var propertySize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioFormatGetProperty(
            kAudioFormatProperty_FormatInfo,
            0,
            nil,
            &propertySize,
            &description
        )

        guard status == noErr else { return nil }
        return AVAudioFormat(streamDescription: &description)
    }

    private func copyImportedFile(from sourceURL: URL) throws -> URL {
        let fileManager = FileManager.default
        let destinationFolder = fileManager.temporaryDirectory.appendingPathComponent("ImportedAudio", isDirectory: true)

        try fileManager.createDirectory(at: destinationFolder, withIntermediateDirectories: true)

        let destinationURL = destinationFolder
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(sourceURL.pathExtension)

        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        try? fileManager.removeItem(at: destinationURL)
        try fileManager.copyItem(at: sourceURL, to: destinationURL)
        return destinationURL
    }

    private func scheduleStop(after seconds: Double) {
        let generation = playbackStopGeneration
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.isPreviewing, self.playbackStopGeneration == generation else { return }
            self.stopPreview()
            self.statusMessage = self.tr("status.previewStopped")
        }
    }

    private func startMIDIPreview(url: URL, draft: RingtoneDraft) throws {
        guard let soundBankURL = systemSoundBankURL else {
            throw AudioEngineError.missingSoundBank
        }
        appendPreviewDiagnostic("Using bundled sound bank: \(soundBankURL.lastPathComponent)")

        try configurePlaybackSession()

        let engine = AVAudioEngine()
        let sampler = AVAudioUnitSampler()
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
        engine.mainMixerNode.outputVolume = 1

        try sampler.loadSoundBankInstrument(
            at: soundBankURL,
            program: 12,
            bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
            bankLSB: UInt8(kAUSampler_DefaultBankLSB)
        )

        let sequencer = AVAudioSequencer(audioEngine: engine)
        try sequencer.load(from: url, options: [])

        for track in sequencer.tracks {
            track.destinationAudioUnit = sampler
            track.isLoopingEnabled = false
        }

        engine.prepare()
        try engine.start()
        sequencer.prepareToPlay()
        sequencer.currentPositionInSeconds = draft.trimStart
        try sequencer.start()
        guard sequencer.isPlaying else {
            throw AudioEngineError.previewPlaybackFailed
        }

        midiEngine = engine
        midiSampler = sampler
        midiSequencer = sequencer
    }

    private func configurePlaybackSession() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        appendPreviewDiagnostic("Audio session category: \(session.category.rawValue)")
        let routeOutputs = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ", ")
        appendPreviewDiagnostic("Audio session route: \(routeOutputs)")
        #endif
    }

    private func appendPreviewDiagnostic(_ message: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let entry = "[\(timestamp)] \(message)"
        print("[RingtoneMaker Preview] \(entry)")
        previewDiagnostics.insert(entry, at: 0)
        if previewDiagnostics.count > 16 {
            previewDiagnostics = Array(previewDiagnostics.prefix(16))
        }
    }

    private var systemSoundBankURL: URL? {
        let bundledSoundFonts = [
            ("MuseScore_General", "sf2"),
            ("FluidR3_GM", "sf2"),
            ("Marimba", "sf2")
        ]

        for (name, fileExtension) in bundledSoundFonts {
            if let url = Bundle.main.url(forResource: name, withExtension: fileExtension) {
                return url
            }
        }

        let path = "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls"
        return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
    }

    private var bundledMIDIIntroURL: URL? {
        Bundle.main.url(forResource: "iPhoneOpeningRingtone", withExtension: "mid")
    }
}

private struct VideoBackgroundFrameProvider {
    private struct Entry {
        let image: UIImage?
        let generator: AVAssetImageGenerator?
        let duration: Double
    }

    private let entries: [Entry]
    private let totalDuration: Double

    init(draft: RingtoneDraft, duration: Double) async {
        let media = draft.backgroundMedia.isEmpty
            ? draft.backgroundImageURL.map { [VisualBackgroundMedia(url: $0, kind: .image)] } ?? []
            : draft.backgroundMedia

        var resolvedEntries: [Entry] = []
        for item in media {
            switch item.kind {
            case .image:
                resolvedEntries.append(Entry(
                    image: UIImage(contentsOfFile: item.url.path),
                    generator: nil,
                    duration: max(duration / Double(max(media.count, 1)), 0.5)
                ))
            case .video:
                let asset = AVURLAsset(url: item.url)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.requestedTimeToleranceBefore = CMTime(seconds: 0.08, preferredTimescale: 600)
                generator.requestedTimeToleranceAfter = CMTime(seconds: 0.08, preferredTimescale: 600)
                let assetDuration = (try? await asset.load(.duration)) ?? .zero
                let seconds = max(assetDuration.seconds.isFinite ? assetDuration.seconds : 0, 0.5)
                resolvedEntries.append(Entry(image: nil, generator: generator, duration: seconds))
            }
        }
        entries = resolvedEntries
        totalDuration = max(duration, 0.5)
    }

    func image(at time: Double) async -> UIImage? {
        guard !entries.isEmpty else { return nil }

        let segmentDuration = totalDuration / Double(entries.count)
        let index = min(max(Int(time / max(segmentDuration, 0.1)), 0), entries.count - 1)
        let entry = entries[index]

        if let image = entry.image {
            return image
        }

        guard let generator = entry.generator else { return nil }
        let localTime = time - Double(index) * segmentDuration
        let videoTime = localTime.truncatingRemainder(dividingBy: max(entry.duration, 0.5))
        guard let cgImage = try? await generator.image(at: CMTime(seconds: videoTime, preferredTimescale: 600)).image else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

private struct MIDINoteSummary {
    let note: UInt8
    let startTime: Double
    let duration: Double
    let velocity: UInt8

    var endTime: Double {
        startTime + duration
    }

    var pitchClass: Int {
        Int(note) % 12
    }
}

private struct MIDIHarmonySegment {
    let startTime: Double
    let duration: Double
    let rootPitchClass: Int
    let rootNote: UInt8
    let bassNote: UInt8
    let chordNotes: [UInt8]
    let melodyAnchor: MIDINoteSummary?
    let energy: Double
}

private struct MIDIHarmonicPlan {
    let beatSeconds: Double
    let barSeconds: Double
    let segments: [MIDIHarmonySegment]

    init(notes: [MIDINoteSummary], duration: Double, style: MarimbaStyle) {
        let safeDuration = max(duration, 0.5)
        let beat = Self.estimatedBeatSeconds(from: notes, style: style)
        beatSeconds = beat
        barSeconds = beat * 4
        segments = Self.makeSegments(notes: notes, duration: safeDuration, barSeconds: beat * 4)
    }

    static func note(forPitchClass pitchClass: Int, preferredOctaveBase: Int, lowerBound: Int, upperBound: Int) -> UInt8 {
        var note = preferredOctaveBase + (pitchClass % 12 + 12) % 12
        while note < lowerBound {
            note += 12
        }
        while note > upperBound {
            note -= 12
        }
        return UInt8(min(max(note, lowerBound), upperBound))
    }

    private static func estimatedBeatSeconds(from notes: [MIDINoteSummary], style: MarimbaStyle) -> Double {
        let onsets = uniqueOnsets(from: notes)
        let diffs = zip(onsets, onsets.dropFirst())
            .map { $1 - $0 }
            .filter { $0 >= 0.08 && $0 <= 1.4 }
        let fallback: Double
        switch style {
        case .fast:
            fallback = 0.42
        case .chill:
            fallback = 0.62
        default:
            fallback = 0.50
        }

        guard var beat = median(diffs), beat.isFinite else {
            return fallback
        }

        while beat < 0.34 {
            beat *= 2
        }
        while beat > 0.82 {
            beat *= 0.5
        }
        return min(max(beat, 0.34), 0.82)
    }

    private static func uniqueOnsets(from notes: [MIDINoteSummary]) -> [Double] {
        var result: [Double] = []
        for note in notes.sorted(by: { $0.startTime < $1.startTime }) {
            let rounded = (note.startTime / 0.025).rounded() * 0.025
            if let last = result.last, abs(last - rounded) < 0.055 {
                continue
            }
            result.append(rounded)
        }
        return result
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }

    private static func makeSegments(notes: [MIDINoteSummary], duration: Double, barSeconds: Double) -> [MIDIHarmonySegment] {
        let segmentCount = max(1, Int(ceil(duration / max(barSeconds, 0.5))))
        return (0..<segmentCount).map { index in
            let start = Double(index) * barSeconds
            let end = min(start + barSeconds, duration)
            let segmentNotes = notes.filter { $0.endTime >= start && $0.startTime <= end }
            return makeSegment(start: start, end: end, notes: segmentNotes)
        }
    }

    private static func makeSegment(start: Double, end: Double, notes: [MIDINoteSummary]) -> MIDIHarmonySegment {
        let safeDuration = max(end - start, 0.2)
        let energy = normalizedEnergy(notes)
        let rootPitchClass = inferredRootPitchClass(notes)
        let rootNote = note(forPitchClass: rootPitchClass, preferredOctaveBase: 60, lowerBound: 48, upperBound: 72)
        let bassNote = note(forPitchClass: rootPitchClass, preferredOctaveBase: 36, lowerBound: 28, upperBound: 52)
        let chordPitchClasses = inferredChordPitchClasses(notes, rootPitchClass: rootPitchClass)
        let chordNotes = chordPitchClasses.map {
            note(forPitchClass: $0, preferredOctaveBase: 60, lowerBound: 48, upperBound: 84)
        }
        let melodyAnchor = notes
            .filter { $0.startTime >= start + safeDuration * 0.42 }
            .max { lhs, rhs in
                if lhs.note == rhs.note {
                    return lhs.velocity < rhs.velocity
                }
                return lhs.note < rhs.note
            } ?? notes.max { lhs, rhs in
                if lhs.note == rhs.note {
                    return lhs.velocity < rhs.velocity
                }
                return lhs.note < rhs.note
            }

        return MIDIHarmonySegment(
            startTime: start,
            duration: safeDuration,
            rootPitchClass: rootPitchClass,
            rootNote: rootNote,
            bassNote: bassNote,
            chordNotes: chordNotes,
            melodyAnchor: melodyAnchor,
            energy: energy
        )
    }

    private static func normalizedEnergy(_ notes: [MIDINoteSummary]) -> Double {
        guard !notes.isEmpty else { return 0.35 }
        let weighted = notes.reduce(0.0) { partial, note in
            partial + Double(note.velocity) / 127.0 * min(max(note.duration, 0.05), 1.0)
        }
        return min(max(weighted / Double(max(notes.count, 1)) * 2.4, 0.25), 1.0)
    }

    private static func inferredRootPitchClass(_ notes: [MIDINoteSummary]) -> Int {
        guard !notes.isEmpty else { return 0 }

        var weights = Array(repeating: 0.0, count: 12)
        for note in notes {
            let pitchClass = Int(note.note) % 12
            let bassBias = note.note < 60 ? 1.55 : 1.0
            let durationBias = min(max(note.duration, 0.08), 1.6)
            weights[pitchClass] += durationBias * bassBias
        }

        if let lowNote = notes.min(by: { $0.note < $1.note }), lowNote.note < 64 {
            weights[Int(lowNote.note) % 12] += 1.2
        }

        return weights.enumerated().max { lhs, rhs in
            lhs.element < rhs.element
        }?.offset ?? 0
    }

    private static func inferredChordPitchClasses(_ notes: [MIDINoteSummary], rootPitchClass: Int) -> [Int] {
        var pitchClassWeights = Array(repeating: 0.0, count: 12)
        for note in notes {
            let pitchClass = Int(note.note) % 12
            pitchClassWeights[pitchClass] += min(max(note.duration, 0.08), 1.4) * (Double(note.velocity) / 96.0)
        }

        let hasMinorThird = pitchClassWeights[(rootPitchClass + 3) % 12] > pitchClassWeights[(rootPitchClass + 4) % 12] * 0.75
        let third = (rootPitchClass + (hasMinorThird ? 3 : 4)) % 12
        let fifth = (rootPitchClass + 7) % 12
        let seventh = (rootPitchClass + 10) % 12
        var result = [rootPitchClass, third, fifth]

        if pitchClassWeights[seventh] > 0.65 {
            result.append(seventh)
        }

        let strongExtra = pitchClassWeights.enumerated()
            .filter { !result.contains($0.offset) && $0.element > 0.9 }
            .sorted { $0.element > $1.element }
            .prefix(1)
            .map(\.offset)
        result.append(contentsOf: strongExtra)
        return Array(result.prefix(4))
    }
}

private struct MIDIRemixLayer {
    let name: String
    let program: UInt8
    let channel: Int
    let events: [SheetMusicArrangement.NoteEvent]
}

extension RingtoneAudioEngine: AVAudioPlayerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        stopPlaybackProgress(reset: true)
        isPreviewingTrimSegment = false
        trimPlaybackStart = 0
        trimPlaybackDuration = 0
        isPreviewing = false
        statusMessage = tr("status.previewFinished")
    }
}

enum AudioEngineError: LocalizedError {
    case cannotCreateExporter
    case cannotCreatePCMBuffer
    case invalidImportedDuration
    case invalidAISheet(String)
    case incompatibleAudioFormats
    case manualRenderingFailed
    case midiAnalysisFailed(OSStatus)
    case missingSoundBank
    case mp3EncodingFailed(OSStatus)
    case previewPlaybackFailed
    case unsupportedSheetImage
    case unsupportedMP3Format
    case videoEncodingFailed
    case photoLibraryDenied

    var errorDescription: String? {
        let language = AppLanguage.resolve(UserDefaults.standard.string(forKey: "appLanguageCode") ?? AppLanguage.vietnamese.rawValue)
        switch self {
        case .cannotCreateExporter:
            return language.text("engine.cannotCreateExporter")
        case .cannotCreatePCMBuffer:
            return language.text("engine.cannotCreatePCMBuffer")
        case .invalidImportedDuration:
            return language.text("engine.invalidImportedDuration")
        case let .invalidAISheet(reason):
            return language.text("engine.invalidAISheet", reason)
        case .incompatibleAudioFormats:
            return language.text("engine.incompatibleAudioFormats")
        case .manualRenderingFailed:
            return language.text("engine.manualRenderingFailed")
        case let .midiAnalysisFailed(status):
            return language.text("engine.midiAnalysisFailed", "\(status)")
        case .missingSoundBank:
            return language.text("engine.missingSoundBank")
        case let .mp3EncodingFailed(status):
            return language.text("engine.mp3EncodingFailed", "\(status)")
        case .previewPlaybackFailed:
            return language.text("engine.previewPlaybackFailed")
        case .unsupportedSheetImage:
            return language.text("engine.unsupportedSheetImage")
        case .unsupportedMP3Format:
            return language.text("engine.unsupportedMP3Format")
        case .videoEncodingFailed:
            return language.text("engine.videoEncodingFailed")
        case .photoLibraryDenied:
            return language.text("engine.photoLibraryDenied")
        }
    }
}

private extension UIColor {
    convenience init?(hexString: String) {
        var value = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") {
            value.removeFirst()
        }
        guard value.count == 6, let number = Int(value, radix: 16) else {
            return nil
        }
        self.init(
            red: CGFloat((number >> 16) & 0xff) / 255,
            green: CGFloat((number >> 8) & 0xff) / 255,
            blue: CGFloat(number & 0xff) / 255,
            alpha: 1
        )
    }
}

private extension VisualizerColorPalette {
    var uiColors: [UIColor] {
        switch self {
        case .iconNeon:
            return [
                UIColor(red: 0.16, green: 0.90, blue: 1.00, alpha: 1),
                UIColor(red: 1.00, green: 0.03, blue: 0.50, alpha: 1),
                UIColor(red: 0.33, green: 0.05, blue: 0.90, alpha: 1),
                UIColor(red: 1.00, green: 0.30, blue: 0.26, alpha: 1)
            ]
        case .aurora:
            return [
                UIColor(red: 0.24, green: 1.00, blue: 0.74, alpha: 1),
                UIColor(red: 0.16, green: 0.90, blue: 1.00, alpha: 1),
                UIColor(red: 0.46, green: 0.42, blue: 1.00, alpha: 1),
                UIColor(red: 0.93, green: 0.36, blue: 1.00, alpha: 1)
            ]
        case .candy:
            return [
                UIColor(red: 1.00, green: 0.22, blue: 0.63, alpha: 1),
                UIColor(red: 1.00, green: 0.62, blue: 0.36, alpha: 1),
                UIColor(red: 1.00, green: 0.88, blue: 0.34, alpha: 1),
                UIColor(red: 0.42, green: 0.86, blue: 1.00, alpha: 1)
            ]
        case .ocean:
            return [
                UIColor(red: 0.10, green: 0.92, blue: 1.00, alpha: 1),
                UIColor(red: 0.10, green: 0.56, blue: 1.00, alpha: 1),
                UIColor(red: 0.08, green: 0.30, blue: 0.80, alpha: 1),
                UIColor(red: 0.78, green: 0.96, blue: 1.00, alpha: 1)
            ]
        case .sunset:
            return [
                UIColor(red: 1.00, green: 0.27, blue: 0.24, alpha: 1),
                UIColor(red: 1.00, green: 0.52, blue: 0.23, alpha: 1),
                UIColor(red: 1.00, green: 0.08, blue: 0.50, alpha: 1),
                UIColor(red: 0.48, green: 0.12, blue: 0.95, alpha: 1)
            ]
        case .monoGlow:
            return [
                UIColor.white,
                UIColor(red: 0.82, green: 0.88, blue: 1.00, alpha: 1),
                UIColor(red: 0.54, green: 0.70, blue: 1.00, alpha: 1),
                UIColor(red: 0.30, green: 0.42, blue: 0.72, alpha: 1)
            ]
        }
    }
}

private extension VideoOverlayTint {
    var backgroundUIColorPair: (UIColor, UIColor) {
        switch self {
        case .none:
            return (
                UIColor(red: 0.08, green: 0.04, blue: 0.18, alpha: 1),
                UIColor(red: 0.02, green: 0.01, blue: 0.05, alpha: 1)
            )
        case .softDark:
            return (
                UIColor(red: 0.08, green: 0.08, blue: 0.12, alpha: 1),
                UIColor(red: 0.01, green: 0.01, blue: 0.02, alpha: 1)
            )
        case .neonPink:
            return (
                UIColor(red: 0.26, green: 0.02, blue: 0.56, alpha: 1),
                UIColor(red: 0.78, green: 0.02, blue: 0.35, alpha: 1)
            )
        case .cyanBlue:
            return (
                UIColor(red: 0.02, green: 0.12, blue: 0.34, alpha: 1),
                UIColor(red: 0.02, green: 0.54, blue: 0.72, alpha: 1)
            )
        case .sunset:
            return (
                UIColor(red: 0.38, green: 0.04, blue: 0.25, alpha: 1),
                UIColor(red: 0.90, green: 0.20, blue: 0.18, alpha: 1)
            )
        case .deepViolet:
            return (
                UIColor(red: 0.17, green: 0.03, blue: 0.36, alpha: 1),
                UIColor(red: 0.03, green: 0.02, blue: 0.08, alpha: 1)
            )
        }
    }

    var overlayUIColorPair: (UIColor, UIColor) {
        switch self {
        case .none:
            return (.clear, .clear)
        case .softDark:
            return (
                UIColor.black.withAlphaComponent(0.20),
                UIColor.black.withAlphaComponent(0.62)
            )
        case .neonPink:
            return (
                UIColor(red: 0.33, green: 0.05, blue: 0.90, alpha: 0.34),
                UIColor(red: 1.00, green: 0.03, blue: 0.50, alpha: 0.42)
            )
        case .cyanBlue:
            return (
                UIColor(red: 0.02, green: 0.20, blue: 0.42, alpha: 0.34),
                UIColor(red: 0.16, green: 0.90, blue: 1.00, alpha: 0.26)
            )
        case .sunset:
            return (
                UIColor(red: 1.00, green: 0.30, blue: 0.26, alpha: 0.38),
                UIColor(red: 1.00, green: 0.03, blue: 0.50, alpha: 0.34)
            )
        case .deepViolet:
            return (
                UIColor(red: 0.17, green: 0.03, blue: 0.36, alpha: 0.42),
                UIColor(red: 0.025, green: 0.015, blue: 0.060, alpha: 0.68)
            )
        }
    }
}

private struct SynthNote {
    let note: UInt8
    let velocity: UInt8
    let startTime: Double
    let endTime: Double
}

private struct AISheetScore: Decodable {
    struct Note: Decodable {
        let pitch: String
        let startBeat: Double
        let durationBeats: Double
        let velocity: Int?
    }

    struct Chord: Decodable {
        let name: String
        let startBeat: Double?
        let durationBeats: Double?
    }

    let title: String?
    let tempo: Int?
    let timeSignature: String?
    let key: String?
    let notes: [Note]
    let chords: [Chord]
}

private struct SheetMusicNoteDetector {
    struct Result {
        let melodyNotes: [SheetMelodyNote]
        let diagnostics: [String]
    }

    private struct Staff {
        let lines: [Int]
        let spacing: Double

        var topLine: Double { Double(lines[0]) }
        var bottomLine: Double { Double(lines[4]) }
    }

    private struct Candidate {
        let x: Int
        let y: Int
        let width: Int
        let height: Int
        let pitch: UInt8
        let score: Int
        let staffIndex: Int
        let durationBeats: Double
        let isBeamed: Bool
        let isDotted: Bool
    }

    private struct MeasureSpan {
        let startX: Int
        let endX: Int
        let staffIndex: Int
        let globalIndex: Int

        var width: Int {
            max(endX - startX, 1)
        }

        func contains(x: Int) -> Bool {
            x >= startX && x <= endX
        }
    }

    private struct BinaryImage {
        let width: Int
        let height: Int
        let pixels: [Bool]
        let globalThreshold: Int
        let adaptiveWindowRadius: Int
        let blackPixelRatio: Double

        func isBlack(x: Int, y: Int) -> Bool {
            guard x >= 0, x < width, y >= 0, y < height else { return false }
            return pixels[y * width + x]
        }

        static func make(from url: URL) throws -> Self {
            guard let cgImage = UIImage(contentsOfFile: url.path)?.cgImage else {
                throw AudioEngineError.unsupportedSheetImage
            }

            let width = cgImage.width
            let height = cgImage.height
            let bytesPerPixel = 4
            let bytesPerRow = width * bytesPerPixel
            var data = [UInt8](repeating: 255, count: height * bytesPerRow)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let context = CGContext(
                data: &data,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                throw AudioEngineError.unsupportedSheetImage
            }

            context.interpolationQuality = .none
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

            var luminanceValues = [UInt8](repeating: 255, count: width * height)
            for y in 0..<height {
                for x in 0..<width {
                    let offset = y * bytesPerRow + x * bytesPerPixel
                    let red = Double(data[offset])
                    let green = Double(data[offset + 1])
                    let blue = Double(data[offset + 2])
                    let luminance = UInt8(min(max((red * 0.299 + green * 0.587 + blue * 0.114).rounded(), 0), 255))
                    luminanceValues[y * width + x] = luminance
                }
            }

            let globalThreshold = otsuThreshold(for: luminanceValues)
            let adaptiveWindowRadius = max(12, min(max(width, height) / 72, 42))
            let integral = integralImage(for: luminanceValues, width: width, height: height)
            var pixels = [Bool](repeating: false, count: width * height)
            var blackPixelCount = 0
            for y in 0..<height {
                for x in 0..<width {
                    let luminance = Int(luminanceValues[y * width + x])
                    let x1 = max(0, x - adaptiveWindowRadius)
                    let x2 = min(width - 1, x + adaptiveWindowRadius)
                    let y1 = max(0, y - adaptiveWindowRadius)
                    let y2 = min(height - 1, y + adaptiveWindowRadius)
                    let area = max((x2 - x1 + 1) * (y2 - y1 + 1), 1)
                    let localMean = Double(integralSum(integral, width: width, x1: x1, y1: y1, x2: x2, y2: y2)) / Double(area)
                    let contrastDelta = max(18.0, localMean * 0.13)
                    let adaptiveBlack = Double(luminance) < localMean - contrastDelta && luminance < globalThreshold + 35
                    let globalBlack = luminance < max(82, globalThreshold - 8)
                    let isBlack = (adaptiveBlack || globalBlack) && luminance < 245
                    pixels[y * width + x] = isBlack
                    if isBlack {
                        blackPixelCount += 1
                    }
                }
            }

            return Self(
                width: width,
                height: height,
                pixels: pixels,
                globalThreshold: globalThreshold,
                adaptiveWindowRadius: adaptiveWindowRadius,
                blackPixelRatio: Double(blackPixelCount) / Double(max(width * height, 1))
            )
        }

        private static func otsuThreshold(for luminanceValues: [UInt8]) -> Int {
            var histogram = [Int](repeating: 0, count: 256)
            for value in luminanceValues {
                histogram[Int(value)] += 1
            }

            let total = luminanceValues.count
            let totalWeightedSum = histogram.enumerated().reduce(0) { partial, item in
                partial + item.offset * item.element
            }
            var backgroundWeight = 0
            var backgroundSum = 0
            var bestVariance = -1.0
            var bestThreshold = 130

            for threshold in 0..<256 {
                backgroundWeight += histogram[threshold]
                guard backgroundWeight > 0 else { continue }
                let foregroundWeight = total - backgroundWeight
                guard foregroundWeight > 0 else { break }

                backgroundSum += threshold * histogram[threshold]
                let backgroundMean = Double(backgroundSum) / Double(backgroundWeight)
                let foregroundMean = Double(totalWeightedSum - backgroundSum) / Double(foregroundWeight)
                let variance = Double(backgroundWeight) * Double(foregroundWeight) * pow(backgroundMean - foregroundMean, 2)
                if variance > bestVariance {
                    bestVariance = variance
                    bestThreshold = threshold
                }
            }

            return min(max(bestThreshold, 95), 190)
        }

        private static func integralImage(for luminanceValues: [UInt8], width: Int, height: Int) -> [Int] {
            var integral = [Int](repeating: 0, count: (width + 1) * (height + 1))
            for y in 0..<height {
                var rowSum = 0
                for x in 0..<width {
                    rowSum += Int(luminanceValues[y * width + x])
                    integral[(y + 1) * (width + 1) + (x + 1)] = integral[y * (width + 1) + (x + 1)] + rowSum
                }
            }
            return integral
        }

        private static func integralSum(
            _ integral: [Int],
            width: Int,
            x1: Int,
            y1: Int,
            x2: Int,
            y2: Int
        ) -> Int {
            let stride = width + 1
            let ax = x1
            let ay = y1
            let bx = x2 + 1
            let by = y2 + 1
            return integral[by * stride + bx]
                - integral[ay * stride + bx]
                - integral[by * stride + ax]
                + integral[ay * stride + ax]
        }
    }

    static func detectNotes(in url: URL, style: MarimbaStyle) throws -> Result {
        let image = try BinaryImage.make(from: url)
        let staves = detectStaves(in: image)
        var diagnostics = [
            "Sheet detector image: \(image.width)x\(image.height)",
            "Sheet detector binarization: otsu=\(image.globalThreshold), radius=\(image.adaptiveWindowRadius), black=\(String(format: "%.3f", image.blackPixelRatio))",
            "Sheet detector staves: \(staves.count)"
        ]
        guard !staves.isEmpty else {
            return Result(melodyNotes: [], diagnostics: diagnostics)
        }

        var rawCandidates: [Candidate] = []
        var measureSpans: [MeasureSpan] = []
        for (staffIndex, staff) in staves.enumerated() {
            let staffCandidates = detectCandidates(in: image, staff: staff, staffIndex: staffIndex)
            let staffMeasures = detectMeasureSpans(in: image, staff: staff, staffIndex: staffIndex, globalOffset: measureSpans.count)
            diagnostics.append("Staff \(staffIndex + 1): lines=\(staff.lines), spacing=\(String(format: "%.1f", staff.spacing)), measures=\(staffMeasures.count), candidates=\(staffCandidates.count)")
            rawCandidates.append(contentsOf: staffCandidates)
            measureSpans.append(contentsOf: staffMeasures)
        }

        let selectedCandidates = suppressOverlappingCandidates(rawCandidates)
            .filter { candidate in
                guard let measure = measureSpans.first(where: { $0.staffIndex == candidate.staffIndex && $0.contains(x: candidate.x) }) else {
                    return true
                }
                let normalizedX = Double(candidate.x - measure.startX) / Double(measure.width)
                return normalizedX >= 0.04 && normalizedX <= 0.96
            }
            .sorted { lhs, rhs in
                if lhs.staffIndex == rhs.staffIndex {
                    return lhs.x < rhs.x
                }
                return lhs.staffIndex < rhs.staffIndex
            }

        diagnostics.append("Sheet detector raw candidates: \(rawCandidates.count)")
        diagnostics.append("Sheet detector selected notes: \(selectedCandidates.count)")
        guard selectedCandidates.count >= 4 else {
            return Result(melodyNotes: [], diagnostics: diagnostics)
        }

        let secondsPerBeat = secondsPerDetectedBeat(for: style)
        let velocity = velocity(for: style)

        var melodyNotes: [SheetMelodyNote] = []
        for candidate in selectedCandidates {
            let measure = measureSpans.first {
                $0.staffIndex == candidate.staffIndex && $0.contains(x: candidate.x)
            }
            let measureIndex = measure?.globalIndex ?? fallbackMeasureIndex(for: candidate, in: measureSpans)
            let measureStartX = measure?.startX ?? max(0, Int(Double(image.width) * 0.06))
            let measureWidth = measure?.width ?? max(1, Int(Double(image.width) * 0.22))
            let rawPosition = Double(candidate.x - measureStartX) / Double(measureWidth)
            let normalizedX = min(max(rawPosition, 0), 0.98)
            let beat = quantizedBeatPosition(normalizedX * 4)
            let startTime = (Double(measureIndex) * 4.0 + beat) * secondsPerBeat
            let duration = max(0.12, candidate.durationBeats * secondsPerBeat * 0.88)
            melodyNotes.append(SheetMelodyNote(
                startTime: startTime,
                duration: duration,
                pitch: candidate.pitch,
                velocity: velocity
            ))
        }
        melodyNotes.sort {
            if $0.startTime == $1.startTime {
                return $0.pitch > $1.pitch
            }
            return $0.startTime < $1.startTime
        }
        diagnostics.append("Sheet detector pitch sample: \(selectedCandidates.prefix(12).map { String($0.pitch) }.joined(separator: ", "))")
        diagnostics.append("Sheet detector rhythm sample: \(melodyNotes.prefix(8).map { String(format: "%.2f/%.2f", $0.startTime, $0.duration) }.joined(separator: ", "))")
        return Result(melodyNotes: melodyNotes, diagnostics: diagnostics)
    }

    private static func detectStaves(in image: BinaryImage) -> [Staff] {
        let left = max(0, Int(Double(image.width) * 0.03))
        let right = min(image.width, Int(Double(image.width) * 0.99))
        let scanWidth = right - left
        let threshold = Int(Double(scanWidth) * 0.28)
        var lineCenters: [Int] = []
        var groupStart: Int?
        var groupScores: [(y: Int, count: Int)] = []

        for y in 0..<image.height {
            var count = 0
            for x in left..<right where image.isBlack(x: x, y: y) {
                count += 1
            }

            if count >= threshold {
                if groupStart == nil {
                    groupStart = y
                    groupScores = []
                }
                groupScores.append((y, count))
            } else if let start = groupStart {
                let end = y - 1
                if end - start <= 5, let strongest = groupScores.max(by: { $0.count < $1.count }) {
                    lineCenters.append(strongest.y)
                }
                groupStart = nil
                groupScores = []
            }
        }

        var staves: [Staff] = []
        var index = 0
        while index + 4 < lineCenters.count {
            var bestLines: [Int] = []
            var bestScore = 0.0

            for endIndex in (index + 4)..<min(index + 8, lineCenters.count) {
                let lines = Array(lineCenters[index...endIndex])
                guard lines.count >= 5 else { continue }
                let candidateLines = chooseBestFiveStaffLines(from: lines)
                let gaps = zip(candidateLines.dropLast(), candidateLines.dropFirst()).map { Double($1 - $0) }
                let averageGap = gaps.reduce(0, +) / Double(gaps.count)
                let maxDeviation = gaps.map { abs($0 - averageGap) }.max() ?? .greatestFiniteMagnitude
                let score = averageGap - maxDeviation
                if score > bestScore {
                    bestScore = score
                    bestLines = candidateLines
                }
            }

            if bestLines.count == 5 {
                let gaps = zip(bestLines.dropLast(), bestLines.dropFirst()).map { Double($1 - $0) }
                let averageGap = gaps.reduce(0, +) / Double(gaps.count)
                let isEvenStaff = averageGap >= 6 && averageGap <= 42 && gaps.allSatisfy {
                    abs($0 - averageGap) <= max(3, averageGap * 0.45)
                }

                if isEvenStaff {
                    staves.append(Staff(lines: bestLines, spacing: averageGap))
                    index += bestLines.count
                } else {
                    index += 1
                }
            } else {
                index += 1
            }
        }

        return staves
    }

    private static func chooseBestFiveStaffLines(from lines: [Int]) -> [Int] {
        guard lines.count > 5 else { return Array(lines.prefix(5)) }
        var best = Array(lines.prefix(5))
        var bestDeviation = Double.greatestFiniteMagnitude

        for start in 0...(lines.count - 5) {
            let candidate = Array(lines[start..<(start + 5)])
            let gaps = zip(candidate.dropLast(), candidate.dropFirst()).map { Double($1 - $0) }
            let averageGap = gaps.reduce(0, +) / Double(gaps.count)
            let deviation = gaps.map { abs($0 - averageGap) }.reduce(0, +)
            if deviation < bestDeviation {
                bestDeviation = deviation
                best = candidate
            }
        }

        return best
    }

    private static func detectCandidates(in image: BinaryImage, staff: Staff, staffIndex: Int) -> [Candidate] {
        let minX = max(0, Int(Double(image.width) * 0.06))
        let maxX = min(image.width - 1, Int(Double(image.width) * 0.98))
        let minY = max(0, Int(staff.topLine - staff.spacing * 3.2))
        let maxY = min(image.height - 1, Int(staff.bottomLine + staff.spacing * 3.2))
        let minComponentSize = max(5, Int(staff.spacing * 0.35))
        let maxComponentWidth = max(10, Int(staff.spacing * 1.6))
        let maxComponentHeight = max(10, Int(staff.spacing * 1.6))
        var visited = Set<Int>()
        var candidates: [Candidate] = []

        for y in minY...maxY {
            for x in minX...maxX {
                let key = y * image.width + x
                guard !visited.contains(key), image.isBlack(x: x, y: y), !isStaffLineRow(y, staff: staff) else {
                    continue
                }

                let component = collectComponent(
                    in: image,
                    startX: x,
                    startY: y,
                    minX: minX,
                    maxX: maxX,
                    minY: minY,
                    maxY: maxY,
                    staff: staff,
                    visited: &visited
                )

                guard component.count >= minComponentSize else { continue }
                let bounds = componentBounds(component)
                let width = bounds.maxX - bounds.minX + 1
                let height = bounds.maxY - bounds.minY + 1
                guard width <= maxComponentWidth, height <= maxComponentHeight else { continue }
                guard width >= 2, height >= 2 else { continue }

                let centerX = Int((Double(bounds.minX + bounds.maxX) / 2).rounded())
                let centerY = Int((Double(bounds.minY + bounds.maxY) / 2).rounded())
                let fillRatio = Double(component.count) / max(Double(width * height), 1)
                guard looksLikeNoteHead(
                    component: component,
                    width: width,
                    height: height,
                    centerX: centerX,
                    centerY: centerY,
                    image: image,
                    bounds: bounds,
                    fillRatio: fillRatio,
                    staff: staff
                ) else {
                    continue
                }

                let pitch = midiPitch(forY: Double(centerY), staff: staff)
                let rhythm = rhythmFeatures(
                    in: image,
                    bounds: bounds,
                    centerX: centerX,
                    centerY: centerY,
                    fillRatio: fillRatio,
                    staff: staff
                )
                candidates.append(
                    Candidate(
                        x: centerX,
                        y: centerY,
                        width: width,
                        height: height,
                        pitch: pitch,
                        score: component.count + rhythm.scoreBonus,
                        staffIndex: staffIndex,
                        durationBeats: rhythm.durationBeats,
                        isBeamed: rhythm.isBeamed,
                        isDotted: rhythm.isDotted
                    )
                )
            }
        }

        return candidates
    }

    private static func looksLikeNoteHead(
        component: [(x: Int, y: Int)],
        width: Int,
        height: Int,
        centerX: Int,
        centerY: Int,
        image: BinaryImage,
        bounds: (minX: Int, maxX: Int, minY: Int, maxY: Int),
        fillRatio: Double,
        staff: Staff
    ) -> Bool {
        let spacing = staff.spacing
        let widthValue = Double(width)
        let heightValue = Double(height)
        let ratio = widthValue / heightValue
        let verticalPosition = (staff.bottomLine - Double(centerY)) / (spacing / 2)
        let distanceFromNoteGrid = abs(verticalPosition - verticalPosition.rounded())

        // The first detector pass removes staff lines. This pass keeps oval noteheads
        // and rejects stem/beam fragments, rests, lyrics, and chord text near the staff.
        guard widthValue >= spacing * 0.45, widthValue <= spacing * 1.55 else { return false }
        guard heightValue >= spacing * 0.32, heightValue <= spacing * 1.35 else { return false }
        guard ratio >= 0.72, ratio <= 2.15 else { return false }
        guard fillRatio >= 0.16, fillRatio <= 0.92 else { return false }
        guard distanceFromNoteGrid <= 0.36 else { return false }
        guard !looksLikeTextNoise(in: image, centerX: centerX, centerY: centerY, bounds: bounds, staff: staff) else {
            return false
        }

        return true
    }

    private static func looksLikeTextNoise(
        in image: BinaryImage,
        centerX: Int,
        centerY: Int,
        bounds: (minX: Int, maxX: Int, minY: Int, maxY: Int),
        staff: Staff
    ) -> Bool {
        let spacing = staff.spacing
        let isFarBelowStaff = Double(centerY) > staff.bottomLine + spacing * 2.15
        let isFarAboveStaff = Double(centerY) < staff.topLine - spacing * 2.2
        guard isFarBelowStaff || isFarAboveStaff else { return false }

        let nearbyBlack = blackPixelCount(
            in: image,
            xRange: max(0, bounds.minX - Int(spacing * 1.4))...min(image.width - 1, bounds.maxX + Int(spacing * 1.4)),
            yRange: max(0, bounds.minY - Int(spacing * 0.55))...min(image.height - 1, bounds.maxY + Int(spacing * 0.55))
        )
        return nearbyBlack > max(18, Int(spacing * spacing * 0.55))
    }

    private static func detectMeasureSpans(
        in image: BinaryImage,
        staff: Staff,
        staffIndex: Int,
        globalOffset: Int
    ) -> [MeasureSpan] {
        let left = max(0, Int(Double(image.width) * 0.06))
        let right = min(image.width - 1, Int(Double(image.width) * 0.98))
        let top = max(0, Int(staff.topLine - staff.spacing * 0.7))
        let bottom = min(image.height - 1, Int(staff.bottomLine + staff.spacing * 0.7))
        let minVerticalHits = max(5, Int(Double(bottom - top + 1) * 0.72))
        var barCenters: [Int] = []
        var group: [(x: Int, count: Int)] = []

        for x in left...right {
            var count = 0
            for y in top...bottom where image.isBlack(x: x, y: y) {
                count += 1
            }

            if count >= minVerticalHits {
                group.append((x, count))
            } else if !group.isEmpty {
                if let strongest = group.max(by: { $0.count < $1.count }) {
                    barCenters.append(strongest.x)
                }
                group = []
            }
        }
        if !group.isEmpty, let strongest = group.max(by: { $0.count < $1.count }) {
            barCenters.append(strongest.x)
        }

        let minMeasureWidth = max(Int(staff.spacing * 9.0), (right - left) / 9)
        var boundaries = ([left] + barCenters + [right])
            .sorted()
            .reduce(into: [Int]()) { result, x in
                if let last = result.last, abs(last - x) < minMeasureWidth {
                    return
                }
                result.append(x)
            }

        let maxMeasures = max(3, min(5, Int(round(Double(right - left) / Double(max(Int(staff.spacing * 18), 1))))))
        if boundaries.count < 3 || boundaries.count - 1 > maxMeasures {
            let estimatedMeasureWidth = max(Int(staff.spacing * 18), (right - left) / maxMeasures)
            boundaries = stride(from: left, through: right, by: estimatedMeasureWidth).map { $0 }
            if boundaries.last != right {
                boundaries.append(right)
            }
        }

        var spans: [MeasureSpan] = []
        for index in 0..<(boundaries.count - 1) {
            let start = boundaries[index]
            let end = boundaries[index + 1]
            guard end - start >= Int(staff.spacing * 4.0) else { continue }
            spans.append(
                MeasureSpan(
                    startX: start,
                    endX: end,
                    staffIndex: staffIndex,
                    globalIndex: globalOffset + spans.count
                )
            )
        }
        return spans
    }

    private static func rhythmFeatures(
        in image: BinaryImage,
        bounds: (minX: Int, maxX: Int, minY: Int, maxY: Int),
        centerX: Int,
        centerY: Int,
        fillRatio: Double,
        staff: Staff
    ) -> (durationBeats: Double, isBeamed: Bool, isDotted: Bool, scoreBonus: Int) {
        let spacing = staff.spacing
        let stemHeight = longestVerticalRun(
            in: image,
            xRange: max(0, bounds.minX - 2)...min(image.width - 1, bounds.maxX + 2),
            yRange: max(0, Int(Double(centerY) - spacing * 3.4))...min(image.height - 1, Int(Double(centerY) + spacing * 3.4))
        )
        let hasStem = Double(stemHeight) >= spacing * 1.55
        let beamRun = longestHorizontalRun(
            in: image,
            xRange: max(0, bounds.minX - Int(spacing * 0.4))...min(image.width - 1, bounds.maxX + Int(spacing * 3.2)),
            yRange: max(0, Int(Double(centerY) - spacing * 3.0))...min(image.height - 1, Int(Double(centerY) + spacing * 3.0)),
            staff: staff
        )
        let isBeamed = hasStem && Double(beamRun) >= spacing * 2.1
        let isDotted = hasRhythmDot(
            in: image,
            xRange: min(image.width - 1, bounds.maxX + 2)...min(image.width - 1, bounds.maxX + Int(spacing * 1.25)),
            yRange: max(0, bounds.minY - Int(spacing * 0.45))...min(image.height - 1, bounds.maxY + Int(spacing * 0.45))
        )

        var beats: Double
        if isBeamed {
            beats = 0.5
        } else if hasStem {
            beats = fillRatio < 0.30 ? 2.0 : 1.0
        } else {
            beats = fillRatio < 0.30 ? 4.0 : 2.0
        }
        if isDotted {
            beats *= 1.5
        }

        let bonus = (hasStem ? 8 : 0) + (isBeamed ? 5 : 0) + (isDotted ? 3 : 0)
        return (beats, isBeamed, isDotted, bonus)
    }

    private static func fallbackMeasureIndex(for candidate: Candidate, in measureSpans: [MeasureSpan]) -> Int {
        let previousStaffMeasures = measureSpans.filter { $0.staffIndex < candidate.staffIndex }.count
        let sameStaffMeasures = measureSpans.filter { $0.staffIndex == candidate.staffIndex }
        guard let first = sameStaffMeasures.first else { return previousStaffMeasures }
        let averageWidth = max(sameStaffMeasures.map(\.width).reduce(0, +) / max(sameStaffMeasures.count, 1), 1)
        return previousStaffMeasures + max(0, (candidate.x - first.startX) / averageWidth)
    }

    private static func quantizedBeatPosition(_ beat: Double) -> Double {
        let grid = 0.5
        return min(max((beat / grid).rounded() * grid, 0), 3.5)
    }

    private static func longestVerticalRun(
        in image: BinaryImage,
        xRange: ClosedRange<Int>,
        yRange: ClosedRange<Int>
    ) -> Int {
        var best = 0
        for x in xRange {
            var run = 0
            for y in yRange {
                if image.isBlack(x: x, y: y) {
                    run += 1
                    best = max(best, run)
                } else {
                    run = 0
                }
            }
        }
        return best
    }

    private static func longestHorizontalRun(
        in image: BinaryImage,
        xRange: ClosedRange<Int>,
        yRange: ClosedRange<Int>,
        staff: Staff
    ) -> Int {
        var best = 0
        for y in yRange {
            guard !isStaffLineRow(y, staff: staff) else { continue }
            var run = 0
            for x in xRange {
                if image.isBlack(x: x, y: y) {
                    run += 1
                    best = max(best, run)
                } else {
                    run = 0
                }
            }
        }
        return best
    }

    private static func hasRhythmDot(
        in image: BinaryImage,
        xRange: ClosedRange<Int>,
        yRange: ClosedRange<Int>
    ) -> Bool {
        guard xRange.lowerBound <= xRange.upperBound, yRange.lowerBound <= yRange.upperBound else { return false }
        let count = blackPixelCount(in: image, xRange: xRange, yRange: yRange)
        return count >= 2 && count <= 18
    }

    private static func blackPixelCount(
        in image: BinaryImage,
        xRange: ClosedRange<Int>,
        yRange: ClosedRange<Int>
    ) -> Int {
        guard xRange.lowerBound <= xRange.upperBound, yRange.lowerBound <= yRange.upperBound else { return 0 }
        var count = 0
        for y in yRange {
            for x in xRange where image.isBlack(x: x, y: y) {
                count += 1
            }
        }
        return count
    }

    private static func collectComponent(
        in image: BinaryImage,
        startX: Int,
        startY: Int,
        minX: Int,
        maxX: Int,
        minY: Int,
        maxY: Int,
        staff: Staff,
        visited: inout Set<Int>
    ) -> [(x: Int, y: Int)] {
        var queue = [(x: startX, y: startY)]
        var points: [(x: Int, y: Int)] = []
        visited.insert(startY * image.width + startX)

        while let point = queue.popLast() {
            points.append(point)

            for ny in (point.y - 1)...(point.y + 1) {
                for nx in (point.x - 1)...(point.x + 1) {
                    guard nx >= minX, nx <= maxX, ny >= minY, ny <= maxY else { continue }
                    let key = ny * image.width + nx
                    guard !visited.contains(key), image.isBlack(x: nx, y: ny), !isStaffLineRow(ny, staff: staff) else {
                        continue
                    }
                    visited.insert(key)
                    queue.append((nx, ny))
                }
            }
        }

        return points
    }

    private static func componentBounds(_ component: [(x: Int, y: Int)]) -> (minX: Int, maxX: Int, minY: Int, maxY: Int) {
        let xs = component.map(\.x)
        let ys = component.map(\.y)
        return (
            minX: xs.min() ?? 0,
            maxX: xs.max() ?? 0,
            minY: ys.min() ?? 0,
            maxY: ys.max() ?? 0
        )
    }

    private static func suppressOverlappingCandidates(_ candidates: [Candidate]) -> [Candidate] {
        let sortedCandidates = candidates.sorted {
            if $0.staffIndex == $1.staffIndex {
                return $0.score > $1.score
            }
            return $0.staffIndex < $1.staffIndex
        }
        var selected: [Candidate] = []

        for candidate in sortedCandidates {
            let overlaps = selected.contains { existing in
                existing.staffIndex == candidate.staffIndex &&
                abs(existing.x - candidate.x) <= max(existing.width, candidate.width, 8) &&
                abs(existing.y - candidate.y) <= max(existing.height, candidate.height, 8)
            }
            if !overlaps {
                selected.append(candidate)
            }
        }

        return selected
    }

    private static func isStaffLineRow(_ y: Int, staff: Staff) -> Bool {
        staff.lines.contains { abs($0 - y) <= 1 }
    }

    private static func midiPitch(forY y: Double, staff: Staff) -> UInt8 {
        let halfStep = staff.spacing / 2
        let diatonicStepFromE4 = Int(((staff.bottomLine - y) / halfStep).rounded())
        let absoluteDiatonicIndex = 4 * 7 + 2 + diatonicStepFromE4
        let octave = Int(floor(Double(absoluteDiatonicIndex) / 7.0))
        let degree = ((absoluteDiatonicIndex % 7) + 7) % 7
        let semitoneByDegree = [0, 2, 4, 5, 7, 9, 11]
        let pitch = 12 * (octave + 1) + semitoneByDegree[degree]
        return UInt8(min(max(pitch, 48), 96))
    }

    private static func secondsPerDetectedBeat(for style: MarimbaStyle) -> Double {
        switch style {
        case .organic:
            return 0.46
        case .classic:
            return 0.44
        case .cute:
            return 0.36
        case .chill:
            return 0.58
        case .fast:
            return 0.30
        }
    }

    private static func velocity(for style: MarimbaStyle) -> UInt8 {
        switch style {
        case .organic:
            return 88
        case .classic:
            return 88
        case .cute:
            return 96
        case .chill:
            return 74
        case .fast:
            return 100
        }
    }
}

struct SheetMelodyNote: Equatable {
    let startTime: Double
    let duration: Double
    let pitch: UInt8
    let velocity: UInt8
}

struct SheetMusicArrangement: Equatable {
    struct NoteEvent {
        let time: Double
        let note: UInt8
        let velocity: UInt8
        let isOn: Bool
        var channel: UInt8 = 0
    }

    let chordNames: [String]
    let style: MarimbaStyle
    let melodyNotes: [SheetMelodyNote]

    var secondsPerChord: Double {
        switch style {
        case .organic:
            return 1.4
        case .classic:
            return 1.4
        case .cute:
            return 1.1
        case .chill:
            return 1.8
        case .fast:
            return 0.85
        }
    }

    var noteStep: Double {
        switch style {
        case .organic:
            return 0.35
        case .classic:
            return 0.35
        case .cute:
            return 0.275
        case .chill:
            return 0.45
        case .fast:
            return 0.2125
        }
    }

    var noteLength: Double {
        switch style {
        case .organic:
            return 0.24
        case .classic:
            return 0.24
        case .cute:
            return 0.18
        case .chill:
            return 0.32
        case .fast:
            return 0.14
        }
    }

    var velocity: UInt8 {
        switch style {
        case .organic:
            return 84
        case .classic:
            return 84
        case .cute:
            return 92
        case .chill:
            return 70
        case .fast:
            return 96
        }
    }

    var outputVolume: Float {
        switch style {
        case .organic:
            return 0.9
        case .chill:
            return 0.72
        default:
            return 0.9
        }
    }

    var duration: Double {
        if let lastMelodyNote = melodyNotes.last {
            return max(30, lastMelodyNote.startTime + lastMelodyNote.duration)
        }
        return max(30, Double(chordNames.count) * secondsPerChord)
    }

    var hasDetectedMelody: Bool {
        !melodyNotes.isEmpty
    }

    init(chordNames: [String], style: MarimbaStyle, melodyNotes: [SheetMelodyNote] = []) {
        let resolvedChordNames = chordNames.isEmpty
            ? ["G", "B7/F#", "Em", "Em/D", "C", "Bsus4", "B7", "Em"]
            : chordNames
        self.chordNames = resolvedChordNames
        self.style = style
        self.melodyNotes = Self.cleanMelodyLine(melodyNotes, chordNames: resolvedChordNames, style: style)
    }

    static func extractChordNames(from recognizedText: [String]) -> [String] {
        let chordPattern = #"\b[A-G](?:#|b)?(?:m|maj|min|dim|aug|sus)?(?:2|4|5|6|7|9|11|13)?(?:/[A-G](?:#|b)?)?\b"#
        let regex = try? NSRegularExpression(pattern: chordPattern)
        var chords: [String] = []

        for line in recognizedText {
            let tokens = line
                .split { $0.isWhitespace }
                .map(String.init)
            let chordTokens = tokens.compactMap { token -> String? in
                let normalized = normalizeChord(token.trimmingCharacters(in: .punctuationCharacters))
                guard isLikelyChordToken(normalized) else { return nil }
                return normalized
            }
            guard chordTokens.count >= 2 || (tokens.count <= 3 && chordTokens.count == tokens.count && !chordTokens.isEmpty) else {
                continue
            }

            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            regex?.enumerateMatches(in: line, range: range) { match, _, _ in
                guard let matchRange = match?.range, let swiftRange = Range(matchRange, in: line) else {
                    return
                }

            let chord = normalizeChord(String(line[swiftRange]))
            chords.append(chord)
        }
    }

        return chords
    }

    private static func isLikelyChordToken(_ token: String) -> Bool {
        guard let root = token.first, "ABCDEFG".contains(root) else { return false }
        guard token.count <= 12 else { return false }
        let allowedCharacters = CharacterSet(charactersIn: "ABCDEFGabcdefg#bmMajinodus0123456789/")
        return token.unicodeScalars.allSatisfy { allowedCharacters.contains($0) }
    }

    func noteEvents(startTime: Double, duration: Double) -> [NoteEvent] {
        if hasDetectedMelody {
            return melodyNoteEvents(startTime: startTime, duration: duration)
        }

        let endTime = startTime + duration
        var sourceTime = floor(startTime / noteStep) * noteStep
        var events: [NoteEvent] = []

        while sourceTime < endTime + noteLength {
            let relativeTime = max(sourceTime - startTime, 0)
            let chordIndex = Int(floor(sourceTime / secondsPerChord)) % chordNames.count
            let notes = midiNotes(for: chordNames[chordIndex])
            let noteIndex = Int(floor(sourceTime / noteStep)) % notes.count
            let octaveOffset: UInt8 = noteIndex == notes.count - 1 ? 12 : 0
            let note = min(notes[noteIndex] + octaveOffset, 96)

            events.append(NoteEvent(time: relativeTime, note: note, velocity: velocity, isOn: true))
            events.append(NoteEvent(time: relativeTime + noteLength, note: note, velocity: 0, isOn: false))
            sourceTime += noteStep
        }

        return events.sorted { $0.time < $1.time }
    }

    func remixEvents(startTime: Double, duration: Double) -> [NoteEvent] {
        let endTime = startTime + duration
        var events: [NoteEvent] = []

        for chordIndex in 0..<chordNames.count {
            let sourceStart = Double(chordIndex) * secondsPerChord
            let sourceEnd = sourceStart + secondsPerChord
            guard sourceEnd >= startTime, sourceStart <= endTime else { continue }

            let relativeStart = max(sourceStart - startTime, 0)
            let chordNotes = midiNotes(for: chordNames[chordIndex])
            guard let root = chordNotes.first else { continue }

            let bassNote = root > 24 ? root - 24 : root
            let bassLength = min(secondsPerChord * 0.82, duration - relativeStart)
            if bassLength > 0 {
                events.append(NoteEvent(time: relativeStart, note: bassNote, velocity: remixBassVelocity, isOn: true, channel: 1))
                events.append(NoteEvent(time: relativeStart + bassLength, note: bassNote, velocity: 0, isOn: false, channel: 1))
            }

            if chordIndex.isMultiple(of: 2) {
                let padLength = min(secondsPerChord * 1.8, duration - relativeStart)
                for padNote in chordNotes.prefix(3) {
                    let mellowPadNote = min(max(padNote + 12, 48), 84)
                    events.append(NoteEvent(time: relativeStart, note: mellowPadNote, velocity: remixPadVelocity, isOn: true, channel: 2))
                    events.append(NoteEvent(time: relativeStart + padLength, note: mellowPadNote, velocity: 0, isOn: false, channel: 2))
                }
            }

            if style != .chill {
                let sparkleOffset = secondsPerChord * 0.58
                let sparkleStart = relativeStart + sparkleOffset
                if sparkleStart < duration {
                    let sparkleNote = min((chordNotes.last ?? root) + 12, 96)
                    events.append(NoteEvent(time: sparkleStart, note: sparkleNote, velocity: remixSparkleVelocity, isOn: true, channel: 3))
                    events.append(NoteEvent(time: sparkleStart + 0.16, note: sparkleNote, velocity: 0, isOn: false, channel: 3))
                }
            }
        }

        return events.sorted { lhs, rhs in
            if lhs.time == rhs.time {
                return lhs.isOn && !rhs.isOn
            }
            return lhs.time < rhs.time
        }
    }

    private var remixBassVelocity: UInt8 {
        switch style {
        case .organic:
            return 45
        case .classic:
            return 45
        case .cute:
            return 38
        case .chill:
            return 34
        case .fast:
            return 52
        }
    }

    private var remixPadVelocity: UInt8 {
        switch style {
        case .organic:
            return 26
        case .classic:
            return 26
        case .cute:
            return 22
        case .chill:
            return 34
        case .fast:
            return 18
        }
    }

    private var remixSparkleVelocity: UInt8 {
        switch style {
        case .organic:
            return 34
        case .classic:
            return 34
        case .cute:
            return 48
        case .chill:
            return 24
        case .fast:
            return 42
        }
    }

    private func melodyNoteEvents(startTime: Double, duration: Double) -> [NoteEvent] {
        let sourceDuration = max((melodyNotes.last?.startTime ?? 0) + (melodyNotes.last?.duration ?? 0), 0.1)
        let endTime = startTime + duration
        var loopStart = floor(startTime / sourceDuration) * sourceDuration
        var events: [NoteEvent] = []

        while loopStart < endTime {
            for melodyNote in melodyNotes {
                let absoluteStart = loopStart + melodyNote.startTime
                let absoluteEnd = absoluteStart + melodyNote.duration
                guard absoluteEnd >= startTime, absoluteStart <= endTime else {
                    continue
                }

                let relativeStart = max(absoluteStart - startTime, 0)
                let relativeEnd = min(absoluteEnd - startTime, duration)
                events.append(NoteEvent(time: relativeStart, note: melodyNote.pitch, velocity: melodyNote.velocity, isOn: true))
                events.append(NoteEvent(time: relativeEnd, note: melodyNote.pitch, velocity: 0, isOn: false))
            }
            loopStart += sourceDuration
        }

        return events.sorted { lhs, rhs in
            if lhs.time == rhs.time {
                return lhs.isOn && !rhs.isOn
            }
            return lhs.time < rhs.time
        }
    }

    private static func normalizeChord(_ chord: String) -> String {
        chord
            .replacingOccurrences(of: "♯", with: "#")
            .replacingOccurrences(of: "♭", with: "b")
            .replacingOccurrences(of: " ", with: "")
    }

    private static func cleanMelodyLine(_ notes: [SheetMelodyNote], chordNames: [String], style: MarimbaStyle) -> [SheetMelodyNote] {
        guard !notes.isEmpty else { return [] }

        let grouped = groupByOnset(notes.sorted { $0.startTime < $1.startTime })
        var cleaned: [SheetMelodyNote] = []
        var previousPitch: UInt8?
        let keyAccidentals = inferredKeyAccidentals(from: chordNames)

        for group in grouped {
            guard var selected = group.max(by: { lhs, rhs in
                if lhs.velocity == rhs.velocity {
                    return lhs.pitch < rhs.pitch
                }
                return lhs.velocity < rhs.velocity
            }) else {
                continue
            }

            if let last = cleaned.last,
               abs(last.startTime - selected.startTime) < 0.08,
               abs(Int(last.pitch) - Int(selected.pitch)) <= 1 {
                continue
            }

            selected = applyKeySignature(to: selected, accidentals: keyAccidentals)
            if let previousPitch {
                selected = smoothOctaveLeap(selected, previousPitch: previousPitch)
            }

            previousPitch = selected.pitch
            cleaned.append(selected)
        }

        let densityLimited = limitMelodyDensity(cleaned)
        let rebased = rebaseMelodyStart(densityLimited)
        let pulseAligned = applyIntroPulseStyle(to: rebased, style: style)
        return capMelodyDurations(pulseAligned)
    }

    private static func inferredKeyAccidentals(from chordNames: [String]) -> Int {
        guard let firstChord = chordNames.first else { return 0 }
        let normalized = normalizeChord(firstChord)
        let root = chordRootName(from: normalized)
        let isMinor = normalized.dropFirst(root.count).hasPrefix("m") || normalized.contains("min")

        if isMinor {
            return minorKeyAccidentalCount[root] ?? 0
        }
        return majorKeyAccidentalCount[root] ?? 0
    }

    private static func chordRootName(from chordName: String) -> String {
        guard let first = chordName.first else { return "C" }
        var root = String(first)
        let rest = chordName.dropFirst()
        if let accidental = rest.first, accidental == "#" || accidental == "b" {
            root.append(accidental)
        }
        return root
    }

    private static var majorKeyAccidentalCount: [String: Int] {
        [
            "C": 0, "G": 1, "D": 2, "A": 3, "E": 4, "B": 5, "F#": 6, "C#": 7,
            "F": -1, "Bb": -2, "Eb": -3, "Ab": -4, "Db": -5, "Gb": -6, "Cb": -7
        ]
    }

    private static var minorKeyAccidentalCount: [String: Int] {
        [
            "A": 0, "E": 1, "B": 2, "F#": 3, "C#": 4, "G#": 5, "D#": 6, "A#": 7,
            "D": -1, "G": -2, "C": -3, "F": -4, "Bb": -5, "Eb": -6, "Ab": -7
        ]
    }

    private static func applyKeySignature(to note: SheetMelodyNote, accidentals: Int) -> SheetMelodyNote {
        guard accidentals != 0 else { return note }

        let sharpNaturalPitchClasses = [5, 0, 7, 2, 9, 4, 11]
        let flatNaturalPitchClasses = [11, 4, 9, 2, 7, 0, 5]
        let pitch = Int(note.pitch)
        let pitchClass = pitch % 12
        let adjustedPitch: Int

        if accidentals > 0, sharpNaturalPitchClasses.prefix(accidentals).contains(pitchClass) {
            adjustedPitch = pitch + 1
        } else if accidentals < 0, flatNaturalPitchClasses.prefix(abs(accidentals)).contains(pitchClass) {
            adjustedPitch = pitch - 1
        } else {
            adjustedPitch = pitch
        }

        guard adjustedPitch != pitch, adjustedPitch >= 48, adjustedPitch <= 96 else { return note }
        return SheetMelodyNote(
            startTime: note.startTime,
            duration: note.duration,
            pitch: UInt8(adjustedPitch),
            velocity: note.velocity
        )
    }

    private static func groupByOnset(_ notes: [SheetMelodyNote]) -> [[SheetMelodyNote]] {
        var groups: [[SheetMelodyNote]] = []
        for note in notes {
            if let first = groups.last?.first, abs(note.startTime - first.startTime) <= 0.07 {
                groups[groups.count - 1].append(note)
            } else {
                groups.append([note])
            }
        }
        return groups
    }

    private static func smoothOctaveLeap(_ note: SheetMelodyNote, previousPitch: UInt8) -> SheetMelodyNote {
        let previous = Int(previousPitch)
        var pitch = Int(note.pitch)

        while pitch - previous > 12, pitch - 12 >= 48 {
            pitch -= 12
        }
        while previous - pitch > 12, pitch + 12 <= 96 {
            pitch += 12
        }

        guard pitch != Int(note.pitch) else { return note }
        return SheetMelodyNote(
            startTime: note.startTime,
            duration: note.duration,
            pitch: UInt8(pitch),
            velocity: note.velocity
        )
    }

    private static func limitMelodyDensity(_ notes: [SheetMelodyNote]) -> [SheetMelodyNote] {
        guard notes.count > 2 else { return notes }

        var limited: [SheetMelodyNote] = []
        for note in notes {
            guard let last = limited.last else {
                limited.append(note)
                continue
            }

            let gap = note.startTime - last.startTime
            let pitchInterval = abs(Int(note.pitch) - Int(last.pitch))
            if gap < 0.14 {
                continue
            }
            if gap < 0.22, pitchInterval > 5 {
                continue
            }
            if gap < 0.24, pitchInterval == 0 {
                continue
            }

            limited.append(note)
        }

        return limited
    }

    private static func applyIntroPulseStyle(to notes: [SheetMelodyNote], style: MarimbaStyle) -> [SheetMelodyNote] {
        guard !notes.isEmpty else { return [] }

        let grid = iphoneIntroGridSeconds
        let articulation = iphoneIntroArticulation(for: style)
        var aligned: [SheetMelodyNote] = []

        for note in notes {
            let quantizedStart = (note.startTime / grid).rounded() * grid
            let duration = min(max(note.duration, grid * 0.52), grid * articulation)
            let velocity = iphoneIntroVelocity(for: note, style: style)
            let styledNote = SheetMelodyNote(
                startTime: max(quantizedStart, 0),
                duration: duration,
                pitch: note.pitch,
                velocity: velocity
            )

            if let last = aligned.last, abs(last.startTime - styledNote.startTime) < 0.02 {
                if styledNote.pitch > last.pitch {
                    aligned[aligned.count - 1] = styledNote
                }
                continue
            }
            aligned.append(styledNote)
        }

        return rebaseMelodyStart(limitMelodyDensity(aligned.sorted {
            if $0.startTime == $1.startTime {
                return $0.pitch > $1.pitch
            }
            return $0.startTime < $1.startTime
        }))
    }

    private static var iphoneIntroGridSeconds: Double {
        60.0 / 136.0 / 2.0
    }

    private static func iphoneIntroArticulation(for style: MarimbaStyle) -> Double {
        switch style {
        case .chill:
            return 1.28
        case .cute, .fast:
            return 0.72
        case .organic, .classic:
            return 0.92
        }
    }

    private static func iphoneIntroVelocity(for note: SheetMelodyNote, style: MarimbaStyle) -> UInt8 {
        let base: Int
        switch style {
        case .organic:
            base = 66
        case .classic:
            base = 68
        case .cute:
            base = 72
        case .chill:
            base = 58
        case .fast:
            base = 76
        }

        let downbeatBoost = Int((note.startTime / max(iphoneIntroGridSeconds * 4, 0.001)).rounded()) % 2 == 0 ? 4 : 0
        return UInt8(min(max(base + downbeatBoost, 42), 92))
    }

    private static func rebaseMelodyStart(_ notes: [SheetMelodyNote]) -> [SheetMelodyNote] {
        guard let firstStart = notes.first?.startTime, firstStart > 0 else { return notes }
        return notes.map {
            SheetMelodyNote(
                startTime: max($0.startTime - firstStart, 0),
                duration: $0.duration,
                pitch: $0.pitch,
                velocity: $0.velocity
            )
        }
    }

    private static func capMelodyDurations(_ notes: [SheetMelodyNote]) -> [SheetMelodyNote] {
        guard notes.count > 1 else { return notes }

        var capped: [SheetMelodyNote] = []
        for index in notes.indices {
            let note = notes[index]
            let nextStart = notes.indices.contains(index + 1) ? notes[index + 1].startTime : nil
            let maxDuration: Double
            if let nextStart, nextStart > note.startTime {
                maxDuration = max(0.1, (nextStart - note.startTime) * 0.92)
            } else {
                maxDuration = note.duration
            }

            capped.append(SheetMelodyNote(
                startTime: note.startTime,
                duration: min(note.duration, maxDuration),
                pitch: note.pitch,
                velocity: note.velocity
            ))
        }

        return capped
    }

    private func midiNotes(for chordName: String) -> [UInt8] {
        let normalized = SheetMusicArrangement.normalizeChord(chordName)
        let root = rootPitchClass(from: normalized)
        let rootNote = UInt8(60 + root)
        let intervals: [UInt8]

        if normalized.contains("dim") {
            intervals = [0, 3, 6, 10]
        } else if normalized.contains("aug") {
            intervals = [0, 4, 8]
        } else if normalized.contains("sus") {
            intervals = [0, 5, 7, 12]
        } else if normalized.dropFirst().hasPrefix("m") {
            intervals = normalized.contains("7") ? [0, 3, 7, 10] : [0, 3, 7, 12]
        } else {
            intervals = normalized.contains("7") ? [0, 4, 7, 10] : [0, 4, 7, 12]
        }

        return intervals.map { min(rootNote + $0, 96) }
    }

    private func rootPitchClass(from chordName: String) -> Int {
        guard let root = chordName.first else { return 0 }
        let base: Int
        switch root {
        case "C":
            base = 0
        case "D":
            base = 2
        case "E":
            base = 4
        case "F":
            base = 5
        case "G":
            base = 7
        case "A":
            base = 9
        case "B":
            base = 11
        default:
            base = 0
        }

        if chordName.dropFirst().first == "#" {
            return (base + 1) % 12
        }
        if chordName.dropFirst().first == "b" {
            return (base + 11) % 12
        }
        return base
    }
}
