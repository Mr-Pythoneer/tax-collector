import Foundation
import TaxCore

/// What typing the guardian code found.
public enum GuardianCheck: Codable, Equatable, Sendable {
    case ok
    case wrong
    case coolingDown(until: Date)
}

/// An assignment's page from Blackbaud, as far as it has loaded.
public enum DetailsState: Codable, Equatable, Sendable {
    case loading
    case loaded(AssignmentDetails)
    case failed(String, signedOut: Bool)
}

/// What's left before Tax Collector can lock anything.
public enum SetupNeed: Codable, Equatable, Sendable {
    case moveToApplications
    case runInBackground
}

public enum EditResult: Codable, Equatable, Sendable {
    case saved
    case needsGuardian
}

/// What checking a pasted feed link found, before anything is imported.
public enum FeedCheck: Codable, Equatable, Sendable {
    case ok(url: URL, upcoming: [BlackbaudAssignment], total: Int)
    case bad(String)
}

/// The parent link, as the screens show it. Never the keys.
public struct ParentLinkInfo: Codable, Equatable, Sendable {
    public enum Status: Codable, Equatable, Sendable {
        case off
        case connecting
        case online
        case offline(String)
    }

    public enum Pairing: Codable, Equatable, Sendable {
        case idle
        /// Showing the code for the parent to type into their phone.
        case waiting(code: String, expires: Date)
        /// Both screens should show `code`. The guardian code approves.
        case confirm(name: String, code: String)
        case finished(name: String)
        case failed(String)
    }

    /// A paired phone: its name only.
    public struct Device: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var name: String
        public var pairedAt: Int64
        public init(id: String, name: String, pairedAt: Int64) {
            self.id = id
            self.name = name
            self.pairedAt = pairedAt
        }
    }

    public var isConfigured: Bool
    public var serverURL: String
    public var devices: [Device]
    public var status: Status
    public var pairing: Pairing

    public init(isConfigured: Bool = false, serverURL: String = "", devices: [Device] = [], status: Status = .off,
                pairing: Pairing = .idle) {
        self.isConfigured = isConfigured
        self.serverURL = serverURL
        self.devices = devices
        self.status = status
        self.pairing = pairing
    }
}
