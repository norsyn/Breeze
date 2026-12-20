import XCTest
@testable import BreezeCore

final class DisplayTests: XCTestCase {
    func testCompactReplyPreservesTiesAndReadings() throws {
        let probes = [("Tp00", 50.0), ("Tg0U", 75), ("Ts0P", 99), ("Tp01", 75),
                      ("Tp02", 75), ("TB0T", 33), ("TH0x", 42), ("TB1T", 34)]
        let fans = [Fan(id: 0, actual: 2200, low: 2000, high: 8400, manual: false)]
        let frame = Snapshot(time: Date(), sensors: probes.compactMap { Sensor($0.0, $0.1) }, fans: fans)
        let compact = frame.forDisplay(detailed: false)
        XCTAssertEqual(compact.sensors.map(\.id), ["Tg0U", "Tp01", "TH0x", "TB1T"])
        XCTAssertEqual(compact.temperatures, [.cpu:75, .gpu:75, .ssd:42, .battery:34])
        XCTAssertEqual(frame.temperatures, compact.temperatures)
        XCTAssertEqual(compact.hottest()?.id, frame.hottest()?.id)
        XCTAssertEqual(compact.time, frame.time)
        XCTAssertEqual(compact.fastest, 2200)
        XCTAssertEqual(compact.fans.first?.manual, false)
        XCTAssertEqual(frame.forDisplay(detailed: true).sensors.map(\.id), probes.map { $0.0 })
    }

    func testMissingGroupsStayMissing() {
        let frame = Snapshot(time: Date(), sensors: [Sensor("Ts0P", 90)!], fans: [])
        XCTAssertTrue(frame.temperatures.isEmpty)
        XCTAssertTrue(frame.forDisplay(detailed: false).sensors.isEmpty)
        XCTAssertNil(frame.hottest())
        XCTAssertEqual(frame.hottest(.other)?.value, 90)
    }

    func testChannelIsPrivateToProcess() throws {
        let path = "/tmp/breeze-test-" + UUID().uuidString
        XCTAssertThrowsError(try Channel.open(path + "\0suffix", server: true))
        XCTAssertThrowsError(try Channel.open(String(repeating: "x", count: 110), server: true))
        let listener = try Channel.open(path, server: true)
        defer { close(listener); unlink(path) }
        let client = try Channel.open(path, server: false)
        defer { close(client) }
        for fd in [listener, client] {
            XCTAssertEqual(fcntl(fd, F_GETFD) & FD_CLOEXEC, FD_CLOEXEC)
        }
    }
}
