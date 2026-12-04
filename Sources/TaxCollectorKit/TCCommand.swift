import Foundation
import TaxCore

/// One thing a screen asks the background process to do. The process does all the writing; a screen never touches
/// Tax Collector's files.
public enum TCCommand: Codable, Equatable, Sendable {
    // Tasks
    case addTask(title: String, details: String, due: Date)
    case addRecurring(title: String, details: String, unit: RepeatUnit, interval: Int, weekdays: Set<Int>,
                      minuteOfDay: Int, startDate: Date?)
    case stopRepeating(seriesID: UUID)
    /// `guardian`: the guardian code was typed, so a locked-in task may change (needs a live token).
    case saveEdit(TaxTask, guardian: Bool)
    case delete(UUID, guardian: Bool)
    /// Files are paths on this Mac; Tax Collector copies them into its own folder.
    case submitProof(taskID: UUID, note: String, files: [String])
    case recheck(taskID: UUID, submissionID: UUID)
    case cancelCheck(taskID: UUID, submissionID: UUID)
    case requestExtension(taskID: UUID, hours: Int, reason: String)
    case setChecklistItem(taskID: UUID, item: UUID, done: Bool)
    case confirmLastCheck(UUID)
    case markInSchool(UUID)

    // Claude
    case saveAuditorToken(String)
    case refreshAuditorStatus
    /// Shows macOS's Accessibility prompt for Tax Collector (for watching Firefox-type browsers).
    case askForAccessibility

    // Blackbaud
    case checkFeed(String)
    case startFeed(URL)
    case stopFeed(guardian: Bool)
    case setAllDayDue(minutes: Int)
    case syncFeed
    case blackbaudSignIn
    case blackbaudSignOut
    case loadDetails(UUID, force: Bool)
    case openAttachment(AssignmentDetails.Attachment, taskID: UUID)
    /// Opens a link the way Tax Collector does: during a lock, in an allowed browser.
    case open(URL)

    // Teams
    case turnOnTeams
    case syncTeams
    case stopTeams(guardian: Bool)
    case teamsSignIn
    case teamsSignOut

    // Setup
    case finishSetup
    /// Brings up Tax Collector's own lock window (it's shown by the background process).
    case showLockWindow
    case setupGuardian(code: String)
    case readLog

    // Guardian
    /// Checks the code. When it's right the reply carries a token that the privileged commands need.
    case checkGuardian(String)
    /// Forgets a token early (the guardian closed the panel).
    case endGuardianSession(token: String)
    case unlock(hours: Double)
    case endUnlock
    case backToNormal
    case excuse(UUID)
    case approveLatestProof(UUID)
    case setPenalty(minutes: Int)
    case setExtensionsEnabled(Bool)
    case allowApp(bundleID: String)
    case disallowApp(bundleID: String)
    case blockApp(AppRef)
    case unblockApp(String)
    case changeGuardianCode(String)
    case resetClockGuard
    case uninstall

    // Rewards
    case buyTime(credits: Double)
    case buyTimeAndSignIn(credits: Double)
    case signIn
    case signOut
    case addSite(String)
    case addApp(id: String, name: String)
    case removeWatch(UUID, guardian: Bool)
    case keepWatching(UUID)
    case askPass(itemID: UUID, taskID: UUID, reason: String)
    case addWish(name: String, realPrice: String, note: String)
    case priceWish(UUID)
    case buyWish(UUID)
    case deleteWish(UUID)
    case submitGrade(file: String, note: String)
    case setWishPrice(UUID, credits: Double)
    case settleWish(UUID, given: Bool)
    case adjustCredits(Double, note: String)
    case setDollarsPerCredit(Double)
    case setEarnRate(Double)

    // To-do
    case addTodo(String, under: UUID?)
    case setTodoDone(UUID, Bool)
    case renameTodo(UUID, String)
    case removeTodo(UUID)
    case clearDoneTodos

    // Parent link
    case parentSetUp(server: String, setupCode: String)
    case parentUnlink
    case parentRemoveDevice(String)
    case parentStartPairing
    case parentCancelPairing
    /// Carries the guardian code itself, which the process checks (with its cooldown).
    case parentApprovePairing(guardianCode: String)

