import XCTest
import RCProxyCore
@testable import RCProxyDesktop

@MainActor
final class JSONTreeModelTests: XCTestCase {

    private let document = #"""
    {
      "count": 2,
      "results": [
        {"name": "Luke", "tags": ["jedi", "pilot"], "home world": {"name": "Tatooine"}},
        {"name": "Leia", "tags": [], "home world": null}
      ],
      "next": null
    }
    """#

    private func makeTree(_ json: String) throws -> JSONTreeModel {
        let tree = JSONTreeModel()
        tree.load(JSONNode.flatten(try JSONValue(string: json)))
        return tree
    }

    private func labels(_ tree: JSONTreeModel) -> [String] {
        tree.rows.compactMap { tree.node($0) }.map { node in
            let name = node.key ?? node.index.map { "[\($0)]" } ?? "root"
            return String(repeating: "  ", count: node.depth) + name
        }
    }

    func testRootContainerIsNotListed() throws {
        let tree = try makeTree(document)

        XCTAssertEqual(tree.nodes.filter { $0.depth == 0 }.compactMap(\.key), ["count", "results", "next"])
        XCTAssertEqual(tree.nodes.count, 14)
    }

    func testSmallDocumentsStartFullyExpanded() throws {
        let tree = try makeTree(document)

        XCTAssertEqual(tree.rows.count, tree.nodes.count)
        XCTAssertEqual(labels(tree), [
            "count", "results",
            "  [0]", "    name", "    tags", "      [0]", "      [1]", "    home world", "      name",
            "  [1]", "    name", "    tags", "    home world",
            "next"
        ])
    }

    func testLargeDocumentsStartWithTheirFirstLevelOnly() throws {
        let items = (0..<300).map { #"{"id": \#($0)}"# }.joined(separator: ",")
        let tree = try makeTree("[\(items)]")

        XCTAssertEqual(tree.nodes.count, 600)
        XCTAssertEqual(tree.rows.count, 300)
    }

    func testCollapsingHidesAllDescendants() throws {
        let tree = try makeTree(document)
        let results = try XCTUnwrap(tree.nodes.first { $0.key == "results" })

        tree.toggle(results.id)

        XCTAssertEqual(labels(tree), ["count", "results", "next"])
        XCTAssertFalse(tree.isExpanded(results.id))

        // Expanding again restores the children as they were: nested nodes kept their own state.
        tree.toggle(results.id)
        XCTAssertEqual(tree.rows.count, tree.nodes.count)
    }

    func testRecursiveCollapseAndExpand() throws {
        let tree = try makeTree(document)
        let results = try XCTUnwrap(tree.nodes.first { $0.key == "results" })

        tree.setExpanded(false, results.id, recursive: true)
        tree.setExpanded(true, results.id)
        XCTAssertEqual(labels(tree), ["count", "results", "  [0]", "  [1]", "next"])

        tree.setExpanded(true, results.id, recursive: true)
        XCTAssertEqual(tree.rows.count, tree.nodes.count)

        tree.collapseAll()
        XCTAssertEqual(labels(tree), ["count", "results", "next"])
        tree.expandAll()
        XCTAssertEqual(tree.rows.count, tree.nodes.count)
    }

    func testLeavesCannotBeExpanded() throws {
        let tree = try makeTree(document)
        let count = try XCTUnwrap(tree.nodes.first { $0.key == "count" })
        let emptyTags = try XCTUnwrap(tree.nodes.last { $0.key == "tags" })

        XCTAssertFalse(count.isExpandable)
        XCTAssertFalse(emptyTags.isExpandable, "An empty array has nothing to show")
        tree.toggle(count.id)
        XCTAssertEqual(tree.rows.count, tree.nodes.count)
    }

    func testFilterKeepsMatchesAndTheirAncestors() throws {
        let tree = try makeTree(document)
        tree.collapseAll()

        tree.filter = "tatoo"
        XCTAssertEqual(labels(tree), ["results", "  [0]", "    home world", "      name"])
        XCTAssertTrue(tree.isFiltering)

        // Keys match too, whatever the case.
        tree.filter = "TAGS"
        XCTAssertEqual(labels(tree), ["results", "  [0]", "    tags", "  [1]", "    tags"])

        tree.filter = "nothing like this"
        XCTAssertTrue(tree.rows.isEmpty)

        // Clearing the filter restores the previous expansion state.
        tree.filter = ""
        XCTAssertEqual(labels(tree), ["count", "results", "next"])
    }

    func testPaths() throws {
        let tree = try makeTree(document)
        let planet = try XCTUnwrap(tree.nodes.first { $0.value == .string("Tatooine") })
        let pilot = try XCTUnwrap(tree.nodes.first { $0.value == .string("pilot") })

        XCTAssertEqual(planet.path(in: tree.nodes), #"results[0]["home world"].name"#)
        XCTAssertEqual(pilot.path(in: tree.nodes), "results[0].tags[1]")
        XCTAssertEqual(tree.nodes[0].path(in: tree.nodes), "count")
    }

    func testScalarAndEmptyRoots() throws {
        XCTAssertEqual(try makeTree("42").rows.count, 1)
        XCTAssertEqual(try makeTree("{}").rows.count, 1)
        XCTAssertEqual(try makeTree("[]").rows.count, 1)

        let array = try makeTree(#"["a", "b"]"#)
        XCTAssertEqual(array.nodes.map(\.index), [0, 1])
    }
}
