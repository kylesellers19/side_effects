import XCTest

/// Walks through the app with made-up music and saves a picture of every screen.
@MainActor
final class ScreenTests: XCTestCase {
    private var app: XCUIApplication!
    private var look = "light"

    override func setUp() async throws { continueAfterFailure = false }

    override func tearDown() async throws {
        if let run = testRun, !run.hasSucceeded { picture("99-failure") }
    }

    private func launch(_ arguments: [String] = ["-reset", "-demo"]) {
        app = XCUIApplication()
        app.launchArguments = arguments
        if look == "large" {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        // Dark mode is switched on for the whole simulator by the workflow.
        app.launch()
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "\(look)-\(name)"
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func tab(_ name: String) { app.tabBars.buttons[name].firstMatch.tap() }

    private func openFromLibrary(_ name: String) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssert(app.navigationBars[name].waitForExistence(timeout: 5))
    }

    private func back() { app.navigationBars.buttons.element(boundBy: 0).tap() }

    private func waitForDemo() {
        tab("Inbox")
        // At the largest text size the finished import is below the first screen.
        let checking = app.staticTexts["Check These Songs"]
        for _ in 0..<12 where !checking.waitForExistence(timeout: 8) { app.swipeUp(velocity: .slow) }
        XCTAssert(checking.exists)
    }

    private func tour() {
        launch(["-reset"])
        XCTAssert(app.staticTexts["No music here yet"].waitForExistence(timeout: 20))
        picture("01-welcome")

        launch()
        waitForDemo()
        picture("02-inbox")
        tab("Library")
        XCTAssert(app.staticTexts["Recently Added"].waitForExistence(timeout: 10))
        picture("03-library")

        openFromLibrary("Songs")
        picture("04-songs")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Low Tide' OR label BEGINSWITH 'Après'")).firstMatch.tap()
        XCTAssert(app.buttons["miniPlayer"].waitForExistence(timeout: 5))
        picture("05-songs-playing")
        back()

        openFromLibrary("Albums")
        picture("06-albums")
        // At the largest text size this album starts underneath the mini player.
        if look == "large" { app.swipeUp() }
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Kitchen Tapes'")).firstMatch.tap()
        XCTAssert(app.buttons["Shuffle"].waitForExistence(timeout: 5))
        picture("07-album")
        back()
        back()
        openFromLibrary("Artists")
        picture("08-artists")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mara Ellison'")).firstMatch.tap()
        picture("09-artist")
        back()
        back()
        openFromLibrary("Favorites")
        picture("10-favorites")
        back()
        openFromLibrary("Playlists")
        picture("11-playlists")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sunday Morning'")).firstMatch.tap()
        picture("12-playlist")

        app.buttons["miniPlayer"].tap()
        XCTAssert(app.sliders["Position"].waitForExistence(timeout: 5))
        picture("13-now-playing")
        let upNext = app.buttons["Up Next"]
        for _ in 0..<4 where !upNext.isHittable { app.swipeUp() }
        upNext.tap()
        XCTAssert(app.navigationBars["Up Next"].waitForExistence(timeout: 5))
        picture("14-up-next")
        app.buttons["Done"].tap()
        // Scroll back up first at large text sizes, then pull the player down by its top edge.
        if look == "large" { for _ in 0..<3 { app.swipeDown(velocity: .fast) } }
        for _ in 0..<3 where app.sliders["Position"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            _ = app.sliders["Position"].waitForNonExistence(timeout: 3)
        }
        XCTAssert(app.sliders["Position"].waitForNonExistence(timeout: 5))

        tab("Search")
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("seraphine")
        // Typed without the accents. The songs come first, so they are on screen at every text size.
        XCTAssert(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Après'")).firstMatch.waitForExistence(timeout: 5))
        picture("15-search")
    }

    func testTourLight() { tour() }

    func testTourDark() {
        look = "dark"
        tour()
    }

    func testTourLargestText() {
        look = "large"
        tour()
    }

    /// The things that were broken on the Mac, plus the main paths, by touch.
    func testMainActions() {
        launch()
        waitForDemo()

        // Check a suggestion and add the song.
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'First Take'")).firstMatch.tap()
        XCTAssertEqual(app.textFields["Artist"].value as? String, "Demo Artist")
        picture("20-check-details")
        app.buttons["Add"].tap()
        XCTAssert(app.buttons.matching(NSPredicate(format: "label CONTAINS 'First Take'")).firstMatch.waitForNonExistence(timeout: 5))

        tab("Library")
        openFromLibrary("Albums")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Paper Lanterns'")).firstMatch.tap()

        // Playing the first song of an album lines up the rest of it.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Low Tide'")).firstMatch.tap()
        let salt = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Salt and Rope'")).firstMatch
        salt.swipeRight()
        let playNext = app.buttons["Play Next"].firstMatch
        if playNext.waitForExistence(timeout: 2) { playNext.tap() }
        app.buttons["miniPlayer"].tap()
        XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 5), "The song isn't playing")

        app.buttons["Remove Favorite"].firstMatch.tap()
        XCTAssert(app.buttons["Favorite"].waitForExistence(timeout: 3))
        app.buttons["Favorite"].firstMatch.tap()
        XCTAssert(app.buttons["Remove Favorite"].waitForExistence(timeout: 3))

        app.buttons["Up Next"].tap()
        XCTAssert(app.staticTexts["Queued by You"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["Then from Paper Lanterns"].exists)
        picture("21-up-next-queued")
        let window = app.buttons["upNext-Every Window"]
        window.tap()
        app.buttons["Done"].tap()
        XCTAssert(app.staticTexts["Every Window, The Quiet Harbor"].waitForExistence(timeout: 5) || app.staticTexts["Every Window"].exists)
        picture("22-after-jump")

        app.buttons["Close Player"].tap()
        XCTAssert(app.sliders["Position"].waitForNonExistence(timeout: 5))

        // Quit and reopen: same song, paused.
        app.terminate()
        launch([])
        XCTAssert(app.buttons["miniPlayer"].waitForExistence(timeout: 20))
        XCTAssert(app.buttons["miniPlayer"].label.contains("Every Window"))
        XCTAssert(app.buttons["Play"].exists)
        picture("23-reopened")

        // Song menu and removal.
        openFromLibrary("Songs")
        app.buttons["More for Burnt Toast"].tap()
        XCTAssert(app.buttons["Add to Playlist…"].waitForExistence(timeout: 3))
        picture("24-song-menu")
        app.buttons["Edit Details…"].tap()
        XCTAssert(app.navigationBars["Edit Details"].waitForExistence(timeout: 5))
        picture("25-edit-details")
        app.buttons["Cancel"].tap()
        app.buttons["More for Burnt Toast"].tap()
        app.buttons["Remove from iPhone…"].tap()
        XCTAssert(app.alerts.firstMatch.waitForExistence(timeout: 3))
        picture("26-remove")
        app.alerts.buttons["Remove from iPhone"].tap()
        XCTAssert(app.buttons["More for Burnt Toast"].waitForNonExistence(timeout: 5))
    }
}
