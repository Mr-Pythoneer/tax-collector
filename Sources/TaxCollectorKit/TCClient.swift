import AppKit
import Foundation
import Observation
import TaxCore

/// Tax Collector as its screens see it: a mirror of the background process's state, and its commands.
///
/// Member names match the process's own model, so the screens read the same either way. Commands that answer
/// something are `async`; the rest are sent and the new state follows. A right guardian code leaves a token here
/// that the guardian-only commands carry; `endGuardianSession()` drops it.
@MainActor
@Observable
public final class TCClient {
    public static let guardianName = "your guardian"

    // MARK: Mirrored state

    public private(set) var connected = false
    /// Whether any state has arrived yet.
    public private(set) var hasState = false
    public private(set) var tasks: [TaxTask] = []
    public private(set) var recurring: [RecurringTask] = []
    public private(set) var todos: [TodoItem] = []
    public private(set) var checking: Set<UUID> = []
    public private(set) var now = Date()
    public private(set) var dryRun = false
    public private(set) var lock = LockState()
    public private(set) var closedApps: [String] = []
    public private(set) var hasGuardian = false
    public private(set) var needsParentForGuardianSetup = false
    public private(set) var setupNeed: SetupNeed?
    public private(set) var setupError: String?
    public private(set) var settings = Settings()
    public private(set) var rewards = RewardsState()
    public private(set) var feedIsOn = false
    /// The feed link without the part that signs you in.
    public private(set) var feedURL: URL?
    public private(set) var feedSyncing = false
    public private(set) var feedError: String?
    public private(set) var blackbaudSignedIn = false
    public private(set) var blackbaudSignInChecked = false
    public private(set) var blackbaud = SyncInfo()
    public private(set) var canStopFeedFreely = false
    public private(set) var teamsSyncing = false
    public private(set) var teamsError: String?
    public private(set) var teamsSignedIn = false
    public private(set) var teamsWanted = false
    public private(set) var teams = TeamsInfo()
    public private(set) var canStopTeamsFreely = false
    public private(set) var details: [UUID: DetailsState] = [:]
    public private(set) var downloading: Set<String> = []
    public private(set) var auditorStatus = "Checking…"
    public private(set) var hasAuditorToken = false
    public private(set) var selfBundleID: String?
    public private(set) var accessibilityTrusted = false
    public private(set) var claudePath: String?
    /// The background process's ID (0 until the first state arrives). A test copy has the same bundle ID as the
    /// real one, so this is the way to name the right process.
    public private(set) var processID: Int32 = 0
    /// The parent link, with its commands.
    public let link: ParentLinkMirror

    public struct SyncInfo: Equatable, Sendable {
        public var lastSync: Date?
    }

    public struct TeamsInfo: Equatable, Sendable {
        public var lastSync: Date?
        var links: [String: String] = [:]
        /// The assignment in Teams, for an imported task.
        public func link(of task: TaxTask) -> URL? {
            guard case let .teams(id) = task.source, let raw = links[id], let url = URL(string: raw),
                  url.scheme?.lowercased() == "https" else { return nil }
            return url
        }
    }

    // MARK: Set by the host

    /// Show an assignment's details (the host decides how: a window, or a sheet).
    @ObservationIgnored public var onOpenDetails: (UUID) -> Void = { _ in }
    /// A command's reply said something went wrong that no screen asked about.
    @ObservationIgnored public var onProblem: (String) -> Void = { _ in }
    /// Called just before a command whose handling brings a window to the front (`TCCommand.surfacesUI`), so the
    /// host can let Tax Collector come forward, e.g. `NSApp.yieldActivation(to: NSRunningApplication(processIdentifier:
    /// client.processID))`.
    @ObservationIgnored public var willSurfaceUI: () -> Void = {}

    @ObservationIgnored private let transport: TCTransport
    @ObservationIgnored private var token: String?

    public init(transport: TCTransport) {
        self.transport = transport
        link = ParentLinkMirror()
        link.client = self
        transport.onState = { [weak self] in self?.apply($0) }
        transport.onConnected = { [weak self] connected in
            guard let self, self.connected != connected else { return }
            self.connected = connected
            if !connected { self.token = nil }
        }
    }

    public func start() { transport.start() }

