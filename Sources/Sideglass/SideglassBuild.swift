import Foundation

enum SideglassBuild {
    static let isDebugBundle = Bundle.main.object(forInfoDictionaryKey: "SideglassHandDiagnostics") as? Bool == true

    static var showsHandDiagnostics: Bool {
        #if DEBUG
        true
        #else
        isDebugBundle
        #endif
    }
}