    /// Whether the background process brings something to the front for it: a sign-in window, the lock window,
    /// a browser or a teacher's file, or macOS's Accessibility prompt. A host app that's in front has to let
    /// Tax Collector come forward first (`TCClient.willSurfaceUI`); since macOS 14 an app in the background
    /// can't take the front by itself, so it would land behind the host.
    public var surfacesUI: Bool {
        switch self {
        case .blackbaudSignIn, .teamsSignIn, .turnOnTeams, .showLockWindow, .open, .openAttachment, .askForAccessibility:
            return true
        default:
            return false
        }
    }

    /// Who may send it.
    public var access: TCAccess {
        switch self {
        case let .saveEdit(_, guardian), let .delete(_, guardian), let .stopFeed(guardian), let .stopTeams(guardian),
             let .removeWatch(_, guardian):
            return guardian ? .guardian : .anyone
        case .unlock, .endUnlock, .backToNormal, .excuse, .approveLatestProof, .setPenalty, .setExtensionsEnabled,
             .allowApp, .disallowApp, .blockApp, .unblockApp, .changeGuardianCode, .resetClockGuard, .uninstall,
             .setWishPrice, .settleWish, .adjustCredits, .setDollarsPerCredit, .setEarnRate,
             .parentSetUp, .parentUnlink, .parentRemoveDevice, .parentStartPairing:
            return .guardian
        case .setupGuardian:
            return .firstSetup
        default:
            return .anyone
        }
    }
}

public enum TCAccess: Equatable, Sendable {
    case anyone
    /// Needs a live token from a right guardian code.
    case guardian
    /// Only while no guardian code is set and no parent's phone has to set it.
    case firstSetup

    /// Whether the process should do it.
    public static func allows(_ command: TCCommand, tokenIsLive: Bool, hasGuardian: Bool,
                              needsParentForGuardianSetup: Bool) -> Bool {
        switch command.access {
        case .anyone: return true
        case .guardian: return tokenIsLive
        case .firstSetup: return !hasGuardian && !needsParentForGuardianSetup
        }
    }
}

/// The process's answer to a command.
public enum TCReply: Codable, Equatable, Sendable {
    case ok
    /// Not allowed: no live guardian token, or not now.
    case refused(String)
    case edit(EditResult)
    /// nil means it worked; otherwise why not.
    case message(String?)
    case id(UUID?)
    case guardian(GuardianCheck, token: String?)
    case feed(FeedCheck)
    case removal(Rewards.RemoveResult?)
    case text(String)

    public static let notAllowed = TCReply.refused("Type the guardian code again.")
}

/// A reply and the state right after the command, so a screen sees its change at once.
public struct TCResponse: Codable, Equatable, Sendable {
    public var reply: TCReply
    public var state: TCState?
    public init(reply: TCReply, state: TCState?) {
        self.reply = reply
        self.state = state
    }
}

/// Tokens handed out for a right guardian code. They live 15 minutes and only in memory, so a restart drops them.
public struct GuardianTokens: Sendable {
    public static let lifetime: TimeInterval = 15 * 60
    private var expiry: [String: Date] = [:]

    public init() {}

    public mutating func issue(now: Date) -> String {
        prune(now: now)
        var bytes = [UInt8](repeating: 0, count: 32)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        expiry[token] = now.addingTimeInterval(Self.lifetime)
        return token
    }

    public func isLive(_ token: String?, now: Date) -> Bool {
        guard let token, let until = expiry[token] else { return false }
        return now < until
    }

    public mutating func revoke(_ token: String) { expiry[token] = nil }
    public mutating func revokeAll() { expiry = [:] }

    private mutating func prune(now: Date) { expiry = expiry.filter { $0.value > now } }
}

public enum TCCodec {
    public static func encode<T: Encodable>(_ value: T) -> Data {
        (try? PropertyListEncoder.binary.encode(value)) ?? Data()
    }
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? PropertyListDecoder().decode(type, from: data)
    }
}

extension PropertyListEncoder {
    static var binary: PropertyListEncoder {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        return e
    }
}
