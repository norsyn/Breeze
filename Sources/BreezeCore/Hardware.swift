import Foundation

public enum Hardware: String {
    case mini = "Mac16,11"
    case notebook = "Mac17,13"

    public static let current = Hardware(rawValue: modelID())

    public var limits: [ClosedRange<Double>] {
        self == .mini ? [1000...4900] : [2000...8400, 2000...9072]
    }

    public var components: [Component] {
        self == .mini ? [.cpu, .gpu, .ssd] : Component.controlled
    }

    public func modeKey(_ index: Int) -> String {
        "F\(index)" + (self == .mini ? "Md" : "md")
    }

    public func verifiedPeaks(_ peaks: [Int]) -> Bool {
        peaks.count == limits.count && limits.indices.allSatisfy {
            peaks[$0] >= Int(limits[$0].upperBound * 0.9)
        }
    }

    public func matches(_ fans: [Fan], owned: Bool) -> Bool {
        fans.count == limits.count && fans.enumerated().allSatisfy { i, fan in
            fan.id == i && fan.limits == limits[i] && fan.manual == owned && fan.actual != nil
        }
    }
}
