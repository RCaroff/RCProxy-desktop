import XCTest
import RCProxyCore
@testable import RCProxyDesktop

@MainActor
final class FindModelTests: XCTestCase {

    private let document = #"{"name": "Luke", "home world": {"name": "Tatooine"}, "friends": [{"nickname": "Han"}]}"#

    private func makeFind() throws -> (FindModel, JSONTreeModel) {
        let tree = JSONTreeModel()
        tree.load(JSONNode.flatten(try JSONValue(string: document)))
        let find = FindModel()
        find.attach(tree)
        find.documentDidChange(text: document)
        return (find, tree)
    }

    func testFindsEveryOccurrenceIgnoringCase() {
        let ranges = FindModel.ranges(of: "NAME", in: document, limit: 100)
        XCTAssertEqual(ranges.count, 3)
        XCTAssertEqual(ranges.first, NSRange(location: 2, length: 4))
        XCTAssertTrue(FindModel.ranges(of: "  ", in: document, limit: 100).isEmpty)
    }

    func testNavigationWrapsAround() {
        XCTAssertEqual(FindModel.step(nil, count: 3, forward: true), 0)
        XCTAssertEqual(FindModel.step(nil, count: 3, forward: false), 2)
        XCTAssertEqual(FindModel.step(2, count: 3, forward: true), 0)
        XCTAssertEqual(FindModel.step(0, count: 3, forward: false), 2)
    }

    func testTreeOccurrencesAreHighlightedNotFiltered() throws {
        let (find, tree) = try makeFind()
        tree.collapseAll()
        let rowCount = tree.rows.count

        find.query = "name"

        XCTAssertEqual(tree.matchIDs.count, 3)
        XCTAssertFalse(tree.isFiltering)
        XCTAssertEqual(find.textMatches.count, 3)
        XCTAssertEqual(find.textMatchIndex, 0)
        XCTAssertEqual(find.focusedTreeNode, tree.matchIDs.first)
        XCTAssertGreaterThanOrEqual(tree.rows.count, rowCount)
    }

    func testMovingInTheTreeRevealsTheNode() throws {
        let (find, tree) = try makeFind()
        tree.collapseAll()
        find.query = "nickname"

        find.move(in: .tree, forward: true)

        let node = try XCTUnwrap(find.focusedTreeNode)
        XCTAssertTrue(tree.rows.contains(node))
        XCTAssertEqual(find.scope, .tree)
    }

    func testStoppingClearsTheHighlights() throws {
        let (find, tree) = try makeFind()
        find.start()
        find.query = "luke"

        find.stop()

        XCTAssertFalse(find.isActive)
        XCTAssertTrue(find.textMatches.isEmpty)
        XCTAssertTrue(tree.matchIDs.isEmpty)
    }
}
