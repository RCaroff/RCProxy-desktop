import XCTest
import RCProxyCore
@testable import RCProxyDesktop

@MainActor
final class RequestRecordTests: XCTestCase {

    private func makeRecord(
        _ url: String,
        method: String = "GET",
        status: Int = 200,
        duration: TimeInterval? = nil,
        body: Data? = nil,
        error: String? = nil
    ) -> RequestRecord {
        RequestRecord(RequestItem(
            fullURL: url, method: method, responseBodyData: body, statusCode: status,
            duration: duration, errorDescription: error
        ))
    }

    func testURLParts() {
        let record = makeRecord("https://api.example.com:8443/v1/users/42?page=2&q=a%20b")

        XCTAssertEqual(record.host, "api.example.com")
        XCTAssertEqual(record.path, "/v1/users/42")
        XCTAssertEqual(record.query, "page=2&q=a%20b")
        XCTAssertEqual(record.pathAndQuery, "/v1/users/42?page=2&q=a%20b")
        XCTAssertEqual(record.exportName, "v1-users-42")

        let root = makeRecord("https://example.com")
        XCTAssertEqual(root.path, "/")
        XCTAssertEqual(root.pathAndQuery, "/")
        XCTAssertEqual(root.exportName, "example.com")

        let empty = makeRecord("")
        XCTAssertEqual(empty.host, "")
        XCTAssertEqual(empty.exportName, "request")
    }

    func testStates() {
        XCTAssertEqual(makeRecord("https://e.com", status: 204).state, .success)
        XCTAssertEqual(makeRecord("https://e.com", status: 302).state, .redirect)
        XCTAssertEqual(makeRecord("https://e.com", status: 404).state, .httpError)
        XCTAssertEqual(makeRecord("https://e.com", status: 0).state, .pending)
        XCTAssertEqual(makeRecord("https://e.com", status: 0, error: "Offline").state, .failed)

        XCTAssertEqual(makeRecord("https://e.com", status: 0).statusText, "…")
        XCTAssertEqual(makeRecord("https://e.com", status: 0, error: "Offline").statusText, "ERR")
        XCTAssertEqual(makeRecord("https://e.com", status: 418).statusText, "418")
    }

    func testDurationAndSizeTexts() {
        XCTAssertEqual(makeRecord("https://e.com", duration: 0.1234).durationText, "123 ms")
        XCTAssertEqual(makeRecord("https://e.com", duration: 2.5).durationText, "2.50 s")
        XCTAssertEqual(makeRecord("https://e.com").durationText, "")

        XCTAssertEqual(makeRecord("https://e.com").sizeText, "")
        XCTAssertEqual(makeRecord("https://e.com", body: Data(count: 548)).sizeText, "548 B")
        XCTAssertEqual(makeRecord("https://e.com", body: Data(count: 12_345)).sizeText, "12.3 KB")
        XCTAssertEqual(makeRecord("https://e.com", body: Data(count: 2_500_000)).sizeText, "2.5 MB")
    }

    func testBodyContent() throws {
        guard case .empty = BodyContent.decode(nil, contentType: nil) else { return XCTFail("nil is empty") }
        guard case .empty = BodyContent.decode(Data(), contentType: "application/json") else { return XCTFail("no byte is empty") }

        guard case .json(let nodes, let text) = BodyContent.decode(Data(#"{"a":[1,2]}"#.utf8), contentType: "text/plain") else {
            return XCTFail("JSON is recognized whatever the content type")
        }
        XCTAssertEqual(nodes.count, 3)
        XCTAssertEqual(text, "{\n  \"a\": [\n    1,\n    2\n  ]\n}")

        guard case .text(let html) = BodyContent.decode(Data("<html></html>".utf8), contentType: "application/json") else {
            return XCTFail("Not JSON, but still text")
        }
        XCTAssertEqual(html, "<html></html>")

        guard case .binary(let byteCount) = BodyContent.decode(Data([0xFF, 0xFE, 0x00, 0x80]), contentType: nil) else {
            return XCTFail("Not text")
        }
        XCTAssertEqual(byteCount, 4)
    }

    func testHeaderLookupIgnoresCase() {
        let headers = ["content-type": "application/json", "X-Other": "1"]

        XCTAssertEqual(headers.headerValue("Content-Type"), "application/json")
        XCTAssertNil(headers.headerValue("Accept"))
        XCTAssertEqual(headers.sortedPairs.map(\.name), ["content-type", "X-Other"])
    }
}
