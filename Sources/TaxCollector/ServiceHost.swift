import AppKit
import Foundation
import TaxCore
import TaxCollectorKit
import TaxCollectorUI

/// Puts Tax Collector's screens on the far side of a command layer.
///
/// Every screen, in this process (lock window, checkpoint) or in Ledger (over XPC), reads a `TCState` and sends
/// `TCCommand`s here. This is the only place they turn into changes, and it checks who may make them: the
/// guardian-only commands need a token that only a right guardian code gives, checked here, not by a screen.
@MainActor
final class ServiceHost {
    let model: AppModel
    let link: ParentLinkClient
    /// For this process's own windows.
    let local: LocalTransport
    let client: TCClient
    var showLockWindow: () -> Void = {}
    private var tokens = GuardianTokens()
    private var xpc: TCXPCServer?
    private var timer: Timer?

    init(model: AppModel, link: ParentLinkClient) {
        self.model = model
        self.link = link
        var handle: (TCCommand, String?) async -> TCResponse = { _, _ in TCResponse(reply: .ok, state: nil) }
        var current: () -> TCState = { TCState() }
        local = LocalTransport(handler: { await handle($0, $1) }, current: { current() })
        client = TCClient(transport: local)
        handle = { [unowned self] in await self.respond($0, token: $1) }
        current = { [unowned self] in self.state() }
    }

