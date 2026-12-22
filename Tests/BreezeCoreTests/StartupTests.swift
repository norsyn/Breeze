import XCTest
@testable import BreezeCore

final class StartupTests: XCTestCase {
    private let suite = "BreezeTests." + UUID().uuidString
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private let fans = [Fan(id: 0, actual: 0, low: 2000, high: 8400, manual: false),
                        Fan(id: 1, actual: 0, low: 2000, high: 9072, manual: false)]
    private let sensors = ["Tp00", "Tm00", "Tg0U", "TH0x", "TB0T"].compactMap { Sensor($0, 40) }

    func testNotebookRetainsSystemDefaultAndRequiresOptIn() {
        let startup = Startup(defaults: defaults, hardware: .notebook)
        let frame = Snapshot(time: Date(), sensors: sensors, fans: fans)
        XCTAssertFalse(startup.remember)
        startup.record(.curves)
        XCTAssertFalse(startup.shouldResume(frame, now: Date(), thermal: .nominal))
        startup.remember = true
        XCTAssertTrue(startup.shouldResume(frame, now: Date(), thermal: .nominal))
        XCTAssertFalse(startup.shouldResume(frame, now: Date(), thermal: .serious))
        XCTAssertFalse(startup.shouldResume(frame, now: Date().addingTimeInterval(10), thermal: .nominal))
        XCTAssertFalse(Startup(defaults: defaults, hardware: nil).shouldResume(frame, now: Date(), thermal: .nominal))
        let incomplete = Snapshot(time: Date(), sensors: Array(sensors.dropLast()), fans: fans)
        XCTAssertFalse(startup.shouldResume(incomplete, now: Date(), thermal: .nominal))
    }

    func testMiniRestoresOnlyDurableSelections() {
        let keys = "TH0x Tm0p Tm1p Tp0m Tp0q Tp0v Tp2Q Tp2T Tp2W Tg04 Tg05 Tg0K Tg0L Tg0X Tg0Y Tg0j Tg0k Tg0y Tg0z Tg1E Tg1F Tg1U Tg1V Tg1c Tg1d Tg1k Tg1l Tg0d Tg0e"
        let probes = keys.split(separator: " ").compactMap { Sensor(String($0), 40) }
        let startup = Startup(defaults: defaults, hardware: .mini)
        func resumes(_ manual: Bool? = false) -> Bool {
            let fan = Fan(id: 0, actual: 1000, low: 1000, high: 4900, manual: manual)
            let frame = Snapshot(time: Date(), sensors: probes, fans: [fan])
            return Startup(defaults: defaults, hardware: .mini).shouldResume(frame, now: Date(), thermal: .nominal)
        }
        XCTAssertTrue(startup.remember)
        XCTAssertFalse(resumes())
        startup.record(.curves)
        XCTAssertTrue(resumes())
        XCTAssertFalse(resumes(true))
        XCTAssertFalse(resumes(nil))
        startup.record(.full)
        startup.record(.test)
        XCTAssertTrue(resumes())
        startup.remember = false
        XCTAssertFalse(resumes())
        startup.remember = true
        startup.record(.system)
        startup.record(.full)
        XCTAssertFalse(resumes())
    }

    func testNotebookFanLimitsAndBatteryDrivenCooling() throws {
        let hardware = Hardware.notebook
        XCTAssertEqual(hardware.modeKey(0), "F0md")
        XCTAssertEqual(hardware.modeKey(1), "F1md")
        XCTAssertTrue(hardware.matches(fans, owned: false))
        XCTAssertFalse(hardware.matches([fans[0]], owned: false))
        XCTAssertTrue(hardware.verifiedPeaks([7560,8164]))
        XCTAssertFalse(hardware.verifiedPeaks([7560,8163]))
        XCTAssertFalse(hardware.verifiedPeaks([7559,8164]))
        XCTAssertFalse(hardware.verifiedPeaks([8400]))
        XCTAssertTrue(Hardware.mini.verifiedPeaks([4410]))
        var regulator = Regulator()
        let demand = try regulator.step([.cpu: 40, .gpu: 32, .battery: 44, .ssd: 35], now: 1, settings: Settings(), hardware: hardware)
        XCTAssertEqual(regulator.driver, .battery)
        var handoff = Handoff()
        handoff.begin([0,0], at: 1)
        XCTAssertEqual(try handoff.targets(fans, previous: [0,0], demand: demand, cool: false, now: 1), [8400,9072])
    }
}
