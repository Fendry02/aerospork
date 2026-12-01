@testable import AppBundle
import ApplicationServices
import Common
import XCTest

/// Locking the screen used to lose every window for good: a refresh between the shield going up and
/// macOS saying the screen is locked collected them all, and then none could be registered again.
@MainActor
final class LockScreenTest: XCTestCase {
    override func setUp() async throws {
        setUpWorkspacesForTests()
        WindowLossDiagnostics.resetForTests()
    }

    override func tearDown() async throws { WindowLossDiagnostics.resetForTests() }

    // MARK: - Registering a window again

    /// Runs `addAxNotification` against an observer that gives `answers` to its adds, in order.
    private func add(answering answers: [AXError]) -> (isAdded: Bool, adds: Int, removes: Int, errors: [AXError]) {
        var adds = 0
        var removes = 0
        var errors: [AXError] = []
        let isAdded = addAxNotification(
            add: {
                defer { adds += 1 }
                return answers[adds]
            },
            remove: {
                removes += 1
                return .success
            },
            onError: { errors.append($0) },
        )
        return (isAdded, adds, removes, errors)
    }

    func testAnOrdinarySubscriptionIsAddedOnce() {
        let result = add(answering: [.success])
        XCTAssertTrue(result.isAdded)
        assertEquals(result.adds, 1)
        assertEquals(result.removes, 0)
        assertEquals(result.errors, [])
    }

    func testARegistrationLeftBehindIsReplaced() {
        let result = add(answering: [.notificationAlreadyRegistered, .success])
        XCTAssertTrue(result.isAdded, "a live window is refused on every refresh because of a registration left behind")
        assertEquals(result.removes, 1)
        assertEquals(result.errors, [.notificationAlreadyRegistered])
    }

    func testARegistrationThatCannotBeReplacedIsKept() {
        let result = add(answering: [.notificationAlreadyRegistered, .notificationAlreadyRegistered])
        XCTAssertTrue(result.isAdded)
        assertEquals(result.adds, 2)
    }

    func testAnyOtherErrorIsStillAFailure() {
        for error in [AXError.cannotComplete, .invalidUIElement, .illegalArgument, .notificationUnsupported] {
            let result = add(answering: [error])
            XCTAssertFalse(result.isAdded, "\(error.rawValue)")
            assertEquals(result.adds, 1)
            assertEquals(result.removes, 0)
            assertEquals(result.errors, [error])
        }
        let afterRemoving = add(answering: [.notificationAlreadyRegistered, .invalidUIElement])
        XCTAssertFalse(afterRemoving.isAdded)
        assertEquals(afterRemoving.errors, [.notificationAlreadyRegistered, .invalidUIElement])
    }

    // MARK: - The record of why a window does not come back

    func testASubscribeErrorIsRecordedOnceAndOnlyForALostWindow() {
        let root = Workspace.get(byName: "a").rootTilingContainer
        let a = TestWindow.new(id: 9201, parent: root)
        let b = TestWindow.new(id: 9202, parent: root)
        WindowLossDiagnostics.noteSubscribeError(9201, .cannotComplete)
        assertEquals(WindowLossDiagnostics.subscribeErrors, [:])

        WindowLossDiagnostics.noteCollected([a, b], listedByApp: [:], frontmostBundleId: nil)
        WindowLossDiagnostics.noteSubscribeError(9201, .cannotComplete)
        WindowLossDiagnostics.noteSubscribeError(9201, .cannotComplete)
        WindowLossDiagnostics.noteSubscribeError(9203, .cannotComplete)
        assertEquals(WindowLossDiagnostics.subscribeErrors, [9201: [AXError.cannotComplete.rawValue]])
    }

    // MARK: - Wiring (needs a real app behind a real lock screen, so pinned in the source)

    /// Read first, the state can be out of date by the time the app answers.
    func testAWindowIsOnlyCollectedIfTheShieldIsDownAfterTheRead() throws {
        let body = try sourceBody("private func refreshAndGetAliveWindowIds", in: "Sources/AppBundle/tree/MacApp.swift", length: 2600)
        let read = try XCTUnwrap(body.range(of: "isDestroyed()"))
        let shield = try XCTUnwrap(
            body.range(of: "return !destroyed || LockScreen.isShowing"),
            "a refresh while the screen is being locked collects every window again",
        )
        XCTAssertLessThan(read.lowerBound, shield.lowerBound)
    }

    func testTheLockScreenDoesNotTakeWindowsOutOfFullscreenOrMinimized() throws {
        let body = try sourceBody("override func macosNativeState()", in: "Sources/AppBundle/tree/MacWindow.swift", length: 700)
        let read = try XCTUnwrap(body.range(of: "try await macApp.macosNativeState(windowId)"))
        let shield = try XCTUnwrap(body.range(of: "state != recorded && LockScreen.isShowing ? recorded : state"))
        XCTAssertLessThan(read.lowerBound, shield.lowerBound)
    }
}
