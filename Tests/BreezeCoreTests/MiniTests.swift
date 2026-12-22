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

extension MiniTests {
    private func gpuFrame(_ missing: Set<String>, manual: Bool = false) -> Snapshot {
        let ids = (keys + " Tg0R Tg0S").split(separator: " ").map(String.init)
        let readings = ids.filter { !missing.contains($0) }.compactMap { Sensor($0, 40) }
        return Snapshot(time: Date(), sensors: readings,
                        fans: [Fan(id: 0, actual: 1250, low: 1000, high: 4900, manual: manual)])
    }

    func testGPUInterruptionReleasesAndNeedsTwoFreshFrames() throws {
        var coverage = Coverage(hardware: mini)
        func decide(_ missing: Set<String>, _ t: Double, owned: Bool = false) throws -> Coverage.Decision {
            try coverage.decision(gpuFrame(missing, manual: owned), owned: owned, previous: Date(),
                                  thermal: .nominal, mode: .curves, now: t)
        }
        XCTAssertEqual(try decide([], 0), .ready)
        XCTAssertEqual(try decide(["Tg1k","Tg1l"], 1, owned: true), .releaseToSystem)
        XCTAssertEqual(try decide([], 3), .releaseToSystem)
        XCTAssertEqual(try decide(["Tg1l"], 4), .releaseToSystem)
        XCTAssertEqual(try decide([], 5), .releaseToSystem)
        XCTAssertEqual(try decide([], 6), .ready)
        XCTAssertEqual(try decide(["Tg1k"], 20), .releaseToSystem)
        XCTAssertEqual(try decide(["Tg1l"], 29), .releaseToSystem)
        XCTAssertThrowsError(try decide([], 30))
    }

    func testGPUInterruptionCannotMaskOtherFaults() throws {
        var coverage = Coverage(hardware: mini)
        func check(_ missing: Set<String>, _ mode: Mode = .curves, thermal: ProcessInfo.ThermalState = .nominal) throws {
            _ = try coverage.decision(gpuFrame(missing), owned: false, previous: Date(),
                                      thermal: thermal, mode: mode, now: 1)
        }
        for mode in [Mode.full,.test,.system] { XCTAssertThrowsError(try check(["Tg1k"], mode)) }
        for id in ["TH0x","Tp2W","Tg04","Tg0R"] { XCTAssertThrowsError(try check(["Tg1k","Tg1l",id])) }
        XCTAssertThrowsError(try check(["Tg1l"], thermal: .serious))
        try check(["Tg1l"])
        XCTAssertThrowsError(try check([], .full))
    }

    func testSecondGPUBankCanRecoverButMixedFaultsStop() throws {
        for gap in [["Tg1c"], ["Tg1d"], ["Tg1c","Tg1d"]] {
            var coverage = Coverage(hardware: mini)
            for (t, expected) in [Coverage.Decision.releaseToSystem, .releaseToSystem, .ready].enumerated() {
                let frame = gpuFrame(t == 0 ? Set(gap) : [])
                XCTAssertEqual(try coverage.decision(frame, owned: false, previous: Date(),
                    thermal: .nominal, mode: .curves, now: Double(t)), expected)
            }
        }
        var coverage = Coverage(hardware: mini)
        XCTAssertThrowsError(try coverage.decision(gpuFrame(["Tg1c","Tg1k"]), owned: false,
            previous: Date(), thermal: .nominal, mode: .curves, now: 0))
    }

    func testGPUWaitStatusRoundTrip() throws {
        let update = Update(gpuFrame(["Tg1k"]), owned: false, regulator: Regulator(), demand: nil, waitingForGPU: true)
        let received = try JSONDecoder().decode(Update.self, from: JSONEncoder().encode(update))
        XCTAssertEqual(received.phase, .waiting)
        XCTAssertEqual(received.phaseDetail, "macOS controls fan speed")
        XCTAssertFalse(received.owned)
    }
}
