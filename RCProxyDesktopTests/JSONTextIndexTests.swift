import XCTest
import RCProxyCore
@testable import RCProxyDesktop

@MainActor
final class JSONTextIndexTests: XCTestCase {

    private func texts(_ json: String) throws -> [String] {
        let ranges = try XCTUnwrap(JSONTextIndex.ranges(in: json))
        return ranges.map { (json as NSString).substring(with: $0) }
    }

    func testRangesFollowTheTreeOrder() throws {
        let json = """
        {
          "name": "Luke",
          "tags": ["jedi", 2],
          "home": {"planet": "Tatooine", "moons": 3}
        }
        """
        let found = try texts(json)
        XCTAssertEqual(found.count, JSONNode.flatten(try JSONValue(string: json)).count)
        XCTAssertEqual(found, [
            #""name": "Luke""#, #""tags": ["jedi", 2]"#, #""jedi""#, "2",
            #""home": {"planet": "Tatooine", "moons": 3}"#, #""planet": "Tatooine""#, #""moons": 3"#,
        ])
    }

    func testEscapedQuotesAndEmojisDontShiftRanges() throws {
        let json = #"[{"say": "a \"quote\" 🚀"}, true, null]"#
        XCTAssertEqual(try texts(json), [#"{"say": "a \"quote\" 🚀"}"#, #""say": "a \"quote\" 🚀""#, "true", "null"])
    }

    func testScalarAndEmptyRootsAreOneNode() throws {
        XCTAssertEqual(try texts("  42 "), ["42"])
        XCTAssertEqual(try texts("{ }"), ["{ }"])
        XCTAssertNil(JSONTextIndex.ranges(in: "{\"a\": "))
    }

    func testDoubleClickRevealsTheNodeInTheText() throws {
        let json = #"{"a": {"b": 1}}"#
        let tree = JSONTreeModel()
        tree.load(JSONNode.flatten(try JSONValue(string: json)))
        let find = FindModel()
        find.attach(tree)
        find.documentDidChange(text: json)

        XCTAssertTrue(find.revealInText(1))
        XCTAssertEqual(find.revealedRange.map { (json as NSString).substring(with: $0) }, #""b": 1"#)
        XCTAssertEqual(find.revealNavigation, 1)
    }
}
