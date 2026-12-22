import XCTest
@testable import BreezeCore

final class MiniTests: XCTestCase {
    let mini = Hardware.mini
    let keys = "TH0x Tm0p Tm1p Tp0m Tp0q Tp0v Tp2Q Tp2T Tp2W Tg04 Tg05 Tg0K Tg0L Tg0X Tg0Y Tg0j Tg0k Tg0y Tg0z Tg1E Tg1F Tg1U Tg1V Tg1c Tg1d Tg1k Tg1l Tg0d Tg0e"
    let fan = Fan(id: 0, actual: 999, low: 1000, high: 4900, manual: false)

    func testModeChangesAfterStaleAutomaticRead() {
        var tick = 0
        XCTAssertTrue(MiniMode.confirm(manual: true, read: { tick < 9 ? 0 : 1 }, pause: { tick += 1 }))
        XCTAssertEqual(tick, 11)
        tick = 0
        var releases = 0
        let restored = MiniMode.confirm(manual: false, read: {
            tick < 6 || releases >= 2 ? 0 : 1
        }, pause: { tick += 1 }, release: { releases += 1 })
        XCTAssertTrue(restored)
        XCTAssertEqual(releases, 2)
        XCTAssertGreaterThanOrEqual(tick, 38)
    }

    func testModeConfirmationFailsClosed() {
        XCTAssertFalse(MiniMode.confirm(manual: false, read: { 1 }, pause: {}))
        XCTAssertFalse(MiniMode.confirm(manual: true, read: { 0 }, pause: {}))
        XCTAssertFalse(MiniMode.confirm(manual: false, read: { nil }, pause: {}))
        var tick = 0
        XCTAssertFalse(MiniMode.confirm(manual: false, read: { tick % 20 == 19 ? 1 : 0 }, pause: { tick += 1 }))
    }

    func testExactHardwareAndMode() {
        XCTAssertEqual(Hardware(rawValue: "Mac16,11"), mini)
        XCTAssertNil(Hardware(rawValue: "Mac16,10"))
        XCTAssertEqual(mini.modeKey(0), "F0Md")
        XCTAssertEqual(Hardware.notebook.modeKey(1), "F1md")
        XCTAssertTrue(mini.matches([fan], owned: false))
        XCTAssertFalse(mini.matches([fan], owned: true))
        XCTAssertFalse(mini.matches([fan,fan], owned: false))
        XCTAssertFalse(mini.matches([Fan(id: 0, actual: 1000, low: 1000, high: 4901, manual: false)], owned: false))
        XCTAssertFalse(mini.matches([Fan(id: 0, actual: 1000, low: 1000, high: 4900)], owned: false))
        XCTAssertFalse(Hardware.notebook.matches([fan], owned: false))
    }

    func testChangingBanksAndMissingSensors() throws {
        var coverage = Coverage(hardware: mini)
        let now = Date()
        let sensors = keys.split(separator: " ").compactMap { Sensor(String($0), 35) }
        func check(_ readings: [Sensor], _ state: ProcessInfo.ThermalState = .nominal) throws {
            try coverage.check(Snapshot(time: now, sensors: readings, fans: [fan]), owned: false, previous: now, thermal: state)
        }
        try check(sensors + [try XCTUnwrap(Sensor("Tp00", 80))])
        try check(sensors)
        for key in ["TH0x", "Tp2W", "Tm0p", "Tg04", "Tg0d"] {
            XCTAssertThrowsError(try check(sensors.filter { $0.id != key }))
        }
        XCTAssertThrowsError(try check(sensors.filter { $0.group != .gpu })) { error in
            XCTAssertEqual(String(describing: error), "Missing readings for GPU")
        }
        XCTAssertThrowsError(try check(sensors, .serious))
    }

    func testDemandWithoutBattery() throws {
        var regulator = Regulator()
        var readings: [Component: Double] = [.cpu: 45, .gpu: 40, .ssd: 30]
        XCTAssertNil(try regulator.step(readings, now: 0, settings: Settings(), hardware: mini))
        for c in mini.components {
            var hot = readings
            hot[c] = Double(c.suggestion.full)
            var single = Regulator()
            XCTAssertEqual(try single.step(hot, now: 1, settings: Settings(), hardware: mini), 1)
            XCTAssertEqual(single.driver, c)
        }
        readings.removeValue(forKey: .ssd)
        XCTAssertThrowsError(try regulator.step(readings, now: 1, settings: Settings(), hardware: mini))
    }

    func testSingleFanTakeoverBlastAndRelease() throws {
        var handoff = Handoff()
        handoff.begin([1800], at: 0)
        func target(_ previous: Int, _ demand: Double?, _ time: Double) throws -> [Int]? {
            try handoff.targets([fan], previous: [previous], demand: demand, cool: demand == nil, now: time)
        }
        XCTAssertEqual(try target(0, 0.1, 0), [1800])
        XCTAssertEqual(try target(1800, 0.5, 1), [2950])
        XCTAssertEqual(try target(2950, 1, 2), [4900])
        for i in 0..<15 { XCTAssertEqual(try target(4900 - i*250, nil, Double(3+i)), [4650 - i*250]) }
        XCTAssertNil(try target(1150, nil, 18))
    }
}
