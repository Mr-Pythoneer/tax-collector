import Foundation
import TaxCore

/// Everything Tax Collector's screens read, as the background process last saw it.
///
/// Holds no secrets: never the guardian record, the Blackbaud feed link's token, Claude's token or the parent
/// link's keys. `settings.blackbaudURL` is always nil here; `feedLink` is the link without its query.
public struct TCState: Codable, Equatable, Sendable {
    public var tasks: [TaxTask] = []
    public var recurring: [RecurringTask] = []
    public var todos: [TodoItem] = []
    /// Proofs being checked by Claude right now.
    public var checking: Set<UUID> = []
    /// The clock-guarded time the process goes by.
    public var now = Date()
    public var dryRun = false
    public var lock = LockState()
    public var closedApps: [String] = []
    public var hasGuardian = false
    public var needsParentForGuardianSetup = false
    public var setupNeed: SetupNeed?
    public var setupError: String?
    public var settings = Settings()
    public var rewards = RewardsState()

    // Blackbaud
    public var feedIsOn = false
    /// The feed link without the part that signs you in ("host/path"), or a file's URL.
    public var feedLink: URL?
    public var feedSyncing = false
    public var feedError: String?
    public var blackbaudSignedIn = false
    public var blackbaudSignInChecked = false
    public var blackbaudLastSync: Date?
    public var canStopFeedFreely = false

    // Teams
    public var teamsSyncing = false
    public var teamsError: String?
    public var teamsSignedIn = false
    public var teamsWanted = false
    public var teamsLastSync: Date?
    /// Each Teams assignment's page, by Teams' assignment ID.
    public var teamsLinks: [String: String] = [:]
    public var canStopTeamsFreely = false

    public var details: [UUID: DetailsState] = [:]
    /// Teacher files downloading now, by URL.
    public var downloading: Set<String> = []
    public var auditorStatus = "Checking…"
    public var hasAuditorToken = false
    /// Tax Collector's own bundle ID.
    public var selfBundleID: String?
    /// Whether Tax Collector may read windows (for the checkpoint over Firefox-type browsers).
    public var accessibilityTrusted = false
    /// Where the Claude command-line tool was found, if it was.
    public var claudePath: String?
    /// The background process, so a host can let it come to the front (`TCCommand.surfacesUI`).
    public var processID: Int32 = 0
    public var parent = ParentLinkInfo()

    public init() {}
}
