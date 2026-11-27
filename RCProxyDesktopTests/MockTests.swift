import XCTest
import os
import RCProxyCore
@testable import RCProxyDesktop

@MainActor
final class MockRuleTests: XCTestCase {

    private func rule(_ kind: MockRule.MatchKind, _ pattern: String, method: String = "") -> MockRule {
        var rule = MockRule()
        rule.matchKind = kind
        rule.pattern = pattern
        rule.method = method
        rule.mocksResponse = true
        return rule
    }

    func testDomainMatchesTheHostAndItsSubdomains() {
        let domain = rule(.domain, "example.com")
        XCTAssertTrue(domain.matches(url: "https://example.com/a", method: "GET"))
        XCTAssertTrue(domain.matches(url: "https://API.Example.com:8443/a?b=c", method: "POST"))
        XCTAssertFalse(domain.matches(url: "https://notexample.com/a", method: "GET"))
        XCTAssertFalse(domain.matches(url: "https://example.com.evil.net/a", method: "GET"))
        XCTAssertFalse(domain.matches(url: "https://other.net/?next=example.com", method: "GET"))

        // However the domain was typed.
        XCTAssertTrue(rule(.domain, "https://Api.Example.com/v3").matches(url: "https://api.example.com/x", method: "GET"))
        XCTAssertTrue(rule(.domain, "*.example.com").matches(url: "https://api.example.com/x", method: "GET"))
        XCTAssertFalse(rule(.domain, "api.example.com").matches(url: "https://example.com/x", method: "GET"))
    }

    func testURLMatches() {
        let url = "https://api.example.com/v3/users?page=2"
        XCTAssertTrue(rule(.urlPrefix, "https://api.example.com/v3/users").matches(url: url, method: "GET"))
        XCTAssertFalse(rule(.urlPrefix, "https://api.example.com/v3/posts").matches(url: url, method: "GET"))
        XCTAssertTrue(rule(.urlContains, "/V3/USERS").matches(url: url, method: "GET"))
        XCTAssertTrue(rule(.urlExact, url).matches(url: url, method: "GET"))
        XCTAssertFalse(rule(.urlExact, "https://api.example.com/v3/users").matches(url: url, method: "GET"))
    }

    func testMethodAndEmptyPattern() {
        XCTAssertTrue(rule(.domain, "example.com", method: "post").matches(url: "https://example.com", method: "POST"))
        XCTAssertFalse(rule(.domain, "example.com", method: "POST").matches(url: "https://example.com", method: "GET"))
        XCTAssertFalse(rule(.urlContains, "  ").matches(url: "https://example.com", method: "GET"), "An empty rule matches nothing")
    }

