import XCTest

final class AppSnapshotUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-snapshotDemo",
            "-appLanguageCode",
            appLanguageCode(for: Locale.current.identifier)
        ]
    }

    func testAppStoreScreenshotFlow() throws {
        app.launch()
        attachSnapshot(named: "01_Main")

        // Navigate to each key marketing screen and attach:
        // attachSnapshot(named: "02_Settings")
    }

    private func attachSnapshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Snapshot: \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func appLanguageCode(for localeCode: String) -> String {
        switch localeCode {
        case "en-US":
            return "en"
        case "es-ES":
            return "es"
        case "ar-SA":
            return "ar"
        case "fr-FR":
            return "fr"
        case "de-DE":
            return "de"
        case "pt-BR":
            return "pt"
        default:
            return localeCode
        }
    }
}
