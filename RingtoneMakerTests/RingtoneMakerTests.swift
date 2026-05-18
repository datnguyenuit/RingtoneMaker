//
//  RingtoneMakerTests.swift
//  RingtoneMakerTests
//
//  Created by Nguyễn Thành Đạt on 25/4/26.
//

import Foundation
import Testing
@testable import RingtoneMaker

struct RingtoneMakerTests {

    @MainActor
    @Test func exportFileNameReflectsStyleAndFormat() async throws {
        let draft = RingtoneDraft(
            fileName: "summer_theme.mid",
            inputType: .midi,
            trimDuration: 22,
            style: .cute,
            exportFormat: .m4r
        )

        #expect(draft.exportFileName == "summer_theme_cute.m4r")
    }

    @MainActor
    @Test func exportRequiresTrimInsideRingtoneWindow() async throws {
        let validDraft = RingtoneDraft(trimDuration: 15)
        let invalidDraft = RingtoneDraft(trimDuration: 31)

        #expect(!validDraft.canExport)
        #expect(!invalidDraft.canExport)
    }

    @MainActor
    @Test func detectsInputTypeFromFileExtension() async throws {
        #expect(InputType.detect(from: URL(fileURLWithPath: "/tmp/demo.mid")) == .midi)
        #expect(InputType.detect(from: URL(fileURLWithPath: "/tmp/demo.wav")) == .audio)
        #expect(InputType.detect(from: URL(fileURLWithPath: "/tmp/score.pdf")) == .sheet)
    }

    @MainActor
    @Test func exportAvailableForImportedAudioAndMIDI() async throws {
        let audioDraft = RingtoneDraft(
            fileName: "hook.wav",
            importedFileURL: URL(fileURLWithPath: "/tmp/hook.wav"),
            inputType: .audio,
            trimStart: 4,
            trimDuration: 18,
            style: .classic,
            exportFormat: .m4r
        )
        let midiDraft = RingtoneDraft(
            fileName: "hook.mid",
            importedFileURL: URL(fileURLWithPath: "/tmp/hook.mid"),
            inputType: .midi,
            trimStart: 2,
            trimDuration: 18,
            style: .chill,
            exportFormat: .m4r
        )

        #expect(audioDraft.supportsPreview)
        #expect(audioDraft.supportsExport)
        #expect(audioDraft.canExport)
        #expect(audioDraft.trimEnd == 22)
        #expect(midiDraft.supportsPreview)
        #expect(midiDraft.supportsExport)
        #expect(midiDraft.canExport)
    }

    @MainActor
    @Test func mp3SelectionStaysDisabledUntilEncoderExists() async throws {
        let draft = RingtoneDraft(
            fileName: "hook.mid",
            importedFileURL: URL(fileURLWithPath: "/tmp/hook.mid"),
            inputType: .midi,
            trimStart: 2,
            trimDuration: 18,
            style: .cute,
            exportFormat: .mp3
        )

        #expect(draft.supportsExport)
        #expect(draft.supportsSelectedExportFormat)
        #expect(draft.canExport)
        #expect(draft.exportSupportMessage(language: .english).contains("MP3"))
    }

    @MainActor
    @Test func alignTrimWindowKeepsSelectedRangeInsideAudioLength() async throws {
        var draft = RingtoneDraft(
            fileName: "hook.wav",
            importedFileURL: URL(fileURLWithPath: "/tmp/hook.wav"),
            inputType: .audio,
            trimStart: 20,
            trimDuration: 30,
            style: .classic,
            exportFormat: .m4r,
            isSaved: false,
            isShared: false,
            importedDuration: 36
        )

        draft.alignTrimWindow()

        #expect(draft.trimDuration == 30)
        #expect(draft.trimStart == 6)
        #expect(draft.selectedRangeIsValid)
    }

    @MainActor
    @Test func invalidImportedDurationDoesNotExposeTrimStartSliderRange() async throws {
        var draft = RingtoneDraft(
            fileName: "bad.wav",
            importedFileURL: URL(fileURLWithPath: "/tmp/bad.wav"),
            inputType: .audio,
            trimStart: 0,
            trimDuration: 22,
            style: .classic,
            exportFormat: .m4r,
            isSaved: false,
            isShared: false,
            importedDuration: .nan
        )

        draft.alignTrimWindow()

        #expect(draft.sanitizedImportedDuration == nil)
        #expect(draft.maxTrimStart == 0)
        #expect(!draft.hasAdjustableTrimStart)
    }

    @MainActor
    @Test func sheetChordExtractionKeepsSlashAndSuspendedChords() async throws {
        let chords = SheetMusicArrangement.extractChordNames(from: [
            "G B7/F# Em Em/D",
            "C Bsus4 B7 Em",
            "uoc gi anh o day gio nay"
        ])

        #expect(chords == ["G", "B7/F#", "Em", "Em/D", "C", "Bsus4", "B7", "Em"])
    }

}
