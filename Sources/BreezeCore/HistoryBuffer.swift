import Foundation

public struct HistoryBuffer<Element> {
    private var slots: [Element?]
    private var next = 0
    public private(set) var count = 0
    public init(capacity: Int = 610) {
        precondition(capacity > 0)
        slots = Array(repeating: nil, count: capacity)
    }
    public mutating func append(_ value: Element) {
        slots[next] = value
        next = (next + 1) % slots.count
        count = min(slots.count, count + 1)
    }
    public var last: Element? { slots[(slots.count + next - 1) % slots.count] }
    public func recent(while keep: (Element) -> Bool) -> [Element] {
        var result = [Element]()
        for i in 0..<count {
            guard let item = slots[(slots.count + next - i - 1) % slots.count], keep(item) else { break }
            result.append(item)
        }
        result.reverse()
        return result
    }
}

public enum Degrees: String, CaseIterable {
    case celsius = "°C", fahrenheit = "°F"
    public func display(_ c: Double) -> Double { self == .celsius ? c : c * 1.8 + 32 }
    public func reading(_ c: Double, decimals: Bool = false) -> String {
        let value = display(c)
        return decimals ? String(format: "%.1f", value) : String(Int(value.rounded()))
    }
    public func whole(_ c: Int) -> Int { Int(display(Double(c)).rounded()) }
    public func stored(_ value: Int) -> Int {
        self == .celsius ? value : Int(((Double(value) - 32) / 1.8).rounded())
    }
}
