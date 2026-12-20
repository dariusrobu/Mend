import Foundation

enum HairlineLog {
    static var url: URL { Diagnostics.url }

    static func record(_ message: String) {
        Diagnostics.log("HAIRLINE \(message)")
    }
}
