//
//  SnapshotHelper.swift
//  RingtoneMakerUITests
//

import XCTest

extension XCTestCase {
    func setupSnapshot(_ app: XCUIApplication) {
        app.launchEnvironment["FASTLANE_SNAPSHOT"] = "YES"
        app.launchEnvironment["UITEST_SNAPSHOTS"] = "YES"
    }

    func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Snapshot: \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
