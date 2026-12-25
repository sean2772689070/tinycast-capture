import Foundation

struct CaptureRequest: Equatable {
    enum Destination: String, CaseIterable { case pointer, primary }
    enum Completion: String, CaseIterable { case copy, save, pin }

    var selectDisplay = false
    var destination = Destination.pointer
    var showsMagnifier = true
    var completion = Completion.copy

    static func load(from defaults: UserDefaults = .standard) -> Self {
        Self(destination: Destination(rawValue: defaults.string(forKey: "captureDisplay") ?? "") ?? .pointer,
             showsMagnifier: defaults.object(forKey: "captureMagnifier") as? Bool ?? true,
             completion: Completion(rawValue: defaults.string(forKey: "captureCompletion") ?? "") ?? .copy)
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(destination.rawValue, forKey: "captureDisplay")
        defaults.set(showsMagnifier, forKey: "captureMagnifier")
        defaults.set(completion.rawValue, forKey: "captureCompletion")
    }
}

enum CaptureLink {
    case capture(fullDisplay: Bool)
    case settings

    init?(url: URL) {
        guard let address = URLComponents(url: url, resolvingAgainstBaseURL: false),
              address.scheme == "tinycast-capture", address.path.isEmpty,
              address.user == nil, address.password == nil, address.port == nil else { return nil }
        switch address.host {
        case "capture":
            self = .capture(fullDisplay: address.queryItems?.contains { $0.name == "mode" && $0.value == "display" } ?? false)
        case "settings":
            self = .settings
        default:
            return nil
        }
    }
}
