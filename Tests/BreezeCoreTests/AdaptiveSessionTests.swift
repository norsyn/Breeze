import XCTest
@testable import BreezeCore

final class AdaptiveSessionTests: XCTestCase {
    func testRepeatedCoolingAndAutomaticHandoff() throws {
        let fan = Fan(id: 0, actual: 1000, low: 1000, high: 4900, manual: false)
        let frame = Snapshot(time: Date(), sensors: [], fans: [fan])
        var regulator = Regulator()
        var handoff = Handoff()
        var prior = [0]
        var owned = false
        var now = 0.0
        func sample(_ cpu: Double) throws -> Update {
            now += 1
            let demand = try regulator.step([.cpu:cpu, .gpu:30, .ssd:21], now: now, settings: Settings(), hardware: .mini)
            if demand != nil && !owned {
                handoff.begin([1000], at: now)
                owned = true
            }
            if owned {
                let targets = try handoff.targets([fan], previous: prior, demand: demand, cool: regulator.belowStart, now: now)
                prior = targets ?? [0]
                owned = targets != nil
            }
            return Update(frame, owned: owned, regulator: regulator, demand: demand)
        }
        for _ in 0..<10 {
            XCTAssertEqual(try sample(40).phase, .idle)
            let warm = try sample(70)
            XCTAssertEqual(warm.phase, .adaptive)
            XCTAssertTrue(warm.phaseDetail.contains("CPU"))
            XCTAssertGreaterThan(prior[0], 1000)
            XCTAssertEqual(try sample(40).phase, .cooldown)
            for _ in 0..<55 { _ = try sample(40) }
            XCTAssertEqual(try sample(40).phase, .idle)
            XCTAssertFalse(owned)
        }
    }

    func testConfirmedAutomaticRequiresFullInterval() {
        let start = ProcessInfo.processInfo.systemUptime
        var samples = 0
        XCTAssertTrue(MiniMode.confirm(manual: false, read: { samples += 1; return 0 },
                                       pause: { MiniMode.wait(milliseconds: 50) }))
        XCTAssertEqual(samples, 31)
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - start, 1.5)
    }
}
