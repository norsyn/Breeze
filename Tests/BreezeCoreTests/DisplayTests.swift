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

extension DisplayTests {
    func testReadingPrecision() {
        XCTAssertEqual(Degrees.celsius.reading(41.5), "42")
        XCTAssertEqual(Degrees.celsius.reading(41, decimals: true), "41.0")
        XCTAssertEqual(Degrees.fahrenheit.reading(40.3), "105")
        XCTAssertEqual(Degrees.fahrenheit.reading(40.3, decimals: true), "104.5")
    }

    func testDelayedPlayback() throws {
        let origin = Date(timeIntervalSinceReferenceDate: 0)
        func sample(_ second: Double, _ temp: Double, _ rpm: Double?) -> DisplayFrame {
            DisplayFrame(Snapshot(time: origin.addingTimeInterval(second),
                                  sensors: [Sensor("Tp00", temp)!],
                                  fans: [Fan(id: 0, actual: rpm, low: 2000, high: 8400, manual: false)]))
        }
        let frames = [sample(0, 50, 2000), sample(2, 56, 3200), sample(4, 52, 2400)]
        for step in 0...60 {
            let now = origin.addingTimeInterval(2 + Double(step) / 30)
            let point = try XCTUnwrap(DisplayFrame.playback(frames, at: now).last)
            XCTAssertEqual(try XCTUnwrap(point.speed(0)), 2000 + Double(step)*20, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(point.levels[.cpu]), 50 + Double(step)/10, accuracy: 0.001)
        }
        XCTAssertEqual(DisplayFrame.playback(frames, at: origin).count, 1)
        XCTAssertEqual(DisplayFrame.playback(frames, at: origin.addingTimeInterval(10)).last?.speed(0), 2400)
        let fast = [frames[0], sample(0.5, 52, nil), frames[1], frames[2]]
        let point = DisplayFrame.playback(fast, at: origin.addingTimeInterval(3.25)).last
        XCTAssertNil(point?.speed(0))
        XCTAssertEqual(point?.levels[.cpu], 54)
    }
}
