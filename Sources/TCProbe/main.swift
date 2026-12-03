// Talks to a running Tax Collector over XPC, the way Ledger does, and checks the guardian rules end to end.
// Only for a test copy that lets any app connect (TAXCOLLECTOR_XPC_ANY_CLIENT=1, dry runs only):
//   swift run tc-probe <mach service> <guardian code>
import Foundation
import TaxCore
import TaxCollectorKit

let args = CommandLine.arguments
guard args.count == 3 || (args.count == 4 && args[3] == "--watch-restart") else {
    print("usage: tc-probe <mach service> <guardian code> [--watch-restart]")
    exit(2)
}
var failures = 0
@MainActor func check(_ ok: Bool, _ what: String) {
    print((ok ? "PASS  " : "FAIL  ") + what)
    if !ok { failures += 1 }
}

@MainActor func probe() async {
    let client = TCClient(transport: XPCTransport(machService: args[1]))
    client.start()
    for _ in 0..<100 where !client.hasState { try? await Task.sleep(for: .milliseconds(100)) }
    check(client.connected && client.hasState, "connected and got the state (\(client.tasks.count) tasks)")
    guard client.hasState else { return }
    check(client.settings.blackbaudURL == nil, "the state carries no feed link")
    let code = args[2]

    if !client.hasGuardian {
        check(await client.run(.setupGuardian(code: code)) == .ok, "first-time setup sets the guardian code")
    }
    if case .refused = await client.run(.setupGuardian(code: "999999")) {
        check(true, "setup is refused once a code is set")
    } else { check(false, "setup is refused once a code is set") }

    let nobody = UUID()
    if case .refused = await client.run(.excuse(nobody)) {
        check(true, "excuse without a guardian code is refused")
    } else { check(false, "excuse without a guardian code is refused") }
    if case .refused = await client.run(.adjustCredits(100, note: "probe")) {
        check(client.balance == 0, "credits can't be given without the code")
    } else { check(false, "credits can't be given without the code") }

    check(await client.checkGuardian("wrong-code") == .wrong, "a wrong code is wrong")
    check(!client.hasGuardianSession, "a wrong code gives no token")
    let right = await client.checkGuardian(code)
    if case .coolingDown = right {
        check(true, "cooldown after a wrong code is kept (right code refused for now)")
        return
    }
    check(right == .ok && client.hasGuardianSession, "the right code opens the guardian commands")
    check(await client.run(.excuse(nobody)) == .ok, "excuse with the token is done")
    check(await client.run(.adjustCredits(2, note: "probe")) == .ok && client.balance == 2, "credits given with the token")
    client.endGuardianSession()
    try? await Task.sleep(for: .milliseconds(300))
    if case .refused = await client.run(.adjustCredits(-2, note: "probe")) {
        check(client.balance == 2, "after the panel closes, the token no longer works")
    } else { check(false, "after the panel closes, the token no longer works") }

    let todo = await client.addTodo("Probe to-do")
    check(todo != nil && client.todos.contains { $0.id == todo }, "a to-do added over XPC comes back with its ID")
    if let todo { client.removeTodo(todo) }
    let taskID = await client.addTask(title: "Probe task", details: "", due: Date().addingTimeInterval(7 * 86400))
    check(taskID != nil && client.task(taskID!) != nil, "a task added over XPC is in the state at once")
    if let taskID { check(await client.delete(taskID) == .saved, "a new task can be deleted") }
    if case .refused = await client.run(.open(URL(fileURLWithPath: "/System/Applications/Chess.app"))) {
        check(true, "opening a file or app is refused")
    } else { check(false, "opening a file or app is refused") }
}

/// Stays connected while the process is force-quit: launchd starts it again and the client reconnects.
@MainActor func watchRestart() async {
    let client = TCClient(transport: XPCTransport(machService: args[1]))
    client.start()
    for _ in 0..<100 where !client.hasState { try? await Task.sleep(for: .milliseconds(100)) }
    check(client.connected, "connected before the restart")
    print("READY")
    var sawDrop = false
    for _ in 0..<300 {
        try? await Task.sleep(for: .milliseconds(100))
        if !client.connected { sawDrop = true }
        if sawDrop && client.connected { break }
    }
    check(sawDrop, "saw the process go away")
    check(client.connected, "reconnected after launchd restarted it")
    let before = client.now
    try? await Task.sleep(for: .seconds(2))
    check(client.now > before, "state keeps arriving after the restart")
}

if args.count == 4 { await watchRestart() } else { await probe() }
print(failures == 0 ? "All probe checks passed." : "\(failures) probe check(s) failed.")
exit(failures == 0 ? 0 : 1)
