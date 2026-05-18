//
//  RingtoneMakerSnapshotUITests.swift
//  RingtoneMakerUITests
//

import XCTest

@MainActor
final class RingtoneMakerSnapshotUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false

        let localeCode = snapshotLanguageCode()
        app.launchArguments = [
            "-snapshotDemo",
            "-appLanguageCode", appLanguageCode(for: localeCode),
            "-AppleLanguages", "(\(localeCode))",
            "-AppleLocale", localeCode
        ]
        setupSnapshot(app)
        app.launch()

        let mainPreviewButton = app.buttons["mainPreviewPlayButton"]
        if !mainPreviewButton.waitForExistence(timeout: 8) {
            XCTFail("Main preview should be visible before taking screenshots.\n\(app.debugDescription)")
        }
    }

    func testAppStoreScreenshotFlow() throws {
        snapshot("01_Main_Preview")

        openWorkflowSheet(buttonIdentifier: "workflowCustomizeButton", sheetIdentifier: "customizeEditorSheet")
        snapshot("02_Customize_Visualizer")
        closeEditorSheet()

        openWorkflowSheet(buttonIdentifier: "workflowTrimButton", sheetIdentifier: "trimEditorSheet")
        snapshot("03_Trim_Waveform")
        closeEditorSheet()

        openWorkflowSheet(buttonIdentifier: "workflowExportButton", sheetIdentifier: "exportEditorSheet")
        snapshot("04_Export")
        closeEditorSheet()

        tapElement(app.buttons["settingsButton"])
        XCTAssertTrue(app.buttons["settingsDoneButton"].waitForExistence(timeout: 4))
        snapshot("05_Settings")
    }

    private func openWorkflowSheet(buttonIdentifier: String, sheetIdentifier: String) {
        tapElement(app.buttons[buttonIdentifier])
        XCTAssertTrue(
            app.buttons["editorDoneButton"].waitForExistence(timeout: 4),
            "\(sheetIdentifier) should appear after tapping \(buttonIdentifier)."
        )
    }

    private func closeEditorSheet() {
        tapElement(app.buttons["editorDoneButton"])
        XCTAssertTrue(app.buttons["mainPreviewPlayButton"].waitForExistence(timeout: 4))
    }

    private func tapElement(_ element: XCUIElement) {
        if !element.waitForExistence(timeout: 1) || !element.isHittable {
            scrollUntilHittable(element)
        }

        XCTAssertTrue(element.waitForExistence(timeout: 4))
        XCTAssertTrue(element.isHittable)
        element.tap()
    }

    private func scrollUntilHittable(_ element: XCUIElement, maxSwipes: Int = 6) {
        for _ in 0..<maxSwipes where !element.isHittable {
            app.swipeUp()
        }
    }

    private func snapshotLanguageCode() -> String {
        let environment = ProcessInfo.processInfo.environment
        if let fastlaneLanguage = environment["FASTLANE_LANGUAGE"], !fastlaneLanguage.isEmpty {
            return fastlaneLanguage
        }

        if let snapshotLanguage = environment["SNAPSHOT_LANGUAGE"], !snapshotLanguage.isEmpty {
            return snapshotLanguage
        }

        return "en-US"
    }

    private func appLanguageCode(for localeCode: String) -> String {
        switch localeCode {
        case "en-US": return "en"
        case "es-ES": return "es"
        case "ar-SA": return "ar"
        case "fr-FR": return "fr"
        case "de-DE": return "de"
        case "pt-BR": return "pt"
        default:
            return localeCode
        }
    }
}
