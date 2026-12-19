import XCTest
@testable import BreezeCore

final class RecoveryTests: XCTestCase {
    let fans = [Fan(id: 0, actual: 4400, low: 2000, high: 8400, manual: false),
                Fan(id: 1, actual: 4760, low: 2000, high: 9072, manual: false)]
    let sensors = ["Tp00","Tm00","Tg0U","TH0x","TB0T","Tp01"].compactMap { Sensor($0, 40) }

    func testCoolHandoffAndRestart() throws {
        var handoff = Handoff()
        handoff.begin([4400,4760], at: 0)
        var prev = try XCTUnwrap(handoff.targets(fans, previous: [0,0], demand: 0.1, cool: false, now: 0))
        XCTAssertEqual(prev,[4400,4760])
        for i in 1...11 {
            let next = try XCTUnwrap(handoff.targets(fans, previous: prev, demand: nil, cool: true, now: Double(i)))
            for f in 0...1 { XCTAssertTrue((0...250).contains(prev[f] - next[f])) }
            prev = next
        }
        XCTAssertNil(try handoff.targets(fans, previous: prev, demand: nil, cool: true, now: 12))
        handoff.begin([2300,2400], at: 13)
        XCTAssertEqual(try handoff.targets(fans, previous: [0,0], demand: 1, cool: false, now: 13), [8400,9072])
        XCTAssertNil(try handoff.targets(fans, previous: [8400,9072], demand: nil, cool: false, now: 14))
    }

    func testFullBlastDoesNotRenewUntilModeChanges() {
        var timer = BlastTimer()
        XCTAssertFalse(timer.expired(.full, now: 10))
        XCTAssertFalse(timer.expired(.full, now: 69.9))
        XCTAssertTrue(timer.expired(.full, now: 70))
        XCTAssertTrue(timer.expired(.full, now: 100))
        XCTAssertFalse(timer.expired(.system, now: 101))
        XCTAssertFalse(timer.expired(.full, now: 102))
    }

    func testMissingProbeCompetingControllerAndThermalPressure() throws {
        var coverage = Coverage()
        let now = Date()
        let frame = Snapshot(time: now, sensors: sensors, fans: fans)
        try coverage.check(frame, owned: false, previous: now, thermal: .nominal)
        let missing = Snapshot(time: now, sensors: Array(sensors.dropLast()), fans: fans)
        XCTAssertThrowsError(try coverage.check(missing, owned: false, previous: now, thermal: .nominal))
        XCTAssertThrowsError(try coverage.check(frame, owned: true, previous: now, thermal: .nominal))
        XCTAssertThrowsError(try coverage.check(frame, owned: false, previous: now, thermal: .serious))
        XCTAssertThrowsError(try coverage.check(frame, owned: false, previous: now, thermal: .critical))
    }

    func testSleepGapRequiresFreshSession() throws {
        var coverage = Coverage()
        let now = Date()
        let frame = Snapshot(time: now, sensors: sensors, fans: fans)
        XCTAssertThrowsError(try coverage.check(frame, owned: false, previous: now.addingTimeInterval(-60), thermal: .nominal))
        var fresh = Coverage()
        try fresh.check(frame, owned: false, previous: now, thermal: .nominal)
    }

    func testWorkerDeathAndFailedRecovery() throws {
        var watchdog = Watchdog()
        var attempts = 0
        try watchdog.recover { attempts += 1; return false }
        XCTAssertEqual(attempts, 0)
        watchdog.heartbeat(1)
        XCTAssertThrowsError(try watchdog.recover { attempts += 1; return false })
        try watchdog.recover { attempts += 1; return true }
        watchdog.heartbeat(0)
        try watchdog.recover { attempts += 1; return false }
        XCTAssertEqual(attempts, 2)
    }

    func testAbruptClientDisconnect() throws {
        var ends: [Int32] = [-1,-1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends), 0)
        defer { close(ends[1]) }
        close(ends[0])
        var byte: UInt8 = 0
        XCTAssertEqual(recv(ends[1], &byte, 1, 0), 0)
    }

    func testSplitTelemetryAndCorruptData() throws {
        let frame = Snapshot(time: Date(), sensors: sensors, fans: fans)
        var buffer = ResponseBuffer()
        let data = Array(try JSONEncoder().encode(Update(frame, owned: false, regulator: Regulator(), demand: nil))) + [10]
        XCTAssertNil(try buffer.consume(data.prefix(32)))
        let update = try XCTUnwrap(buffer.consume(data.dropFirst(32)))
        XCTAssertEqual(update.sample.temperatures, frame.temperatures)
        XCTAssertEqual(update.sample.fans[1].limits, fans[1].limits)
        XCTAssertFalse(update.owned)
        XCTAssertThrowsError(try buffer.consume([0,10]))
        XCTAssertThrowsError(try buffer.consume(Array(repeating: 0, count: 65537)[...]))
    }

    func testFixedHistoryAndUnits() {
        var history = HistoryBuffer<Int>(capacity: 3)
        for i in 0...500 { history.append(i) }
        XCTAssertEqual(history.last,500)
        XCTAssertEqual(history.recent { _ in true }, [498,499,500])
        XCTAssertEqual(history.recent { $0 >= 499 }, [499,500])
        for unit in Degrees.allCases {
            for t in 30...95 { XCTAssertEqual(unit.stored(unit.whole(t)), t) }
        }
    }
}
