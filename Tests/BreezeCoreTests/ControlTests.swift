import XCTest
@testable import BreezeCore

final class ControlTests: XCTestCase {
    var engine = Regulator()
    var settings = Settings()
    func step(_ t: Double, cpu: Double = 45, gpu: Double = 39, ssd: Double = 34, battery: Double = 33) throws -> Double? {
        try engine.step([.cpu:cpu,.gpu:gpu,.ssd:ssd,.battery:battery], now:t, settings:settings)
    }
    func testRiseHoldAndCooldown() throws {
        XCTAssertNil(try step(0))
        let peak = try XCTUnwrap(step(2,cpu:85))
        XCTAssertGreaterThan(peak, 0.65)
        XCTAssertEqual(try step(5),peak)
        XCTAssertEqual(try step(7),peak)
        let falling = try XCTUnwrap(step(9))
        XCTAssertLessThan(falling,peak)
        XCTAssertGreaterThan(falling,0.50)
        XCTAssertGreaterThan(try XCTUnwrap(step(11,gpu:84)),falling)
    }
    func testTemperatureColorsUseEachConfiguredBoundary() {
        for curve in Component.controlled.map(\.suggestion) + [Curve(start: 58, full: 82)] {
            let start = Double(curve.start), full = Double(curve.full)
            XCTAssertNil(curve.level(at: nil))
            XCTAssertNil(curve.level(at: .nan))
            XCTAssertEqual(curve.level(at: start - 0.1), .below)
            XCTAssertEqual(curve.level(at: start), .cooling)
            XCTAssertEqual(curve.level(at: full - 0.1), .cooling)
            XCTAssertEqual(curve.level(at: full), .full)
            XCTAssertEqual(curve.level(at: full + 1), .full)
        }
    }

    func testIndependentDemand() throws {
        XCTAssertEqual(try step(0,cpu:66,gpu:70,ssd:60,battery:38),0.75)
        XCTAssertEqual(try step(1,battery:44),1)
        XCTAssertEqual(try step(2,ssd:65),1)
        XCTAssertEqual(try step(3,gpu:85),1)
        XCTAssertEqual(try step(4,cpu:90),1)
    }
    func testHysteresisAndRelease() throws {
        settings.hold = 0
        settings.fall = 1
        XCTAssertNil(try step(0,cpu:57))
        XCTAssertNotNil(try step(2,cpu:60))
        XCTAssertNotNil(try step(6,cpu:56))
        XCTAssertNil(try step(10,cpu:54))
    }
    func testInvalid() throws {
        XCTAssertThrowsError(try step(0,ssd:.nan))
        XCTAssertNil(try step(1))
        XCTAssertThrowsError(try step(8))
        settings.curves[.gpu]?.full = 150
        XCTAssertThrowsError(try step(2))
        XCTAssertThrowsError(try engine.step([:], now:3, settings:Settings()))
    }
    func testFans() {
        let a = Fan(id:0, actual:nil, low:2000, high:8400)
        let b = Fan(id:1, actual:0, low:2000, high:9072)
        XCTAssertNil(a.actual)
        XCTAssertEqual(b.actual,0)
        XCTAssertEqual(a.rpm(0.5),5200)
        XCTAssertEqual(b.rpm(0.5),5536)
        XCTAssertEqual(b.rpm(1.2),9072)
        XCTAssertEqual(b.rpm(0),2000)
        XCTAssertNil(b.rpm(nil))
        XCTAssertNil(Fan(id:1,actual:10,low:2000,high:nil).rpm(0.4))
    }
    func testSelection() {
        let s = Snapshot(time: Date(), sensors: [Sensor("Tp00", 60), Sensor("Tg00", 72),
            Sensor("Ts0P", 75), Sensor("TMx0", 130), Sensor("Tg01", .infinity),
            Sensor("TH0x", 37), Sensor("TB1T", 35), Sensor("Ts0O", 80)].compactMap { $0 }, fans: [])
        XCTAssertEqual(s.sensors.count,6)
        XCTAssertEqual(s.hottest()?.id,"Tg00")
        XCTAssertEqual(s.hottest(.cpu)?.id,"Tp00")
        XCTAssertEqual(s.hottest(.other)?.id,"Ts0O")
        XCTAssertEqual(s.temperatures[.ssd],37)
        XCTAssertEqual(s.temperatures[.battery],35)
        XCTAssertNil(s.fastest)
    }
    func testDecoding() {
        XCTAssertEqual(SMCValue(key:"test",type:"flt ",bytes:[0,0,128,63]).double,1)
        XCTAssertEqual(SMCValue(key:"test",type:"sp78",bytes:[44,128]).double,44.5)
        XCTAssertNil(SMCValue(key:"test",type:"flt ",bytes:[]).double)
    }
    func testSession() throws {
        let path = "/tmp/breeze-test-" + UUID().uuidString
        let server = try Channel.open(path, server:true)
        defer { close(server); unlink(path) }
        let client = try Channel.open(path, server:false)
        defer { close(client) }
        let conn = accept(server,nil,nil)
        defer { close(conn) }
        XCTAssertEqual(Channel.peerPID(client),getpid())
        let data = try JSONEncoder().encode(Request(.curves,settings))
        XCTAssertLessThan(data.count,2048)
        XCTAssertEqual(try JSONDecoder().decode(Request.self,from:data).settings,settings)
    }
}