    func testRequestModifications() {
        let request = RemoteExecutionRequest(
            id: "1", url: "https://api.example.com/v3/users?page=2", method: "POST",
            headers: ["authorization": "Bearer app", "X-Debug": "1", "Accept": "*/*"], body: Data("app".utf8)
        )
        var rule = MockRule()
        rule.modifiesRequest = true
        rule.requestHost = "http://localhost:8080"
        rule.requestHeaders = [
            HeaderField(name: "Authorization", value: "Bearer test"),
            HeaderField(name: "x-debug", value: ""),
            HeaderField(name: " ", value: "ignored")
        ]

        var modified = rule.applied(to: request)
        XCTAssertEqual(modified.url, "http://localhost:8080/v3/users?page=2")
        XCTAssertEqual(modified.headers, ["Authorization": "Bearer test", "Accept": "*/*"])
        XCTAssertEqual(modified.body, Data("app".utf8))

        // A host alone keeps the scheme and drops the port of the original.
        rule.requestHost = "staging.example.com"
        XCTAssertEqual(rule.applied(to: request).url, "https://staging.example.com/v3/users?page=2")

        // A whole URL wins over the host.
        rule.requestURL = "https://other.example.com/else"
        rule.replacesRequestBody = true
        modified = rule.applied(to: request, replacementBody: Data(#"{"edited":true}"#.utf8))
        XCTAssertEqual(modified.url, "https://other.example.com/else")
        XCTAssertEqual(modified.body, Data(#"{"edited":true}"#.utf8))
        // Without the content of the body file, the body of the app is kept.
        XCTAssertEqual(rule.applied(to: request).body, Data("app".utf8))

        rule.modifiesRequest = false
        XCTAssertEqual(rule.applied(to: request), request)
    }

    func testMockCreatedFromARequest() {
        let item = RequestItem(
            fullURL: "https://api.example.com/v3/home?ts=123", method: "GET",
            responseHeaders: ["Content-Type": "application/json", "Content-Encoding": "gzip", "content-length": "12", "ETag": "abc"],
            responseBodyData: Data(#"{"a":1}"#.utf8), statusCode: 404
        )
        let rule = MockRule(mocking: item)

        XCTAssertEqual(rule.name, "GET /v3/home")
        XCTAssertEqual(rule.matchKind, .urlPrefix)
        XCTAssertEqual(rule.pattern, "https://api.example.com/v3/home")
        XCTAssertTrue(rule.matches(url: "https://api.example.com/v3/home?ts=456", method: "GET"))
        XCTAssertFalse(rule.matches(url: "https://api.example.com/v3/home", method: "POST"))

        let result = rule.mockedResult(id: "x", body: Data("body".utf8))
        XCTAssertEqual(result.statusCode, 404)
        XCTAssertEqual(result.headers, ["Content-Type": "application/json", "ETag": "abc"])
        XCTAssertEqual(result.body, Data("body".utf8))
    }
}

/// A folder and preferences of its own for each test.
@MainActor
private final class Sandbox {
    /// Where the configuration lives.
    let directory: URL
    /// Anywhere else on the disk.
    let outside: URL
    let defaults: UserDefaults
    private let suite = "RCProxyDesktopTests-\(UUID().uuidString)"

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("RCProxyDesktopTests-\(UUID().uuidString)", isDirectory: true)
        outside = FileManager.default.temporaryDirectory.appendingPathComponent("RCProxyDesktopTests-outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    var configURL: URL { directory.appendingPathComponent("mocks.json") }

    func makeStore() -> MockStore { MockStore(defaults: defaults, directory: directory) }

    func text(at path: String) -> String? {
        try? String(contentsOf: directory.appendingPathComponent(path), encoding: .utf8)
    }

    func write(_ text: String, to path: String) throws {
        let url = directory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// Writes a file out of the configuration folder, and returns where it is.
    @discardableResult
    func writeOutside(_ text: String, to path: String) throws -> URL {
        let url = outside.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.removeItem(at: outside)
        defaults.removePersistentDomain(forName: suite)
    }
}

@MainActor
final class MockStoreTests: XCTestCase {

    private var sandbox: Sandbox!

    override func setUp() async throws {
        sandbox = try Sandbox()
    }

    override func tearDown() async throws {
        sandbox.cleanUp()
    }

    private func mock(_ name: String, pattern: String = "example.com") -> MockRule {
        var rule = MockRule()
        rule.name = name
        rule.pattern = pattern
        rule.mocksResponse = true
        return rule
    }

    func testRulesAreSavedToTheConfigurationFile() throws {
        let store = sandbox.makeStore()
        XCTAssertTrue(store.rules.isEmpty)
        XCTAssertTrue(store.isEnabled)
        XCTAssertTrue(store.usesDefaultConfig)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.configURL.path), "No file before the first rule")

        var rule = mock("Everything")
        rule.method = "GET"
        rule.statusCode = 503
        rule.delayMilliseconds = 250
        rule.responseHeaders = [HeaderField(name: "Retry-After", value: "5"), HeaderField(name: "Content-Type", value: "text/plain")]
        rule.modifiesRequest = true
        rule.requestHost = "staging.example.com"
        rule.requestHeaders = [HeaderField(name: "Authorization", value: ""), HeaderField(name: "X-Env", value: "staging")]
        rule.replacesRequestBody = true
        store.add(rule)
        var second = mock("Second", pattern: "/v3/users")
        second.matchKind = .urlContains
        second.isEnabled = false
        store.add(second)
        store.isEnabled = false

        // Another launch reads the same rules, in the same order, headers included.
        let reloaded = sandbox.makeStore()
        XCTAssertEqual(reloaded.rules.map(\.name), ["Everything", "Second"])
        XCTAssertEqual(reloaded.rules[0].id, rule.id)
        XCTAssertEqual(reloaded.rules[0].method, "GET")
        XCTAssertEqual(reloaded.rules[0].statusCode, 503)
        XCTAssertEqual(reloaded.rules[0].delayMilliseconds, 250)
        XCTAssertEqual(reloaded.rules[0].responseHeaders.map(\.name), ["Retry-After", "Content-Type"])
        XCTAssertEqual(reloaded.rules[0].requestHeaders.map(\.value), ["", "staging"])
        XCTAssertTrue(reloaded.rules[0].modifiesRequest)
        XCTAssertTrue(reloaded.rules[0].replacesRequestBody)
        XCTAssertEqual(reloaded.rules[0].requestHost, "staging.example.com")
        XCTAssertEqual(reloaded.rules[1].matchKind, .urlContains)
        XCTAssertFalse(reloaded.rules[1].isEnabled)
        XCTAssertFalse(reloaded.isEnabled)
        XCTAssertTrue(reloaded.activeRules.isEmpty)
        reloaded.isEnabled = true
        XCTAssertEqual(reloaded.activeRules.map(\.id), [rule.id], "Disabled rules do not apply")

        // The file is meant to be read: indented, with plain names.
        let text = try XCTUnwrap(sandbox.text(at: "mocks.json"))
        XCTAssertTrue(text.contains("\"pattern\": \"example.com\""), text)
        XCTAssertTrue(text.contains("\"Retry-After\": \"5\""), text)
        XCTAssertTrue(text.contains("\"host\": \"staging.example.com\""), text)
    }

    func testConfigurationWrittenByHand() throws {
        try sandbox.write(#"""
        {
          "rules": [
            { "pattern": "swapi.dev", "response": { "body": "bodies/ships.json" } },
            { "name": "Staging", "match": "urlPrefix", "pattern": "https://api.example.com", "method": "POST",
              "request": { "host": "staging.example.com", "headers": { "X-Env": "staging", "X-Count": 3 }, "body": "~/Mocks/request.json" },
              "unknown": [1, 2, 3] },
            "not a rule"
          ]
        }
        """#, to: "mocks.json")

        let store = sandbox.makeStore()
        XCTAssertNil(store.configError)
        XCTAssertEqual(store.rules.count, 2)

        let first = store.rules[0]
        XCTAssertEqual(first.matchKind, .domain)
        XCTAssertTrue(first.isEnabled)
        XCTAssertTrue(first.mocksResponse, "A response section mocks the response")
        XCTAssertEqual(first.statusCode, 200)
        XCTAssertEqual(first.responseBodyPath, "bodies/ships.json")
        XCTAssertFalse(first.modifiesRequest)
        XCTAssertTrue(first.matches(url: "https://swapi.dev/api/starships", method: "GET"))

        let second = store.rules[1]
        XCTAssertEqual(second.name, "Staging")
        XCTAssertEqual(second.matchKind, .urlPrefix)
        XCTAssertEqual(second.method, "POST")
        XCTAssertFalse(second.mocksResponse)
        XCTAssertTrue(second.modifiesRequest)
        XCTAssertEqual(second.requestHeaders.dictionary, ["X-Env": "staging", "X-Count": "3"])
        XCTAssertTrue(second.replacesRequestBody, "A body in the request section replaces the body")
        XCTAssertEqual(second.requestBodyPath, "~/Mocks/request.json")
    }

    func testBodyPaths() {
        let resolver = MockBodyResolver(baseDirectory: URL(fileURLWithPath: "/tmp/team/mocks"))
        XCTAssertEqual(resolver.url(for: "bodies/home.json")?.path, "/tmp/team/mocks/bodies/home.json")
        XCTAssertEqual(resolver.url(for: "../shared/home.json")?.path, "/tmp/team/shared/home.json")
        XCTAssertEqual(resolver.url(for: "/var/data/home.json")?.path, "/var/data/home.json")
        XCTAssertEqual(resolver.url(for: "~/Mocks/home.json")?.path, NSHomeDirectory() + "/Mocks/home.json")
        XCTAssertNil(resolver.url(for: "  "))

        // Written relative to the configuration when next to it, from the home folder otherwise.
        XCTAssertEqual(resolver.path(for: URL(fileURLWithPath: "/tmp/team/mocks/bodies/home.json")), "bodies/home.json")
        XCTAssertEqual(resolver.path(for: URL(fileURLWithPath: NSHomeDirectory() + "/Mocks/home.json")), "~/Mocks/home.json")
        XCTAssertEqual(resolver.path(for: URL(fileURLWithPath: "/var/data/home.json")), "/var/data/home.json")
    }

    func testBodyFilesAreCreatedNextToTheConfiguration() throws {
        let store = sandbox.makeStore()
        let rule = mock("GET /v3/home (empty)")
        store.add(rule)

        let path = try store.createBodyFile(for: rule.id, kind: .response, text: #"{"items":[]}"#)
        XCTAssertEqual(path, "bodies/get-v3-home-empty.json")
        XCTAssertEqual(store.rules[0].responseBodyPath, path)
        XCTAssertEqual(sandbox.text(at: path), #"{"items":[]}"#)
        XCTAssertEqual(store.bodies.data(at: path), Data(#"{"items":[]}"#.utf8))
        XCTAssertFalse(store.hasMissingBody(store.rules[0]))

        // Names never collide, and request bodies are told apart.
        let other = mock("GET /v3/home (empty)")
        store.add(other)
        XCTAssertEqual(try store.createBodyFile(for: other.id, kind: .response, text: "{}"), "bodies/get-v3-home-empty-2.json")
        XCTAssertEqual(try store.createBodyFile(for: other.id, kind: .request, text: "{}"), "bodies/get-v3-home-empty-request.json")

        // The path survives a relaunch.
        XCTAssertEqual(sandbox.makeStore().rules[0].responseBodyPath, path)

        // A duplicated rule gets a body of its own; deleting a rule deletes the files the app created for it.
        store.duplicate(rule.id)
        let copy = try XCTUnwrap(store.rules.first { $0.name == "GET /v3/home (empty) copy" })
        XCTAssertNotEqual(copy.responseBodyPath, path)
        XCTAssertEqual(sandbox.text(at: copy.responseBodyPath), #"{"items":[]}"#)
        store.remove(copy.id)
        XCTAssertNil(sandbox.text(at: copy.responseBodyPath))
        XCTAssertNotNil(sandbox.text(at: path), "The original keeps its file")
    }

    func testDefaultFolder() {
        XCTAssertEqual(MockStore.applicationDirectory.lastPathComponent, ".rcproxydesktop")
        XCTAssertEqual(
            MockStore.applicationDirectory.deletingLastPathComponent().standardizedFileURL.path,
            FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        )
        let store = sandbox.makeStore()
        XCTAssertEqual(store.defaultDirectory.path, sandbox.directory.path)
        XCTAssertEqual(store.bodiesDirectory.path, sandbox.directory.appendingPathComponent("bodies").path)
    }

    func testImportedFilesAreCopiedToTheBodiesFolder() throws {
        let original = try sandbox.writeOutside(#"{"shared":true}"#, to: "shared.json")
        let store = sandbox.makeStore()
        let rule = mock("Shared")
        store.add(rule)

        try store.importBodyFile(original, for: rule.id, kind: .response)
        XCTAssertEqual(store.rules[0].responseBodyPath, "bodies/shared.json")
        XCTAssertEqual(sandbox.text(at: "bodies/shared.json"), #"{"shared":true}"#)
        XCTAssertFalse(store.hasMissingBody(store.rules[0]))

        // The same file imported again: the copy that is there is used.
        let other = mock("Other")
        store.add(other)
        try store.importBodyFile(original, for: other.id, kind: .response)
        XCTAssertEqual(store.rules[1].responseBodyPath, "bodies/shared.json")

        // Another file of the same name gets a name of its own.
        let homonym = try sandbox.writeOutside(#"{"shared":false}"#, to: "elsewhere/shared.json")
        try store.importBodyFile(homonym, for: other.id, kind: .request)
        XCTAssertEqual(store.rules[1].requestBodyPath, "bodies/shared-2.json")
        XCTAssertEqual(sandbox.text(at: "bodies/shared-2.json"), #"{"shared":false}"#)
        XCTAssertEqual(sandbox.text(at: "bodies/shared.json"), #"{"shared":true}"#)

        // A file that cannot be read is reported, and the rule keeps its body.
        XCTAssertThrowsError(try store.importBodyFile(sandbox.outside.appendingPathComponent("nowhere.json"), for: rule.id, kind: .response))
        XCTAssertEqual(store.rules[0].responseBodyPath, "bodies/shared.json")

        // The copies go with the rules that use them. The originals are never touched.
        store.remove(rule.id)
        XCTAssertNotNil(sandbox.text(at: "bodies/shared.json"), "Still used by the other rule")
        store.remove(other.id)
        XCTAssertNil(sandbox.text(at: "bodies/shared.json"))
        XCTAssertNil(sandbox.text(at: "bodies/shared-2.json"))
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), #"{"shared":true}"#)
        XCTAssertEqual(try String(contentsOf: homonym, encoding: .utf8), #"{"shared":false}"#)
    }

    func testBodiesUsedByAnotherConfigurationOfTheFolderAreKept() throws {
        let original = try sandbox.writeOutside(#"{"home":true}"#, to: "home.json")
        let store = sandbox.makeStore()
        let mine = mock("Mine")
        store.add(mine)
        try store.importBodyFile(original, for: mine.id, kind: .response)

        // A second configuration file in the same folder: both share the bodies folder.
        try store.createConfiguration(at: sandbox.directory.appendingPathComponent("staging.json"))
        let staging = mock("Staging")
        store.add(staging)
        try store.importBodyFile(original, for: staging.id, kind: .response)
        XCTAssertEqual(store.rules[0].responseBodyPath, "bodies/home.json")

        store.remove(staging.id)
        XCTAssertNotNil(sandbox.text(at: "bodies/home.json"), "The other configuration still uses it")

        store.openDefaultConfig()
        store.remove(mine.id)
        XCTAssertNil(sandbox.text(at: "bodies/home.json"))
    }

    func testFilesOfTheConfigurationFolderAreUsedWhereTheyAre() throws {
        try sandbox.write(#"{"shared":true}"#, to: "elsewhere/shared.json")
        let store = sandbox.makeStore()
        let rule = mock("Shared")
        store.add(rule)
        try store.importBodyFile(sandbox.directory.appendingPathComponent("elsewhere/shared.json"), for: rule.id, kind: .response)
        XCTAssertEqual(store.rules[0].responseBodyPath, "elsewhere/shared.json")
        XCTAssertNil(sandbox.text(at: "bodies/shared.json"), "Already in the folder: no copy")

        store.duplicate(rule.id)
        XCTAssertEqual(store.rules[1].responseBodyPath, "elsewhere/shared.json", "Both rules point at the same file")
        store.remove(rule.id)
        store.remove(store.rules[0].id)
        XCTAssertEqual(sandbox.text(at: "elsewhere/shared.json"), #"{"shared":true}"#)
    }

    func testMissingBodyIsReported() throws {
        let store = sandbox.makeStore()
        var rule = mock("Missing")
        rule.responseBodyPath = "bodies/gone.json"
        store.add(rule)
        XCTAssertTrue(store.hasMissingBody(store.rules[0]))

        try sandbox.write("{}", to: "bodies/gone.json")
        XCTAssertFalse(store.hasMissingBody(store.rules[0]))

        // A missing body only matters when it is used.
        store.rules[0].requestBodyPath = "bodies/nope.json"
        XCTAssertFalse(store.hasMissingBody(store.rules[0]))
        store.rules[0].modifiesRequest = true
        store.rules[0].replacesRequestBody = true
        XCTAssertTrue(store.hasMissingBody(store.rules[0]))
    }

    func testMockCreatedFromARequestGetsItsBodyFile() throws {
        let store = sandbox.makeStore()
        store.addMock(from: RequestItem(
            fullURL: "https://api.example.com/v3/home?ts=1", method: "GET",
            responseHeaders: ["Content-Type": "application/json"],
            responseBodyData: Data(#"{"a":[1,2]}"#.utf8), statusCode: 200
        ))

        let rule = try XCTUnwrap(store.rules.first)
        XCTAssertEqual(store.selectedRuleID, rule.id)
        XCTAssertEqual(rule.responseBodyPath, "bodies/get-v3-home.json")
        // Indented, to be pleasant to edit.
        XCTAssertEqual(sandbox.text(at: rule.responseBodyPath), "{\n  \"a\": [\n    1,\n    2\n  ]\n}\n")

        // No body, no file.
        store.addMock(from: RequestItem(fullURL: "https://api.example.com/v3/empty", method: "DELETE", statusCode: 204))
        XCTAssertEqual(store.rules[1].responseBodyPath, "")
    }

    func testEditsMadeOutsideOfTheAppAreReadAgain() throws {
        let store = sandbox.makeStore()
        store.add(mock("Mine"))
        store.reloadIfChanged()
        XCTAssertEqual(store.rules.map(\.name), ["Mine"], "Its own save is not a change")

        try sandbox.write(#"{"rules":[{"name":"Edited by hand","pattern":"example.org","response":{"status":418}}]}"#, to: "mocks.json")
        store.reloadIfChanged()
        XCTAssertEqual(store.rules.map(\.name), ["Edited by hand"])
        XCTAssertEqual(store.rules[0].statusCode, 418)
        XCTAssertNil(store.configError)

        // A typo: the error is reported, the rules stay, and the file is not overwritten.
        let broken = #"{"rules":[{"name":"Edited by hand",}]}"#
        try sandbox.write(broken, to: "mocks.json")
        store.reloadIfChanged()
        let error = try XCTUnwrap(store.configError)
        XCTAssertTrue(error.contains("line 1"), error)
        XCTAssertEqual(store.rules.map(\.name), ["Edited by hand"])
        XCTAssertEqual(sandbox.text(at: "mocks.json"), broken)

        // Fixed in the editor: the error goes away.
        try sandbox.write(#"{"rules":[]}"#, to: "mocks.json")
        store.reloadIfChanged()
        XCTAssertNil(store.configError)
        XCTAssertTrue(store.rules.isEmpty)
    }

    func testOpeningAnotherConfiguration() throws {
        try sandbox.write(#"{"rules":[{"name":"Team","pattern":"team.example.com","response":{"body":"bodies/team.json"}}]}"#, to: "team/mocks.json")
        try sandbox.write(#"{"team":true}"#, to: "team/bodies/team.json")
        let store = sandbox.makeStore()
        store.add(mock("Mine"))

        store.open(sandbox.directory.appendingPathComponent("team/mocks.json"))
        XCTAssertFalse(store.usesDefaultConfig)
        XCTAssertEqual(store.rules.map(\.name), ["Team"])
        XCTAssertEqual(store.selectedRuleID, store.rules.first?.id)
        XCTAssertEqual(store.bodies.data(at: store.rules[0].responseBodyPath), Data(#"{"team":true}"#.utf8), "Paths start from the opened file")

        // Changes go to the opened file, new bodies next to it.
        store.rules[0].statusCode = 500
        XCTAssertTrue(try XCTUnwrap(sandbox.text(at: "team/mocks.json")).contains("\"status\": 500"))
        store.add(mock("New"))
        try store.createBodyFile(for: store.rules[1].id, kind: .response, text: "{}")
        XCTAssertNotNil(sandbox.text(at: "team/bodies/new.json"))

        store.openDefaultConfig()
        XCTAssertTrue(store.usesDefaultConfig)
        XCTAssertEqual(store.rules.map(\.name), ["Mine"], "The rules of the app were left untouched")
    }

    func testImportAddsRulesAndCopiesTheirBodies() throws {
        let url = try sandbox.writeOutside(#"{"rules":[{"id":"11111111-1111-1111-1111-111111111111","name":"Shared","pattern":"shared.example.com","response":{"body":"bodies/shared.json"},"request":{"replaceBody":true,"body":"bodies/gone.json"}}]}"#, to: "shared/mocks.json")
        try sandbox.writeOutside(#"{"shared":1}"#, to: "shared/bodies/shared.json")
        let store = sandbox.makeStore()
        store.add(mock("Mine"))

        XCTAssertEqual(try store.importRules(from: url), 1)
        XCTAssertEqual(store.rules.map(\.name), ["Mine", "Shared"])
        XCTAssertEqual(store.rules[1].responseBodyPath, "bodies/shared.json", "Copied to the bodies folder of the current configuration")
        XCTAssertEqual(sandbox.text(at: "bodies/shared.json"), #"{"shared":1}"#)
        XCTAssertEqual(store.selectedRuleID, store.rules[1].id)

        // A body that is not there cannot be copied: the rule says which file is missing.
        let gone = MockBodyResolver(baseDirectory: url.deletingLastPathComponent()).url(for: "bodies/gone.json")
        XCTAssertEqual(store.bodies.url(for: store.rules[1].requestBodyPath)?.path, gone?.path)
        XCTAssertTrue(store.hasMissingBody(store.rules[1]))

        // Importing the same file again adds the rule again, under another identifier, with the same body.
        XCTAssertEqual(try store.importRules(from: url), 1)
        XCTAssertEqual(Set(store.rules.map(\.id)).count, 3)
        XCTAssertEqual(store.rules[2].responseBodyPath, "bodies/shared.json")
        XCTAssertNil(sandbox.text(at: "bodies/shared-2.json"))

        // The source was only read.
        XCTAssertEqual(try String(contentsOf: url.deletingLastPathComponent().appendingPathComponent("bodies/shared.json"), encoding: .utf8), #"{"shared":1}"#)

        try sandbox.write("not json", to: "broken.json")
        XCTAssertThrowsError(try store.importRules(from: sandbox.directory.appendingPathComponent("broken.json")))
        XCTAssertEqual(store.rules.count, 3)
    }

    func testNewConfiguration() throws {
        let store = sandbox.makeStore()
        store.add(mock("Mine"))
        let url = sandbox.directory.appendingPathComponent("staging.json")

        try store.createConfiguration(at: url)
        XCTAssertEqual(store.configURL.path, url.path)
        XCTAssertFalse(store.usesDefaultConfig)
        XCTAssertTrue(store.rules.isEmpty)
        XCTAssertNil(store.configError)
        XCTAssertTrue(try MockConfigFile.decode(Data(contentsOf: url)).isEmpty)

        store.add(mock("Staging"))
        XCTAssertTrue(try XCTUnwrap(sandbox.text(at: "staging.json")).contains("Staging"))
        XCTAssertFalse(try XCTUnwrap(sandbox.text(at: "mocks.json")).contains("Staging"))

        store.openDefaultConfig()
        XCTAssertEqual(store.rules.map(\.name), ["Mine"])
    }

    func testConfigurationOfThePreviousFolderIsMoved() throws {
        try sandbox.write(#"{"rules":[{"name":"Old","pattern":"old.example.com","response":{"body":"bodies/old.json"}}]}"#, to: "previous/mocks.json")
        try sandbox.write(#"{"old":true}"#, to: "previous/bodies/old.json")
        try sandbox.write("", to: "previous/.DS_Store")
        // The new folder may be there already: the script building the app keeps its products in it.
        try sandbox.write("", to: "home/.rcproxydesktop/DerivedData/info.plist")
        let previous = sandbox.directory.appendingPathComponent("previous")
        let folder = sandbox.directory.appendingPathComponent("home/.rcproxydesktop")

        MockStore.moveConfiguration(from: previous, to: folder)
        let store = MockStore(defaults: sandbox.defaults, directory: folder)
        XCTAssertEqual(store.rules.map(\.name), ["Old"])
        XCTAssertEqual(store.bodies.data(at: store.rules[0].responseBodyPath), Data(#"{"old":true}"#.utf8))
        XCTAssertEqual(sandbox.text(at: "home/.rcproxydesktop/bodies/old.json"), #"{"old":true}"#)
        XCTAssertFalse(FileManager.default.fileExists(atPath: previous.path), "Empty: removed")

        // Never over a configuration that is already there.
        try sandbox.write(#"{"rules":[{"name":"Stale","pattern":"stale.example.com"}]}"#, to: "previous/mocks.json")
        MockStore.moveConfiguration(from: previous, to: folder)
        XCTAssertEqual(MockStore(defaults: sandbox.defaults, directory: folder).rules.map(\.name), ["Old"])
        XCTAssertNotNil(sandbox.text(at: "previous/mocks.json"))

        // Nothing to move: nothing happens.
        MockStore.moveConfiguration(from: sandbox.directory.appendingPathComponent("nowhere"), to: sandbox.directory.appendingPathComponent("empty"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.directory.appendingPathComponent("empty").path))
    }

    func testExportCopiesTheBodies() throws {
        try sandbox.write(#"{"outside":true}"#, to: "elsewhere/body.json")
        let store = sandbox.makeStore()
        let first = mock("First")
        store.add(first)
        try store.createBodyFile(for: first.id, kind: .response, text: #"{"first":true}"#)
        var second = mock("Second")
        second.responseBodyPath = "elsewhere/body.json"
        second.requestBodyPath = "bodies/missing.json"
        store.add(second)

        let destination = sandbox.directory.appendingPathComponent("export/mocks.json")
        try store.export(to: destination)

        XCTAssertEqual(sandbox.text(at: "export/bodies/first.json"), #"{"first":true}"#)
        XCTAssertEqual(sandbox.text(at: "export/bodies/body.json"), #"{"outside":true}"#)
        let exported = try MockConfigFile.decode(Data(contentsOf: destination))
        XCTAssertEqual(exported.map(\.name), ["First", "Second"])
        XCTAssertEqual(exported.map(\.responseBodyPath), ["bodies/first.json", "bodies/body.json"])
        XCTAssertEqual(exported[1].requestBodyPath, "bodies/missing.json", "A missing file keeps its path")
        // The rules in use are unchanged.
        XCTAssertEqual(store.rules[1].responseBodyPath, "elsewhere/body.json")
    }

    func testRulesOfThePreviousVersionAreConverted() throws {
        sandbox.defaults.set(#"[{"name":"Old","pattern":"old.example.com","mocksResponse":true,"statusCode":201,"responseBody":"{\"old\":true}","responseHeaders":[{"name":"X-Old","value":"1"}],"requestBody":""}]"#, forKey: "mocks.rules")

        let store = sandbox.makeStore()

        let rule = try XCTUnwrap(store.rules.first)
        XCTAssertEqual(rule.name, "Old")
        XCTAssertEqual(rule.statusCode, 201)
        XCTAssertTrue(rule.mocksResponse)
        XCTAssertEqual(rule.responseHeaders.dictionary, ["X-Old": "1"])
        XCTAssertEqual(rule.responseBodyPath, "bodies/old.json")
        XCTAssertEqual(sandbox.text(at: "bodies/old.json"), #"{"old":true}"#)
        XCTAssertEqual(rule.requestBodyPath, "")
        XCTAssertNil(sandbox.defaults.string(forKey: "mocks.rules"), "Converted once")
        XCTAssertEqual(sandbox.makeStore().rules.count, 1)
    }

    func testBodyDocumentSavesWhatIsTyped() async throws {
        let store = sandbox.makeStore()
        let rule = mock("Typed")
        store.add(rule)
        let document = MockBodyDocument()
        document.attach(to: store, ruleID: rule.id, kind: .response)

        document.load("")
        XCTAssertEqual(document.state, .noFile)
        document.text = "{"
        document.text = #"{"typed":true}"#
        XCTAssertEqual(store.rules[0].responseBodyPath, "", "Not saved at each keystroke")
        document.flush()

        // The file is created by the first save, next to the configuration.
        XCTAssertEqual(store.rules[0].responseBodyPath, "bodies/typed.json")
        XCTAssertEqual(sandbox.text(at: "bodies/typed.json"), #"{"typed":true}"#)
        XCTAssertEqual(document.state, .loaded)
        document.load(store.rules[0].responseBodyPath)
        XCTAssertEqual(document.text, #"{"typed":true}"#, "Its own file is not read again")

        // Saved by itself after a pause.
        document.text = #"{"typed":"again"}"#
        try await Task.sleep(for: MockBodyDocument.saveDelay + .milliseconds(400))
        XCTAssertEqual(sandbox.text(at: "bodies/typed.json"), #"{"typed":"again"}"#)

        // Edited in another app: shown here.
        try await Task.sleep(for: .milliseconds(20))
        try sandbox.write(#"{"edited":"elsewhere"}"#, to: "bodies/typed.json")
        document.reloadIfChanged()
        XCTAssertEqual(document.text, #"{"edited":"elsewhere"}"#)

        // Deleted: reported, then created again on demand.
        try FileManager.default.removeItem(at: sandbox.directory.appendingPathComponent("bodies/typed.json"))
        document.reloadIfChanged()
        XCTAssertEqual(document.state, .missing)
        document.createMissingFile()
        XCTAssertEqual(document.state, .loaded)
        XCTAssertEqual(sandbox.text(at: "bodies/typed.json"), "")

        // Pointed at a file that does not exist.
        document.load("bodies/unknown.json")
        XCTAssertEqual(document.state, .missing)
        XCTAssertEqual(document.text, "")
    }
}

@MainActor
final class JSONSyntaxTests: XCTestCase {

    private func kinds(_ text: String) -> [String] {
        let units = Array(text.utf16)
        return JSONSyntax.tokens(in: text).map { token in
            let slice = String(utf16CodeUnits: Array(units[token.location..<token.location + token.length]), count: token.length)
            return "\(token.kind):\(slice)"
        }
    }

    func testTokens() {
        XCTAssertEqual(kinds(#"{"name": "Luke", "age": -12.5e3, "jedi": true, "ship": null, "tags": ["a"]}"#), [
            "punctuation:{", #"key:"name""#, "punctuation::", #"string:"Luke""#, "punctuation:,",
            #"key:"age""#, "punctuation::", "number:-12.5e3", "punctuation:,",
            #"key:"jedi""#, "punctuation::", "literal:true", "punctuation:,",
            #"key:"ship""#, "punctuation::", "literal:null", "punctuation:,",
            #"key:"tags""#, "punctuation::", "punctuation:[", #"string:"a""#, "punctuation:]", "punctuation:}"
        ])
    }

    func testStringsWithEscapesAndWideCharacters() {
        XCTAssertEqual(kinds(#"{"a\"b": "é😀 \\", "c": 1}"#), [
            "punctuation:{", #"key:"a\"b""#, "punctuation::", #"string:"é😀 \\""#, "punctuation:,",
            #"key:"c""#, "punctuation::", "number:1", "punctuation:}"
        ])
    }

    func testTextBeingTypedIsColoredAsFarAsItGoes() {
        // An unterminated string stops at the end of its line, and words that mean nothing are left alone.
        let typed = "{\"open: 1,\n\"next\": tru, \"ok\": false"
        XCTAssertEqual(kinds(typed), [
            "punctuation:{", "string:\"open: 1,", #"key:"next""#, "punctuation::", "punctuation:,",
            #"key:"ok""#, "punctuation::", "literal:false"
        ])
        XCTAssertTrue(JSONSyntax.tokens(in: "").isEmpty)
        XCTAssertEqual(kinds("\""), ["string:\""])
        // A backslash at the very end must not read past the text.
        XCTAssertEqual(kinds(#""a\"#), [#"string:"a\"#])
    }

    func testValidity() {
        guard case .empty = JSONSyntax.check("  \n ") else { return XCTFail("Whitespace is an empty body") }
        guard case .valid(let value) = JSONSyntax.check(#"{"a": [1, 2]}"#) else { return XCTFail("Valid JSON") }
        XCTAssertEqual(value.childCount, 1)

        guard case .invalid(let problem) = JSONSyntax.check("{\n  \"é\": 1,\n  \"b\": oops\n}") else { return XCTFail("Invalid JSON") }
        XCTAssertEqual(problem.line, 3)
        XCTAssertEqual(problem.column, 8, "Columns count characters, not bytes")
        XCTAssertFalse(problem.message.isEmpty)
    }

    func testPositions() {
        let text = "ab\ncé\nd"
        XCTAssertEqual(JSONSyntax.position(ofByteOffset: 0, in: text).line, 1)
        XCTAssertEqual(JSONSyntax.position(ofByteOffset: 0, in: text).column, 1)
        XCTAssertEqual(JSONSyntax.position(ofByteOffset: 3, in: text).line, 2)
        XCTAssertEqual(JSONSyntax.position(ofByteOffset: 3, in: text).column, 1)
        // "é" takes two bytes.
        XCTAssertEqual(JSONSyntax.position(ofByteOffset: 6, in: text).column, 3)
        XCTAssertEqual(JSONSyntax.position(ofByteOffset: 7, in: text).line, 3)
        XCTAssertEqual(JSONSyntax.position(ofByteOffset: 999, in: text).line, 3)
    }
}

@MainActor
final class ExecutionTests: XCTestCase {

    /// Stands for the network: remembers what was sent, answers 200.
    private final class Network: Sendable {
        let sent = OSAllocatedUnfairLock<[RemoteExecutionRequest]>(initialState: [])

        var engine: ExecutionEngine {
            ExecutionEngine { [sent] request in
                sent.withLock { $0.append(request) }
                return RemoteExecutionResult(id: request.id, statusCode: 200, headers: ["Server": "real"], body: Data("real".utf8))
            }
        }
    }

    private let request = RemoteExecutionRequest(id: "r1", url: "https://api.example.com/v3/home", method: "GET", headers: ["Accept": "*/*"])

    /// Where the body files of the test live.
    private var directory: URL!
    private var bodies: MockBodyResolver { MockBodyResolver(baseDirectory: directory) }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("RCProxyDesktopTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("bodies"), withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testRequestsWithoutRuleAreSentAsTheyAre() async {
        let network = Network()
        var unrelated = MockRule()
        unrelated.pattern = "other.com"
        unrelated.mocksResponse = true

        let outcome = await network.engine.run(request, rules: [unrelated], bodies: bodies)

        XCTAssertEqual(outcome.result.statusCode, 200)
        XCTAssertNil(outcome.note)
        XCTAssertEqual(network.sent.withLock { $0 }, [request])
    }

    func testMockAnswersWithoutTheNetwork() async throws {
        let network = Network()
        var mock = MockRule()
        mock.name = "Down"
        mock.pattern = "example.com"
        mock.mocksResponse = true
        mock.statusCode = 503
        mock.responseHeaders = [HeaderField(name: "Retry-After", value: "5")]
        mock.responseBodyPath = "bodies/down.json"
        try Data("maintenance".utf8).write(to: directory.appendingPathComponent("bodies/down.json"))

        var outcome = await network.engine.run(request, rules: [mock], bodies: bodies)

        XCTAssertEqual(outcome.result, RemoteExecutionResult(id: "r1", statusCode: 503, headers: ["Retry-After": "5"], body: Data("maintenance".utf8)))
        XCTAssertEqual(outcome.note, .mocked(rule: "Down"))
        XCTAssertTrue(network.sent.withLock { $0.isEmpty })

        // The file is read for each request: edited in another app, it applies right away.
        try Data("back soon".utf8).write(to: directory.appendingPathComponent("bodies/down.json"))
        outcome = await network.engine.run(request, rules: [mock], bodies: bodies)
        XCTAssertEqual(outcome.result.body, Data("back soon".utf8))

        // No file: an empty body.
        mock.responseBodyPath = ""
        outcome = await network.engine.run(request, rules: [mock], bodies: bodies)
        XCTAssertEqual(outcome.result.body, Data())
        XCTAssertEqual(outcome.note, .mocked(rule: "Down"))
    }

    func testMissingBodyFilesAreReported() async throws {
        let network = Network()
        var mock = MockRule()
        mock.name = "Gone"
        mock.pattern = "example.com"
        mock.mocksResponse = true
        mock.responseBodyPath = "bodies/gone.json"

        var outcome = await network.engine.run(request, rules: [mock], bodies: bodies)
        XCTAssertEqual(outcome.result.statusCode, 200)
        XCTAssertEqual(outcome.result.body, Data())
        guard case .mocked(_, let problem?) = outcome.note else { return XCTFail("The note should say that the file is missing") }
        XCTAssertTrue(problem.contains("bodies/gone.json"), problem)
        XCTAssertTrue(try XCTUnwrap(outcome.note).explanation.contains("not found"))

        // A request whose replacement body is missing leaves with the body of the app.
        var edit = MockRule()
        edit.name = "Edit"
        edit.pattern = "example.com"
        edit.modifiesRequest = true
        edit.replacesRequestBody = true
        edit.requestBodyPath = "bodies/nope.json"
        var posted = request
        posted.body = Data("app".utf8)
        outcome = await network.engine.run(posted, rules: [edit], bodies: bodies)
        XCTAssertEqual(network.sent.withLock { $0.last?.body }, Data("app".utf8))
        guard case .modified(_, _, let missing?) = outcome.note else { return XCTFail("The note should say that the file is missing") }
        XCTAssertTrue(missing.contains("bodies/nope.json"), missing)

        // With the file, the body is replaced; without any path, it is emptied.
        try Data("replaced".utf8).write(to: directory.appendingPathComponent("bodies/nope.json"))
        outcome = await network.engine.run(posted, rules: [edit], bodies: bodies)
        XCTAssertEqual(network.sent.withLock { $0.last?.body }, Data("replaced".utf8))
        XCTAssertEqual(outcome.note, .modified(rule: "Edit", sentTo: nil))
        edit.requestBodyPath = ""
        _ = await network.engine.run(posted, rules: [edit], bodies: bodies)
        XCTAssertEqual(network.sent.withLock { $0.last?.body }, Data())
    }

    func testFirstMatchingRuleWinsAndModifiedRequestsAreSent() async {
        let network = Network()
        var disabled = MockRule()
        disabled.pattern = "example.com"
        disabled.mocksResponse = true
        disabled.isEnabled = false
        var noEffect = MockRule()
        noEffect.pattern = "example.com"
        var staging = MockRule()
        staging.name = "Staging"
        staging.pattern = "api.example.com"
        staging.modifiesRequest = true
        staging.requestHost = "staging.example.com"
        var mock = MockRule()
        mock.pattern = "example.com"
        mock.mocksResponse = true

        let outcome = await network.engine.run(request, rules: [disabled, noEffect, staging, mock], bodies: bodies)

        XCTAssertEqual(outcome.result.body, Data("real".utf8))
        XCTAssertEqual(outcome.note, .modified(rule: "Staging", sentTo: "https://staging.example.com/v3/home"))
        XCTAssertEqual(network.sent.withLock { $0.map(\.url) }, ["https://staging.example.com/v3/home"])
    }

    func testEditedRequestIsSentAndListed() async throws {
        let suite = "RCProxyDesktopTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let network = Network()
        let model = AppModel(defaults: defaults, engine: network.engine, mocksDirectory: directory)
        model.loadDemoData()
        // A mock on the same domain: resending must reach the server anyway.
        var mock = MockRule()
        mock.pattern = "example.com"
        mock.mocksResponse = true
        model.mocks.add(mock)

        let original = try XCTUnwrap(model.selectedDevice?.record(withID: "demo-2"))
        model.editAndResend(original)
        var draft = try XCTUnwrap(model.draft)
        XCTAssertEqual(draft.method, original.method)
        XCTAssertEqual(draft.url, original.item.fullURL)
        XCTAssertNil(draft.problem)

        draft.url = "https://api.example.com/v3/session?debug=1"
        draft.headers.append(HeaderField(name: "X-Test", value: "42"))
        draft.body = #"{"user":"test"}"#
        let countBefore = try XCTUnwrap(model.selectedDevice).requests.count
        await model.send(draft)?.value

        let sent = try XCTUnwrap(network.sent.withLock { $0.first })
        XCTAssertEqual(sent.url, "https://api.example.com/v3/session?debug=1")
        XCTAssertEqual(sent.method, original.method)
        XCTAssertEqual(sent.headers["X-Test"], "42")
        XCTAssertEqual(sent.body, Data(#"{"user":"test"}"#.utf8))

        let device = try XCTUnwrap(model.selectedDevice)
        XCTAssertEqual(device.requests.count, countBefore + 1)
        let record = try XCTUnwrap(model.selectedRecord, "The resent request is selected")
        XCTAssertEqual(record.note, .replay)
        XCTAssertEqual(record.statusCode, 200)
        XCTAssertEqual(record.item.responseBodyData, Data("real".utf8))
        XCTAssertNotNil(record.item.duration)
        XCTAssertTrue(record.item.cURL.contains("-H 'X-Test: 42'"))

        var broken = draft
        broken.url = "not a url"
        XCTAssertNotNil(broken.problem)
        XCTAssertNil(model.send(broken))
    }

    func testDelegatedRequestGetsItsNote() async throws {
        let suite = "RCProxyDesktopTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let network = Network()
        let model = AppModel(defaults: defaults, engine: network.engine, mocksDirectory: directory)
        model.loadDemoData()
        model.createMock(from: try XCTUnwrap(model.selectedDevice?.record(withID: "demo-1")))
        let rule = try XCTUnwrap(model.mocks.rules.first)
        XCTAssertEqual(model.mocks.selectedRuleID, rule.id)
        XCTAssertFalse(rule.responseBodyPath.isEmpty, "The response of the request went to a body file")

        // The app hands over a request before its record arrives: the note waits for it.
        let url = try XCTUnwrap(model.selectedDevice?.record(withID: "demo-1")).item.fullURL
        model.handle(.execute(RemoteExecutionRequest(id: "live-1", url: url, method: "GET"), deviceID: DemoData.device.id))
        for _ in 0..<100 where model.selectedDevice?.record(withID: "live-1")?.note == nil {
            model.handle(.request(RequestItem(id: "live-1", fullURL: url, method: "GET"), deviceID: DemoData.device.id))
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(model.selectedDevice?.record(withID: "live-1")?.note, .mocked(rule: rule.displayName))
        XCTAssertTrue(network.sent.withLock { $0.isEmpty })

        // "Activate mocks" off: the request goes to the server.
        model.mocks.isEnabled = false
        model.handle(.execute(RemoteExecutionRequest(id: "live-2", url: url, method: "GET"), deviceID: DemoData.device.id))
        for _ in 0..<100 where network.sent.withLock({ $0.isEmpty }) {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(network.sent.withLock { $0.map(\.id) }, ["live-2"])
    }
}