    /// Takes in a new state, setting only what changed so screens redraw only for that.
    func apply(_ s: TCState) {
        hasState = true
        if tasks != s.tasks { tasks = s.tasks }
        if recurring != s.recurring { recurring = s.recurring }
        if todos != s.todos { todos = s.todos }
        if checking != s.checking { checking = s.checking }
        if now != s.now { now = s.now }
        if dryRun != s.dryRun { dryRun = s.dryRun }
        if lock != s.lock { lock = s.lock }
        if closedApps != s.closedApps { closedApps = s.closedApps }
        if hasGuardian != s.hasGuardian { hasGuardian = s.hasGuardian }
        if needsParentForGuardianSetup != s.needsParentForGuardianSetup { needsParentForGuardianSetup = s.needsParentForGuardianSetup }
        if setupNeed != s.setupNeed { setupNeed = s.setupNeed }
        if setupError != s.setupError { setupError = s.setupError }
        if settings != s.settings { settings = s.settings }
        if rewards != s.rewards { rewards = s.rewards }
        if feedIsOn != s.feedIsOn { feedIsOn = s.feedIsOn }
        if feedURL != s.feedLink { feedURL = s.feedLink }
        if feedSyncing != s.feedSyncing { feedSyncing = s.feedSyncing }
        if feedError != s.feedError { feedError = s.feedError }
        if blackbaudSignedIn != s.blackbaudSignedIn { blackbaudSignedIn = s.blackbaudSignedIn }
        if blackbaudSignInChecked != s.blackbaudSignInChecked { blackbaudSignInChecked = s.blackbaudSignInChecked }
        if blackbaud.lastSync != s.blackbaudLastSync { blackbaud = SyncInfo(lastSync: s.blackbaudLastSync) }
        if canStopFeedFreely != s.canStopFeedFreely { canStopFeedFreely = s.canStopFeedFreely }
        if teamsSyncing != s.teamsSyncing { teamsSyncing = s.teamsSyncing }
        if teamsError != s.teamsError { teamsError = s.teamsError }
        if teamsSignedIn != s.teamsSignedIn { teamsSignedIn = s.teamsSignedIn }
        if teamsWanted != s.teamsWanted { teamsWanted = s.teamsWanted }
        let newTeams = TeamsInfo(lastSync: s.teamsLastSync, links: s.teamsLinks)
        if teams != newTeams { teams = newTeams }
        if canStopTeamsFreely != s.canStopTeamsFreely { canStopTeamsFreely = s.canStopTeamsFreely }
        if details != s.details { details = s.details }
        if downloading != s.downloading { downloading = s.downloading }
        if auditorStatus != s.auditorStatus { auditorStatus = s.auditorStatus }
        if hasAuditorToken != s.hasAuditorToken { hasAuditorToken = s.hasAuditorToken }
        if selfBundleID != s.selfBundleID { selfBundleID = s.selfBundleID }
        if accessibilityTrusted != s.accessibilityTrusted { accessibilityTrusted = s.accessibilityTrusted }
        if claudePath != s.claudePath { claudePath = s.claudePath }
        if processID != s.processID { processID = s.processID }
        link.apply(s.parent)
    }

    // MARK: Sending

    /// Sends a command and waits for the answer. nil when Tax Collector isn't running.
    @discardableResult
    public func run(_ command: TCCommand) async -> TCReply? {
        let needsToken = command.access == .guardian
        if command.surfacesUI { willSurfaceUI() }
        guard let response = await transport.send(command, token: needsToken ? token : nil) else {
            onProblem("Tax Collector isn't running.")
            return nil
        }
        if let state = response.state { apply(state) }
        if case let .refused(why) = response.reply {
            if needsToken { token = nil }
            onProblem(why)
        }
        return response.reply
    }

    /// Sends a command without waiting.
    public func fire(_ command: TCCommand) {
        Task { await run(command) }
    }

    private func message(_ command: TCCommand) async -> String? {
        switch await run(command) {
        case let .message(text)?: return text
        case let .refused(why)?: return why
        case nil: return "Tax Collector isn't running."
        default: return nil
        }
    }

    private func edit(_ command: TCCommand) async -> EditResult {
        if case let .edit(result)? = await run(command) { return result }
        return .needsGuardian
    }

    private func newID(_ command: TCCommand) async -> UUID? {
        if case let .id(id)? = await run(command) { return id }
        return nil
    }

    // MARK: Queries (worked out here, from the mirrored state)

    public var pendingTasks: [TaxTask] {
        tasks.filter { $0.isPending || LockPolicy.isInPenalty($0, now: now) }.sorted { $0.dueDate < $1.dueDate }
    }