    /// `machService` nil: no XPC (test runs started outside launchd).
    func start(machService: String?, anyClient: Bool) {
        client.start()
        if let machService {
            let server = TCXPCServer(machService: machService, requirement: anyClient ? nil : TCService.clientRequirement,
                                     handler: { [unowned self] in await self.respond($0, token: $1) },
                                     current: { [unowned self] in self.state() })
            server.start()
            xpc = server
            model.store.log("SERVICE listening on \(machService)\(anyClient ? " (any client: test copy)" : "")")
        }
        // Screens see changes within half a second; a command's own change comes back with its reply.
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.push() }
        }
    }

    func push() {
        let s = state()
        local.push(s)
        xpc?.push(s)
    }

    /// The service's name when launchd started this copy (its LaunchAgent lists it under MachServices).
    static func machServiceFromLaunchd() -> String? {
        guard CommandLine.arguments.contains("--launchd"),
              let label = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"],
              !label.isEmpty, label != "0", !label.hasPrefix("application.") else { return nil }
        return TCService.machService(label: label)
    }

    // MARK: State

    func state() -> TCState {
        var s = TCState()
        s.tasks = model.tasks
        s.recurring = model.recurring
        s.todos = model.todos
        s.checking = model.checking
        s.now = model.now
        s.dryRun = model.dryRun
        s.lock = model.lock
        s.closedApps = model.closedApps
        s.hasGuardian = model.guardian != nil
        s.needsParentForGuardianSetup = model.needsParentForGuardianSetup
        s.setupNeed = model.setupNeed
        s.setupError = model.setupError
        var settings = model.settings
        settings.blackbaudURL = nil
        s.settings = settings
        s.rewards = model.rewards
        s.feedIsOn = model.feedIsOn
        s.feedLink = model.feedURL.flatMap(Self.withoutSecret)
        s.feedSyncing = model.feedSyncing
        s.feedError = model.feedError
        s.blackbaudSignedIn = model.blackbaudSignedIn
        s.blackbaudSignInChecked = model.blackbaudSignInChecked
        s.blackbaudLastSync = model.blackbaud.lastSync
        s.canStopFeedFreely = model.canStopFeedFreely
        s.teamsSyncing = model.teamsSyncing
        s.teamsError = model.teamsError
        s.teamsSignedIn = model.teamsSignedIn
        s.teamsWanted = model.teamsWanted
        s.teamsLastSync = model.teams.lastSync
        s.teamsLinks = model.teams.lastSeen.compactMapValues(\.link)
        s.canStopTeamsFreely = model.canStopTeamsFreely
        s.details = model.details
        s.downloading = model.downloading
        s.auditorStatus = model.auditorStatus
        s.hasAuditorToken = model.hasAuditorToken
        s.selfBundleID = model.selfBundleID
        s.accessibilityTrusted = Checkpoint.isAccessibilityTrusted
        s.claudePath = ProofVerifier.claudePath(model.settings)
        s.processID = ProcessInfo.processInfo.processIdentifier
        s.parent = ParentLinkInfo(
            isConfigured: link.isConfigured, serverURL: link.serverURL,
            devices: link.devices.map { .init(id: $0.id, name: $0.name, pairedAt: $0.pairedAt) },
            status: { switch link.status {
                case .off: .off
                case .connecting: .connecting
                case .online: .online
                case let .offline(why): .offline(why)
            } }(),
            pairing: { switch link.pairing {
                case .idle: .idle
                case let .waiting(code, expires): .waiting(code: code, expires: expires)
                case let .confirm(name, code): .confirm(name: name, code: code)
                case let .finished(name): .finished(name: name)
                case let .failed(why): .failed(why)
            } }())
        return s
    }

    /// The feed link without its query, which is what signs you in. A file stays as it is.
    static func withoutSecret(_ url: URL) -> URL? {
        if url.isFileURL { return url }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.query = nil
        parts?.fragment = nil
        parts?.user = nil
        parts?.password = nil
        return parts?.url
    }

    // MARK: Commands

    /// Tokens are timed by how long the Mac has been up, so changing the clock can't stretch one.
    private var uptime: Date { Date(timeIntervalSinceReferenceDate: ProcessInfo.processInfo.systemUptime) }

    func respond(_ command: TCCommand, token: String?) async -> TCResponse {
        let allowed = TCAccess.allows(command, tokenIsLive: tokens.isLive(token, now: uptime),
                                      hasGuardian: model.guardian != nil,
                                      needsParentForGuardianSetup: model.needsParentForGuardianSetup)
        guard allowed else {
            model.store.log("SERVICE refused \(Self.name(of: command)): no guardian code")
            return TCResponse(reply: command.access == .firstSetup ? .refused("A guardian code is already set.") : .notAllowed,
                              state: state())
        }
        let reply = await run(command)
        let after = state()
        local.push(after)
        xpc?.push(after)
        return TCResponse(reply: reply, state: after)
    }

    /// The command's case name, for the log (never its contents: codes and tokens stay out).
    static func name(of command: TCCommand) -> String {
        String(String(describing: command).prefix { $0 != "(" })
    }

    private func run(_ command: TCCommand) async -> TCReply {
        let m = model
        let guardian = AppModel.guardianName
        switch command {
        // Tasks
        case let .addTask(title, details, due):
            let before = Set(m.tasks.map(\.id))
            m.addTask(title: title, details: details, due: due)
            return .id(m.tasks.first { !before.contains($0.id) }?.id)
        case let .addRecurring(title, details, unit, interval, weekdays, minuteOfDay, startDate):
            m.addRecurring(title: title, details: details, unit: unit, interval: interval, weekdays: weekdays,
                           minuteOfDay: minuteOfDay, startDate: startDate)
        case let .stopRepeating(id): m.stopRepeating(id)
        case let .saveEdit(task, guardianApproved): return .edit(m.saveEdit(task, guardianApproved: guardianApproved))
        case let .delete(id, guardianApproved): return .edit(m.delete(id, guardianApproved: guardianApproved))
        case let .submitProof(taskID, note, files):
            let before = Set(m.task(taskID)?.proofs.map(\.id) ?? [])
            m.submitProof(taskID: taskID, note: note, files: files.map { URL(fileURLWithPath: $0) })
            return .id(m.task(taskID)?.proofs.first { !before.contains($0.id) }?.id)
        case let .recheck(taskID, submissionID): m.recheck(taskID: taskID, submissionID: submissionID)
        case let .cancelCheck(taskID, submissionID): m.cancelCheck(taskID: taskID, submissionID: submissionID)
        case let .requestExtension(taskID, hours, reason):
            let before = Set(m.task(taskID)?.extensions?.map(\.id) ?? [])
            m.requestExtension(taskID: taskID, hours: hours, reason: reason)
            return .id(m.task(taskID)?.extensions?.first { !before.contains($0.id) }?.id)
        case let .setChecklistItem(taskID, item, done): m.setChecklistItem(taskID, item: item, done: done)
        case let .confirmLastCheck(id): m.confirmLastCheck(id)
        case let .markInSchool(id): m.markInSchool(id)

        // Claude
        case let .saveAuditorToken(token): m.saveAuditorToken(token)
        case .refreshAuditorStatus: m.refreshAuditorStatus()
        case .askForAccessibility: Checkpoint.askForAccessibility()

        // Blackbaud
        case let .checkFeed(raw): return .feed(await m.checkFeed(raw))
        case let .startFeed(url): m.startFeed(url)
        case let .stopFeed(guardianApproved): return .edit(m.stopFeed(guardianApproved: guardianApproved))
        case let .setAllDayDue(minutes): m.setAllDayDue(minutes: minutes)
        case .syncFeed: m.syncFeed()
        case .blackbaudSignIn: m.onBlackbaudSignIn()
        case .blackbaudSignOut: m.onBlackbaudSignOut()
        case let .loadDetails(id, force): m.loadDetails(id, force: force)
        case let .openAttachment(file, taskID): m.openAttachment(file, taskID: taskID)
        case let .open(url):
            // Only web links and Tax Collector's own: never a file or an app on this Mac.
            guard ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") else {
                return .refused("Tax Collector only opens web links.")
            }
            m.open(url)

        // Teams
        case .turnOnTeams: m.turnOnTeams()
        case .syncTeams: m.syncTeams()
        case let .stopTeams(guardianApproved): return .edit(m.stopTeams(guardianApproved: guardianApproved))
        case .teamsSignIn: m.onTeamsSignIn()
        case .teamsSignOut: m.onTeamsSignOut()

        // Setup
        case .finishSetup: m.onFinishSetup()
        case .showLockWindow: showLockWindow()
        case let .setupGuardian(code):
            guard code.count >= 6 else { return .refused("The code needs at least 6 characters.") }
            m.setupGuardian(code: code)
        case .readLog: return .text(m.store.recentLog().joined(separator: "\n"))

        // Guardian
        case let .checkGuardian(code):
            let result = m.checkGuardian(code)
            return .guardian(result, token: result == .ok ? tokens.issue(now: uptime) : nil)
        case let .endGuardianSession(token): tokens.revoke(token)
        case let .unlock(hours): m.unlock(hours: hours)
        case .endUnlock: m.endUnlock()
        case .backToNormal: m.backToNormal(by: guardian)
        case let .excuse(id): m.excuse(id)
        case let .approveLatestProof(id): m.approveLatestProof(id)
        case let .setPenalty(minutes): m.setPenalty(minutes: minutes)
        case let .setExtensionsEnabled(on): m.setExtensionsEnabled(on)
        case let .allowApp(id): m.allowApp(bundleID: id)
        case let .disallowApp(id): m.disallowApp(bundleID: id)
        case let .blockApp(app): m.blockApp(app, by: guardian)
        case let .unblockApp(id): m.unblockApp(id, by: guardian)
        case let .changeGuardianCode(code):
            guard code.count >= 6 else { return .refused("The code needs at least 6 characters.") }
            m.changeGuardianCode(code)
            // A new code: every token from the old one goes.
            tokens.revokeAll()
        case .resetClockGuard: m.resetClockGuard()
        case .uninstall: m.uninstall()

        // Rewards
        case let .buyTime(credits): return .message(m.buyTime(credits: credits))
        case let .buyTimeAndSignIn(credits): return .message(m.buyTimeAndSignIn(credits: credits))
        case .signIn: return .message(m.signIn())
        case .signOut: m.signOut()
        case let .addSite(input): return .message(m.addSite(input))
        case let .addApp(id, name): return .message(m.addApp(id: id, name: name))
        case let .removeWatch(id, guardianApproved): return .removal(m.removeWatch(id, guardianApproved: guardianApproved))
        case let .keepWatching(id): m.keepWatching(id)
        case let .askPass(itemID, taskID, reason): return .message(m.askPass(itemID: itemID, taskID: taskID, reason: reason))
        case let .addWish(name, realPrice, note): return .message(m.addWish(name: name, realPrice: realPrice, note: note))
        case let .priceWish(id): m.priceWish(id)
        case let .buyWish(id): return .message(m.buyWish(id))
        case let .deleteWish(id): m.deleteWish(id)
        case let .submitGrade(file, note): return .message(m.submitGrade(URL(fileURLWithPath: file), note: note))
        case let .setWishPrice(id, credits): m.setWishPrice(id, credits: credits)
        case let .settleWish(id, given): m.settleWish(id, given: given)
        case let .adjustCredits(amount, note): m.adjustCredits(amount, note: note)
        case let .setDollarsPerCredit(rate): m.setDollarsPerCredit(rate)
        case let .setEarnRate(rate): m.setEarnRate(rate)

        // To-do
        case let .addTodo(title, parent): return .id(m.addTodo(title, under: parent)?.id)
        case let .setTodoDone(id, done): m.setTodoDone(id, done)
        case let .renameTodo(id, title): m.renameTodo(id, to: title)
        case let .removeTodo(id): m.removeTodo(id)
        case .clearDoneTodos: m.clearDoneTodos()

        // Parent link
        case let .parentSetUp(server, setupCode): return .message(await link.setUp(server: server, setupCode: setupCode))
        case .parentUnlink: await link.unlink()
        case let .parentRemoveDevice(id): link.removeDevice(id, by: guardian)
        case .parentStartPairing: link.startPairing()
        case .parentCancelPairing: link.cancelPairing()
        case let .parentApprovePairing(code): return .message(link.approvePairing(guardianCode: code))
        }
        return .ok
    }
}
