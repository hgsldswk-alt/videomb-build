
import Foundation

enum Launch {
    static let freePeriod = false
    #if DEBUG
    static let seeded = ProcessInfo.processInfo.arguments.contains("-seed")
    static let shots = seeded && ProcessInfo.processInfo.arguments.contains("-store-shots")
    #else
    static let seeded = false
    static let shots = false
    #endif
}