    public var settledTasks: [TaxTask] {
        tasks.filter { !$0.isPending && !LockPolicy.isInPenalty($0, now: now) }.sorted { $0.dueDate > $1.dueDate }
    }

    public var nextDue: TaxTask? { tasks.filter(\.isPending).min { $0.dueDate < $1.dueDate } }
    public func task(_ id: UUID) -> TaxTask? { tasks.first { $0.id == id } }
    public func isFrozen(_ task: TaxTask) -> Bool { LockPolicy.isFrozen(task, now: now) }
    public func series(of task: TaxTask) -> RecurringTask? {
        task.seriesID.flatMap { id in recurring.first { $0.id == id } }
    }
    public func latestProof(_ taskID: UUID) -> ProofSubmission? { task(taskID)?.proofs.last }
    public func latestExtension(_ taskID: UUID) -> Extension? { task(taskID)?.extensions?.last }
    public var importedCount: Int { tasks.filter(\.isFromBlackbaud).count }
    public var trackRecord: TrackRecord { TrackRecord.of(tasks, now: now) }
    public func extensionWhyNot(_ task: TaxTask) -> String? {
        ExtensionPolicy.whyNot(task: task, record: trackRecord, enabled: settings.extensionsEnabled, now: now)
    }
    public var teamsIsOn: Bool { settings.teamsOn }
    public var teamsImportedCount: Int { tasks.filter(\.isFromTeams).count }
    public var balance: Double { rewards.balance }
    public var freeTimeLeft: TimeInterval { rewards.freeTime.secondsLeft }
    public var isSignedIn: Bool { rewards.freeTime.isSignedIn }
    public var tasksForPasses: [TaxTask] { tasks.filter(\.isPending).sorted { $0.dueDate < $1.dueDate } }
    public var watchlist: [WatchItem] { rewards.watchlist }
    public func latestPass(itemID: UUID) -> ResearchPass? { rewards.passes.last { $0.itemID == itemID } }
    public func activePass(itemID: UUID) -> ResearchPass? { Rewards.activePass(for: itemID, state: rewards, now: now) }
    /// Whether a right guardian code was typed here recently (the process still checks the token).
    public var hasGuardianSession: Bool { token != nil }

