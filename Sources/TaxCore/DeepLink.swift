import Foundation

/// A link other apps on this Mac (like a calendar that shows your assignments) use to open one task:
///
///     taxcollector://task/<uuid>          its details window
///     taxcollector://task/<uuid>/proof    Submit Proof for it
///     taxcollector://task/<uuid>/extend   Ask for More Time for it
///     taxcollector://task/<uuid>/guardian the guardian code prompt, then what the guardian can do with it
///
/// A link only ever opens a screen. There's deliberately no link that excuses or approves anything: those stay
/// behind the guardian code, so another app (or a web page) can't do them.
///
/// The UUID is the task's own `id`, in either case. Anything else (another scheme, a bad UUID, an unknown
/// action, more path parts, a query) isn't a link Tax Collector opens.
public struct DeepLink: Equatable, Sendable {
    public enum Action: String, Equatable, Sendable {
        case details, proof, extend, guardian
    }

    public static let scheme = "taxcollector"

    public var taskID: UUID
    public var action: Action

    public init(taskID: UUID, action: Action = .details) {
        self.taskID = taskID
        self.action = action
    }

    public init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == Self.scheme, parts.host?.lowercased() == "task",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.query == nil, parts.fragment == nil
        else { return nil }
        // "/<uuid>" or "/<uuid>/<action>". Split the encoded path, so an encoded "/" can't count as a separator.
        let path = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard (1...2).contains(path.count), let id = UUID(uuidString: String(path[path.startIndex])) else { return nil }
        if path.count == 1 {
            self.init(taskID: id)
        } else {
            guard let action = Action(rawValue: String(path[path.startIndex + 1])), action != .details else { return nil }
            self.init(taskID: id, action: action)
        }
    }

    public init?(string: String) {
        guard let url = URL(string: string) else { return nil }
        self.init(url)
    }

    /// The usual way to write this link: a lowercase UUID, and no action part for the details window.
    public var url: URL {
        let base = "\(Self.scheme)://task/\(taskID.uuidString.lowercased())"
        return URL(string: action == .details ? base : "\(base)/\(action.rawValue)")!
    }
}
