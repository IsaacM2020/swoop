import Foundation

/// Tests only: Swoop works on one hidden test window instead of the front app, and its keys and addresses go to that window alone.
/// Off unless SWOOP_RIG holds the window's process number.
enum Rig {
    static let pid: Int? = ProcessInfo.processInfo.environment["SWOOP_RIG"].flatMap(Int.init)
    static func go(_ url: String) { if let p = pid { DistributedNotificationCenter.default().postNotificationName(.init("swoop.rig.\(p)"), object: url, userInfo: nil, deliverImmediately: true) } }
}