    /// Apps running now that could be blocked or watched: not Tax Collector, not the always-allowed ones.
    public func runningApps() -> [AppRef] {
        var seen = Set<String>()
        let skip = Set([selfBundleID, Bundle.main.bundleIdentifier].compactMap { $0 })
        return NSWorkspace.shared.runningApplications.compactMap { app -> AppRef? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, !skip.contains(id),
                  !Allowlist.implicit.contains(id), seen.insert(id).inserted else { return nil }
            return AppRef(id: id, name: app.localizedName ?? id)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Where a photo taken for proof is saved before it's sent (Tax Collector copies it).
    public var snapsFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("TaxCollectorSnaps", isDirectory: true)
    }

    // MARK: Tasks

    @discardableResult
    public func addTask(title: String, details: String, due: Date) async -> UUID? {
        await newID(.addTask(title: title, details: details, due: due))
    }

    public func addRecurring(title: String, details: String, unit: RepeatUnit = .weeks, interval: Int = 1,
                             weekdays: Set<Int>, minuteOfDay: Int, startDate: Date? = nil) {
        fire(.addRecurring(title: title, details: details, unit: unit, interval: interval, weekdays: weekdays,
                           minuteOfDay: minuteOfDay, startDate: startDate))
    }

    public func stopRepeating(_ seriesID: UUID) { fire(.stopRepeating(seriesID: seriesID)) }

    public func saveEdit(_ edited: TaxTask, guardianApproved: Bool = false) async -> EditResult {
        await edit(.saveEdit(edited, guardian: guardianApproved))
    }

    public func delete(_ id: UUID, guardianApproved: Bool = false) async -> EditResult {
        await edit(.delete(id, guardian: guardianApproved))
    }

    /// Returns the new submission's ID.
    @discardableResult
    public func submitProof(taskID: UUID, note: String, files: [URL]) async -> UUID? {
        await newID(.submitProof(taskID: taskID, note: note, files: files.map(\.path)))
    }

    public func recheck(taskID: UUID, submissionID: UUID) { fire(.recheck(taskID: taskID, submissionID: submissionID)) }
    public func cancelCheck(taskID: UUID, submissionID: UUID) { fire(.cancelCheck(taskID: taskID, submissionID: submissionID)) }

    /// Returns the request's ID.
    @discardableResult
    public func requestExtension(taskID: UUID, hours: Int, reason: String) async -> UUID? {
        await newID(.requestExtension(taskID: taskID, hours: hours, reason: reason))
    }

    public func setChecklistItem(_ taskID: UUID, item: UUID, done: Bool) {
        fire(.setChecklistItem(taskID: taskID, item: item, done: done))
    }
    public func confirmLastCheck(_ taskID: UUID) { fire(.confirmLastCheck(taskID)) }
    public func markInSchool(_ taskID: UUID) { fire(.markInSchool(taskID)) }

    // MARK: Claude

    public func saveAuditorToken(_ token: String) { fire(.saveAuditorToken(token)) }
    public func refreshAuditorStatus() { fire(.refreshAuditorStatus) }
    public func askForAccessibility() { fire(.askForAccessibility) }

    // MARK: Blackbaud

    public func checkFeed(_ raw: String) async -> FeedCheck {
        switch await run(.checkFeed(raw)) {
        case let .feed(result)?: return result
        case let .refused(why)?: return .bad(why)
        default: return .bad("Tax Collector isn't running.")
        }
    }
    public func startFeed(_ url: URL) { fire(.startFeed(url)) }
    public func stopFeed(guardianApproved: Bool = false) async -> EditResult { await edit(.stopFeed(guardian: guardianApproved)) }
    public func setAllDayDue(minutes: Int) { fire(.setAllDayDue(minutes: minutes)) }
    public func syncFeed() { fire(.syncFeed) }
    /// Opens Tax Collector's Blackbaud sign-in window.
    public func onBlackbaudSignIn() { fire(.blackbaudSignIn) }
    public func onBlackbaudSignOut() { fire(.blackbaudSignOut) }
    public func loadDetails(_ taskID: UUID, force: Bool = false) { fire(.loadDetails(taskID, force: force)) }
    public func openAttachment(_ file: AssignmentDetails.Attachment, taskID: UUID) { fire(.openAttachment(file, taskID: taskID)) }
    public func open(_ url: URL) { fire(.open(url)) }

    // MARK: Teams

    public func turnOnTeams() { fire(.turnOnTeams) }
    public func syncTeams() { fire(.syncTeams) }
    public func stopTeams(guardianApproved: Bool = false) async -> EditResult { await edit(.stopTeams(guardian: guardianApproved)) }
    public func onTeamsSignIn() { fire(.teamsSignIn) }
    public func onTeamsSignOut() { fire(.teamsSignOut) }

    // MARK: Setup

    public func onFinishSetup() { fire(.finishSetup) }
    public func showLockWindow() { fire(.showLockWindow) }
    public func setupGuardian(code: String) { fire(.setupGuardian(code: code)) }
    public func readLog() async -> String {
        if case let .text(text)? = await run(.readLog) { return text }
        return ""
    }

    // MARK: Guardian

    /// Checks the code in the background process. When it's right, the guardian-only commands work for 15 minutes.
    public func checkGuardian(_ code: String) async -> GuardianCheck {
        guard case let .guardian(result, newToken)? = await run(.checkGuardian(code)) else { return .wrong }
        if result == .ok { token = newToken }
        return result
    }

    /// The guardian is done: the token goes, here and in the process.
    public func endGuardianSession() {
        guard let token else { return }
        self.token = nil
        fire(.endGuardianSession(token: token))
    }

    public func unlock(hours: Double) { fire(.unlock(hours: hours)) }
    public func endUnlock() { fire(.endUnlock) }
    public func backToNormal() { fire(.backToNormal) }
    public func excuse(_ id: UUID) { fire(.excuse(id)) }
    public func approveLatestProof(_ id: UUID) { fire(.approveLatestProof(id)) }
    public func setPenalty(minutes: Int) { fire(.setPenalty(minutes: minutes)) }
    public func setExtensionsEnabled(_ enabled: Bool) { fire(.setExtensionsEnabled(enabled)) }
    public func allowApp(bundleID: String) { fire(.allowApp(bundleID: bundleID)) }
    public func disallowApp(bundleID: String) { fire(.disallowApp(bundleID: bundleID)) }
    public func blockApp(_ app: AppRef) { fire(.blockApp(app)) }
    public func unblockApp(_ id: String) { fire(.unblockApp(id)) }
    public func changeGuardianCode(_ code: String) { fire(.changeGuardianCode(code)) }
    public func resetClockGuard() { fire(.resetClockGuard) }
    public func uninstall() { fire(.uninstall) }

    // MARK: Rewards

    public func buyTime(credits: Double) async -> String? { await message(.buyTime(credits: credits)) }
    public func buyTimeAndSignIn(credits: Double) async -> String? { await message(.buyTimeAndSignIn(credits: credits)) }
    public func signIn() async -> String? { await message(.signIn) }
    public func signOut() { fire(.signOut) }
    public func addSite(_ input: String) async -> String? { await message(.addSite(input)) }
    public func addApp(id: String, name: String) async -> String? { await message(.addApp(id: id, name: name)) }
    public func removeWatch(_ id: UUID, guardianApproved: Bool = false) async -> Rewards.RemoveResult? {
        if case let .removal(result)? = await run(.removeWatch(id, guardian: guardianApproved)) { return result }
        return nil
    }
    public func keepWatching(_ id: UUID) { fire(.keepWatching(id)) }
    public func askPass(itemID: UUID, taskID: UUID, reason: String) async -> String? {
        await message(.askPass(itemID: itemID, taskID: taskID, reason: reason))
    }
    public func addWish(name: String, realPrice: String, note: String) async -> String? {
        await message(.addWish(name: name, realPrice: realPrice, note: note))
    }
    public func priceWish(_ id: UUID) { fire(.priceWish(id)) }
    public func buyWish(_ id: UUID) async -> String? { await message(.buyWish(id)) }
    public func deleteWish(_ id: UUID) { fire(.deleteWish(id)) }
    public func submitGrade(_ file: URL, note: String = "") async -> String? {
        await message(.submitGrade(file: file.path, note: note))
    }
    public func setWishPrice(_ id: UUID, credits: Double) { fire(.setWishPrice(id, credits: credits)) }
    public func settleWish(_ id: UUID, given: Bool) { fire(.settleWish(id, given: given)) }
    public func adjustCredits(_ amount: Double, note: String) { fire(.adjustCredits(amount, note: note)) }
    public func setDollarsPerCredit(_ rate: Double) { fire(.setDollarsPerCredit(rate)) }
    public func setEarnRate(_ rate: Double) { fire(.setEarnRate(rate)) }

    // MARK: To-do

    @discardableResult
    public func addTodo(_ title: String, under parent: UUID? = nil) async -> UUID? { await newID(.addTodo(title, under: parent)) }
    public func setTodoDone(_ id: UUID, _ done: Bool) { fire(.setTodoDone(id, done)) }
    public func renameTodo(_ id: UUID, to title: String) { fire(.renameTodo(id, title)) }
    public func removeTodo(_ id: UUID) { fire(.removeTodo(id)) }
    public func clearDoneTodos() { fire(.clearDoneTodos) }
}

/// The parent link's state and commands, shaped like the process's own link client.
@MainActor
@Observable
public final class ParentLinkMirror {
    public private(set) var isConfigured = false
    public private(set) var serverURL = ""
    public private(set) var devices: [ParentLinkInfo.Device] = []
    public private(set) var status: ParentLinkInfo.Status = .off
    public private(set) var pairing: ParentLinkInfo.Pairing = .idle
    @ObservationIgnored weak var client: TCClient?

    func apply(_ p: ParentLinkInfo) {
        if isConfigured != p.isConfigured { isConfigured = p.isConfigured }
        if serverURL != p.serverURL { serverURL = p.serverURL }
        if devices != p.devices { devices = p.devices }
        if status != p.status { status = p.status }
        if pairing != p.pairing { pairing = p.pairing }
    }

    /// nil means it worked.
    public func setUp(server: String, setupCode: String) async -> String? {
        switch await client?.run(.parentSetUp(server: server, setupCode: setupCode)) {
        case let .message(text)?: return text
        case let .refused(why)?: return why
        default: return "Tax Collector isn't running."
        }
    }
    public func unlink() async { await client?.run(.parentUnlink) }
    public func removeDevice(_ id: String) { client?.fire(.parentRemoveDevice(id)) }
    public func startPairing() { client?.fire(.parentStartPairing) }
    public func cancelPairing() { client?.fire(.parentCancelPairing) }
    /// nil means approved.
    public func approvePairing(guardianCode: String) async -> String? {
        switch await client?.run(.parentApprovePairing(guardianCode: guardianCode)) {
        case let .message(text)?: return text
        case let .refused(why)?: return why
        default: return "Tax Collector isn't running."
        }
    }
}
