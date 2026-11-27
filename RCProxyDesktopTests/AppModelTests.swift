import XCTest
import RCProxyCore
@testable import RCProxyDesktop

@MainActor
final class AppModelTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "RCProxyDesktopTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeModel() -> AppModel {
        let model = AppModel(defaults: defaults)
        model.loadDemoData()
        return model
    }

    func testDemoDataFillsTheApp() {
        let model = makeModel()

        XCTAssertEqual(model.devices.map(\.title), ["Living Room", "iPhone 17"])
        XCTAssertEqual(model.selectedDevice?.id, DemoData.device.id)
        XCTAssertEqual(model.selectedDevice?.isConnected, true)
        XCTAssertEqual(model.selectedDevice?.requests.count, 8)
        XCTAssertEqual(model.selectedRecord?.id, "demo-3")
    }

    func testRequestsAreListedMostRecentFirstByDefault() {
        let model = makeModel()

        XCTAssertEqual(model.visibleRecords.map(\.id), (1...8).reversed().map { "demo-\($0)" })
    }

    func testStatusFilters() {
        let model = makeModel()

        model.statusFilter = .success
        XCTAssertEqual(Set(model.visibleRecords.map(\.statusCode)), [200, 201, 304])

        // Like in the in-app UI, requests without a response are listed with the errors.
        model.statusFilter = .errors
        XCTAssertEqual(model.visibleRecords.map(\.id), ["demo-8", "demo-7", "demo-6", "demo-5"])

        model.statusFilter = .all
        XCTAssertEqual(model.visibleRecords.count, 8)
    }

    func testSearchMatchesURLMethodAndStatus() {
        let model = makeModel()

        model.searchText = "PROFILES"
        XCTAssertEqual(model.visibleRecords.map(\.id), ["demo-6"])

        model.searchText = "post"
        XCTAssertEqual(model.visibleRecords.map(\.id), ["demo-4", "demo-2"], "A path and a method contain “post”")

        model.searchText = "404"
        XCTAssertEqual(model.visibleRecords.map(\.id), ["demo-5"])

        model.searchText = "  "
        XCTAssertEqual(model.visibleRecords.count, 8)

        model.searchText = "api.example.com"
        model.statusFilter = .errors
        XCTAssertEqual(model.visibleRecords.map(\.id), ["demo-8", "demo-6", "demo-5"])
    }

    func testSorting() {
        let model = makeModel()

        model.sortOrder = [KeyPathComparator(\.statusCode, order: .forward)]
        XCTAssertEqual(model.visibleRecords.map(\.statusCode), [0, 0, 200, 200, 201, 304, 404, 500])

        model.sortOrder = [KeyPathComparator(\.sortableDuration, order: .reverse)]
        XCTAssertEqual(model.visibleRecords.first?.id, "demo-7")
        XCTAssertEqual(model.visibleRecords.last?.id, "demo-8", "A pending request has no duration yet")
    }

    func testSwitchingDeviceClearsTheSelectedRequest() {
        let model = makeModel()
        XCTAssertNotNil(model.selectedRequestID)

        model.selectedDeviceID = DemoData.phone.id

        XCTAssertNil(model.selectedRequestID)
        XCTAssertTrue(model.visibleRecords.isEmpty)
    }

    func testClear() throws {
        let model = makeModel()
        let device = try XCTUnwrap(model.selectedDevice)

        model.clearSelectedDevice()

        XCTAssertTrue(device.requests.isEmpty)
        XCTAssertNil(model.selectedRecord)
    }

    func testAutoConnectIsRemembered() throws {
        let model = makeModel()
        let phone = try XCTUnwrap(model.devices.last)
        XCTAssertFalse(model.connectsAutomatically(phone))

        model.setAutoConnect(true, for: phone)
        XCTAssertTrue(AppModel(defaults: defaults).connectsAutomatically(phone))

        model.setAutoConnect(false, for: phone)
        XCTAssertFalse(model.connectsAutomatically(phone))
    }

    func testOnlyOfflineDevicesCanBeRemoved() throws {
        let model = makeModel()
        let phone = try XCTUnwrap(model.devices.last)

        model.remove(phone)
        XCTAssertEqual(model.devices.count, 2, "A visible device stays")

        phone.isAvailable = false
        model.remove(phone)
        XCTAssertEqual(model.devices.map(\.id), [DemoData.device.id])
    }

    func testMaxRequestsSetting() {
        let model = makeModel()
        XCTAssertEqual(model.maxRequestsPerDevice, AppModel.defaultMaxRequests)

        defaults.set(250, forKey: "maxRequestsPerDevice")
        XCTAssertEqual(model.maxRequestsPerDevice, 250)
    }
}
