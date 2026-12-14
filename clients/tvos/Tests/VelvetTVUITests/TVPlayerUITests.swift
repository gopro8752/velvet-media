import XCTest

@MainActor
final class TVPlayerUITests: XCTestCase {
    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["VELVET_UI_FIXTURE"] = "http://127.0.0.1:18886"
    }

    func testHandoffReceivesExactStreamAndAcknowledgesAfterSeeking() async throws {
        app.launchEnvironment["VELVET_HANDOFF_FIXTURE"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["home.heroDetails"].waitForExistence(timeout: 20))

        // A synthetic phone requests a 37s resume. Ordinary fixture discovery
        // returns /media.mp4, so a successful /stream/<id> read proves identity.
        let base = try XCTUnwrap(app.launchEnvironment["VELVET_UI_FIXTURE"])
        let id = UUID().uuidString
        var request = URLRequest(url: URL(string: base + "/fixture/handoff")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["id": id, "positionMs": 37_000])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (body, _) = try await URLSession.shared.data(for: request)
        let queued = try JSONSerialization.jsonObject(with: body) as? [String: Bool]
        XCTAssertEqual(queued?["queued"], true)

        let status = URLRequest(url: URL(string: base + "/handoff/v2/status?id=" + id)!,
                                cachePolicy: .reloadIgnoringLocalCacheData)
        let deadline = ContinuousClock.now.advanced(by: .seconds(25))
        while ContinuousClock.now < deadline {
            let (data, _) = try await URLSession.shared.data(for: status)
            let response = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(response["id"] as? String, id)
            let state = response["state"] as? String
            if state == "started" {
                XCTAssertEqual(response["exactRead"] as? Bool, true)
                remote.press(.playPause)
                let timeline = app.buttons["Playback position"]
                XCTAssertTrue(timeline.waitForExistence(timeout: 5))
                let position = try XCTUnwrap(timeline.value as? String)
                XCTAssertTrue(position.range(of: #"^0:(3[5-9]|4[0-9]|5[0-5])$"#, options: .regularExpression) != nil,
                              "Expected playback near the transferred 0:37, got \(position).")
                remote.press(.menu)
                XCTAssertTrue(app.buttons["home.heroDetails"].waitForExistence(timeout: 10))
                return
            }
            XCTAssertTrue(state == "pending" || state == "claimed", "Unexpected handoff outcome \(state ?? "unknown").")
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTFail("Apple TV never acknowledged the exact-stream handoff.")
    }

    func testRemotePlaybackControlsSourcesAndTracksThenReturnToBrowsing() throws {
        app.launchArguments = ["-VelvetDeepLink", "velvet://play/movie/999001"]
        app.launch()
        let play = app.buttons["player.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 20), "Native VOD should begin from the fixture backend.")
        remote.press(.playPause)
        XCTAssertTrue(wait { play.label == "Play" }, "Hardware Play/Pause must pause playback and reveal controls.")
        try select(app.buttons["player.rewind"])
        try select(app.buttons["player.forward"])
        try select(app.buttons["player.streams"])
        XCTAssertTrue(app.staticTexts["Choose a stream"].waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(app.buttons["player.options"].waitForExistence(timeout: 5))
        try select(app.buttons["player.options"])
        XCTAssertTrue(app.staticTexts["Playback options"].waitForExistence(timeout: 5))
        let audio = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Audio")).firstMatch
        try select(audio)
        XCTAssertTrue(app.staticTexts["Audio"].waitForExistence(timeout: 5))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Remote audio selection"
        attachment.lifetime = .keepAlways
        add(attachment)
        remote.press(.menu)
        XCTAssertTrue(app.staticTexts["Playback options"].waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(app.buttons["player.play"].waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(app.buttons["home.heroDetails"].waitForExistence(timeout: 10))
    }

    private func select(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 10), file: file, line: line)
        for _ in 0..<30 {
            if element.hasFocus { remote.press(.select); return }
            let current = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
            guard current.exists else { remote.press(.down); continue }
            let dx = element.frame.midX - current.frame.midX
            let dy = element.frame.midY - current.frame.midY
            if abs(dy) > max(40, current.frame.height * 0.7) { remote.press(dy > 0 ? .down : .up) }
            else if abs(dx) > 15 { remote.press(dx > 0 ? .right : .left) }
            else { remote.press(.down) }
        }
        XCTFail("Remote could not reach \(element.identifier)", file: file, line: line)
        throw NSError(domain: "TVPlayerFocus", code: 1)
    }

    private func wait(_ condition: @escaping () -> Bool) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)], timeout: 5) == .completed
    }
}
