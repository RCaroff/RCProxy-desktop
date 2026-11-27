import XCTest
import RCProxyCore
@testable import RCProxyDesktop

@MainActor
final class DeviceSessionTests: XCTestCase {

    private func makeSession() -> DeviceSession {
        DeviceSession(id: "device", name: "Living Room", appName: "Demo", systemName: "tvOS", model: "Apple TV")
    }

    private func makeItem(_ index: Int, status: Int = 200) -> RequestItem {
        RequestItem(
            id: "request-\(index)",
            date: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)),
            fullURL: "https://example.com/items/\(index)",
            method: "GET",
            statusCode: status
        )
    }

    func testNewRequestsAreAppendedInOrder() {
        let session = makeSession()
        for index in 0..<5 {
            session.upsert(makeItem(index), limit: 100)
        }

        XCTAssertEqual(session.requests.map(\.id), (0..<5).map { "request-\($0)" })
        XCTAssertEqual(session.record(withID: "request-3")?.path, "/items/3")
        XCTAssertNil(session.record(withID: "unknown"))
        XCTAssertNil(session.record(withID: nil))
    }

    func testKnownRequestIsReplacedInPlace() {
        let session = makeSession()
        session.upsert(makeItem(1, status: 0), limit: 100)
        session.upsert(makeItem(2, status: 0), limit: 100)

        session.upsert(makeItem(1, status: 404), limit: 100)

        XCTAssertEqual(session.requests.map(\.id), ["request-1", "request-2"])
        XCTAssertEqual(session.record(withID: "request-1")?.statusCode, 404)
        XCTAssertEqual(session.record(withID: "request-2")?.statusCode, 0)
    }

    func testRequestsArrivingOutOfOrderAreSortedByDate() {
        let session = makeSession()
        for index in [5, 2, 9, 1, 7] {
            session.upsert(makeItem(index), limit: 100)
        }

        XCTAssertEqual(session.requests.map(\.id), [1, 2, 5, 7, 9].map { "request-\($0)" })
        // The index must follow the moves.
        for index in [1, 2, 5, 7, 9] {
            XCTAssertEqual(session.record(withID: "request-\(index)")?.id, "request-\(index)")
        }
    }

    func testOldestRequestsAreForgottenBeyondTheLimit() {
        let session = makeSession()
        for index in 0..<25 {
            session.upsert(makeItem(index), limit: 10)
        }

        XCTAssertEqual(session.requests.count, 10)
        XCTAssertEqual(session.requests.first?.id, "request-15")
        XCTAssertEqual(session.requests.last?.id, "request-24")
        XCTAssertNil(session.record(withID: "request-3"))
        XCTAssertEqual(session.record(withID: "request-20")?.id, "request-20")

        // Updating a kept request still works after the trim.
        session.upsert(makeItem(20, status: 500), limit: 10)
        XCTAssertEqual(session.record(withID: "request-20")?.statusCode, 500)
        XCTAssertEqual(session.requests.count, 10)
    }

    func testErrorCountIgnoresPendingRequests() {
        let session = makeSession()
        session.upsert(makeItem(1, status: 200), limit: 100)
        session.upsert(makeItem(2, status: 404), limit: 100)
        session.upsert(makeItem(3, status: 0), limit: 100)
        var failed = makeItem(4, status: 0)
        failed.errorDescription = "The request timed out."
        session.upsert(failed, limit: 100)

        XCTAssertEqual(session.errorCount, 2)
    }

    func testClear() {
        let session = makeSession()
        session.upsert(makeItem(1), limit: 100)
        session.clear()

        XCTAssertTrue(session.requests.isEmpty)
        XCTAssertNil(session.record(withID: "request-1"))
        session.upsert(makeItem(2), limit: 100)
        XCTAssertEqual(session.record(withID: "request-2")?.id, "request-2")
    }

    func testSymbolAndTitles() {
        let tv = makeSession()
        XCTAssertEqual(tv.symbolName, "appletv")
        XCTAssertEqual(tv.title, "Living Room")
        XCTAssertEqual(tv.subtitle, "Demo · tvOS")

        let phone = DeviceSession(id: "p", name: "", appName: "Demo", systemName: "iOS", model: "iPhone")
        XCTAssertEqual(phone.symbolName, "iphone")
        XCTAssertEqual(phone.title, "Demo")

        tv.info = DemoData.device
        XCTAssertEqual(tv.subtitle, "Demo · tvOS 18.2")
    }
}
