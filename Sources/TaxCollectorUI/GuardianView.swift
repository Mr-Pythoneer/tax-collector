import SwiftUI
import TaxCore
import TaxCollectorKit
import UniformTypeIdentifiers

/// Everything that makes Tax Collector easier on you lives behind the guardian code.
struct GuardianView: View {
    @Environment(TCClient.self) private var model
    let dismiss: () -> Void
    /// Opened for one task (`taxcollector://task/<id>/guardian`): it's shown first, once the code is right.
    var taskID: UUID?
    /// Opened from the wallet: once the code is right, only the credits controls.
    var creditsOnly = false

    @State private var code = ""
    @State private var unlocked = false
    @State private var message = ""

    var body: some View {
        Group {
            if unlocked && creditsOnly {
                GuardianCreditsPanel(dismiss: dismiss)
            } else if unlocked {
                GuardianPanel(dismiss: dismiss, taskID: taskID)
            } else {
                gate
            }
        }
        // The guardian's token goes when the panel closes, so the code is needed again next time.
        .onDisappear { model.endGuardianSession() }
    }

    private var gate: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Guardian Code").font(.title2.bold())
            Text(creditsOnly
                 ? "Hand the Mac to your guardian. Their code can give or take credits."
                 : "Hand the Mac to your guardian. Their code can unlock, excuse a task or change the rules.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Guardian code", text: $code)
                .textFieldStyle(.roundedBorder)
                .onSubmit(check)
            if !message.isEmpty {
                Text(message).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", action: dismiss).keyboardShortcut(.cancelAction)
                Button("Open", action: check).keyboardShortcut(.defaultAction).disabled(code.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear(perform: typeTestCode)
    }

    /// Testing aid: `TAXCOLLECTOR_TEST_GUARDIAN_CODE` types the code in, as if the guardian had.
    /// It goes through the normal check, so it only works with the right code.
    private func typeTestCode() {
        guard let testCode = ProcessInfo.processInfo.environment["TAXCOLLECTOR_TEST_GUARDIAN_CODE"],
              !testCode.isEmpty, !unlocked else { return }
        code = testCode
        check()
    }

    private func check() {
        let typed = code
        code = ""
        Task {
            switch await model.checkGuardian(typed) {
            case .ok:
                unlocked = true
            case .wrong:
                message = "Wrong code."
            case let .coolingDown(until):
                message = "Too many wrong codes. Try again at \(Fmt.time.string(from: until))."
            }
        }
    }
}

private struct GuardianPanel: View {
    @Environment(TCClient.self) private var model
    let dismiss: () -> Void
    let taskID: UUID?

    @State private var penalty = 30
    @State private var newCode = ""
    @State private var newCode2 = ""
    @State private var codeMessage = ""
    @State private var editingDue: [UUID: Date] = [:]
    @State private var confirmUninstall = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Guardian Settings").font(.title2.bold())
                Spacer()
                Button("Done", action: dismiss).keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            Form {
                if let task = taskID.flatMap(model.task) {
                    Section("This Task") { taskRow(task) }
                }
                unlockSection
                RewardsGuardianSection()
                tasksSection
                ParentsSection()
                BlockedAppsSection()
                rulesSection
                codeSection
                Section {
                    Button("Reset Clock Guard") { model.resetClockGuard() }
                        .help("Use this if the Mac's clock was wrong and Tax Collector thinks it's later than it is.")
                    Button("Uninstall Tax Collector…", role: .destructive) { confirmUninstall = true }
                } header: {
                    Text("Maintenance")
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 560, height: 620)
        .onAppear { penalty = model.settings.penaltyMinutes }
        .confirmationDialog("Uninstall Tax Collector?", isPresented: $confirmUninstall) {
            Button("Uninstall", role: .destructive) { model.uninstall() }
        } message: {
            Text("It stops running and won't start at login. Your tasks and proofs stay in Application Support.")
        }
    }

    private var unlockSection: some View {
        Section("Unlock") {
            if let parentLock = model.lock.parentLock {
                HStack {
                    Text("Locked by \(parentLock.by)" + (parentLock.until.map { " until \(Fmt.dateTime.string(from: $0))" } ?? ""))
                    Spacer()
                    Button("Lift") { model.backToNormal() }
                }
            }
            if let until = model.lock.overrideUntil {
                HStack {
                    Text("Unlocked until \(Fmt.dateTime.string(from: until))")
                    Spacer()
                    Button("End Now") { model.endUnlock() }
                }
            }
            HStack {
                Text("Unlock for")
                Button("1 hour") { model.unlock(hours: 1) }
                Button("3 hours") { model.unlock(hours: 3) }
                Button("1 day") { model.unlock(hours: 24) }
            }
            Text("An unlock pauses the lock. Anything still overdue locks the Mac again when it ends.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var tasksSection: some View {
        Section("Tasks") {
            let tasks = model.pendingTasks.filter { $0.id != taskID }
            if tasks.isEmpty {
                Text("Nothing due.").foregroundStyle(.secondary)
            }
            ForEach(tasks) { task in
                taskRow(task)
            }
        }
    }

    private func taskRow(_ task: TaxTask) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                let parts = Agenda.courseAndTitle(task)
                VStack(alignment: .leading, spacing: 2) {
                    Text(parts.title).font(.body.weight(.medium))
                    if parts.course != nil { CourseLabel(task) }
                }
                Spacer()
                let (t, c) = task.statusWord(now: model.now, checking: false)
                Text(t).font(.caption).foregroundStyle(c)
            }
            if task.isPending {
                HStack {
                    DatePicker("Due", selection: dueBinding(task), displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                    Button("Save Deadline") {
                        var edited = task
                        edited.dueDate = editingDue[task.id] ?? task.dueDate
                        Task { _ = await model.saveEdit(edited, guardianApproved: true) }
                        editingDue[task.id] = nil
                    }
                    .disabled(editingDue[task.id] == nil)
                }
            }
            HStack {
                if task.isPending {
                    Button("Approve Proof") { model.approveLatestProof(task.id) }
                }
                Button("Excuse") { model.excuse(task.id) }
                Button("Delete", role: .destructive) { Task { _ = await model.delete(task.id, guardianApproved: true) } }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    private var rulesSection: some View {
        Section("Rules") {
            if model.feedIsOn {
                HStack {
                    Text("Blackbaud import is on")
                    Spacer()
                    Button("Turn Off") { Task { _ = await model.stopFeed(guardianApproved: true) } }
                }
            }
            Toggle("Allow asking Claude for up to \(ExtensionPolicy.maxHours) more hours",
                   isOn: Binding(get: { model.settings.extensionsEnabled }, set: { model.setExtensionsEnabled($0) }))
            Stepper(value: $penalty, in: 0...240, step: 5) {
                Text("Late penalty: \(penalty) minutes locked after late proof")
            }
            .onChange(of: penalty) { _, value in model.setPenalty(minutes: value) }

            VStack(alignment: .leading, spacing: 6) {
                Text("Extra allowed apps")
                if model.settings.extraAllowedBundleIDs.isEmpty {
                    Text("None. Only the built-in list stays open.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(model.settings.extraAllowedBundleIDs, id: \.self) { id in
                    HStack {
                        Text(id).font(.callout.monospaced())
                        Spacer()
                        Button("Remove") { model.disallowApp(bundleID: id) }.controlSize(.small)
                    }
                }
                Button("Add App…", action: addApp).controlSize(.small)
            }
        }
    }

    private var codeSection: some View {
        Section("Guardian code") {
            SecureField("New code (6+ characters)", text: $newCode)
            SecureField("Repeat new code", text: $newCode2)
            HStack {
                Button("Change Code") {
                    guard newCode.count >= Guardian.minimumLength else {
                        codeMessage = "Use at least \(Guardian.minimumLength) characters."
                        return
                    }
                    guard newCode == newCode2 else {
                        codeMessage = "The two codes don't match."
                        return
                    }
                    model.changeGuardianCode(newCode)
                    newCode = ""
                    newCode2 = ""
                    codeMessage = "Code changed."
                }
                if !codeMessage.isEmpty { Text(codeMessage).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private func dueBinding(_ task: TaxTask) -> Binding<Date> {
        Binding(get: { editingDue[task.id] ?? task.dueDate }, set: { editingDue[task.id] = $0 })
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier { model.allowApp(bundleID: id) }
        }
    }
}

/// Guardian Settings: how fast credits come, the wallet, the wishlist and the watchlist.
/// Just the rewards part of Guardian Settings, opened from the wallet.
private struct GuardianCreditsPanel: View {
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Give or Take Credits").font(.title2.bold())
                Spacer()
                Button("Done", action: dismiss).keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            Form { RewardsGuardianSection() }
                .formStyle(.grouped)
        }
        .frame(width: 560, height: 620)
    }
}

private struct RewardsGuardianSection: View {
    @Environment(TCClient.self) private var model

    @State private var amount = 1.0
    @State private var note = ""
    @State private var prices: [UUID: Double] = [:]

    var body: some View {
        Section {
            Stepper(value: Binding(get: { model.settings.earnRate }, set: { model.setEarnRate($0) }),
                    in: Credits.earnRateRange, step: 0.25) {
                Text("Earning rate: ×\(model.settings.earnRate.formatted(.number.precision(.fractionLength(0...2))))")
            }
            Text("Changes what new work earns. Credits already earned stay.")
                .font(.caption).foregroundStyle(.secondary)
            Stepper(value: Binding(get: { model.settings.dollarsPerCredit }, set: { model.setDollarsPerCredit($0) }),
                    in: Rewards.dollarsPerCreditRange, step: 1) {
                Text("Wishlist rate: \(Rewards.dollars(model.settings.dollarsPerCredit)) a credit")
            }
            Text("Wishlist prices are the item's price ÷ this. Changing it reprices everything not bought yet.")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("Balance", value: Credits.format(model.balance))
            Stepper(value: $amount, in: 0.5...50, step: 0.5) {
                Text("Amount: \(Credits.format(amount))")
            }
            TextField("Note", text: $note, prompt: Text("Optional: what it's for"))
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Take Away") { adjust(-amount) }
                Button("Give") { adjust(amount) }
            }
            .controlSize(.small)
        } header: {
            Text("Rewards")
        }

        Section("Wishlist") {
            let wishes = model.rewards.wishes.filter(\.isOpenToGuardian)
            if wishes.isEmpty {
                Text("Nothing waiting.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(wishes) { wish in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(wish.name)
                            Text(wish.realPrice + (wish.credits.map { " · \(Credits.format($0))" } ?? ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if case .bought = wish.state {
                            Text("Bought").font(.caption).foregroundStyle(.blue)
                        }
                    }
                    if case .bought = wish.state {
                        HStack {
                            Spacer()
                            Button("Refund") { model.settleWish(wish.id, given: false) }
                            Button("Given") { model.settleWish(wish.id, given: true) }
                        }
                        .controlSize(.small)
                    } else {
                        HStack {
                            TextField("Credits", value: priceBinding(wish), format: .number)
                                .frame(width: 80)
                            Text("credits").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Set Price") {
                                if let p = prices[wish.id], p > 0 { model.setWishPrice(wish.id, credits: p) }
                                prices[wish.id] = nil
                            }
                            .disabled((prices[wish.id] ?? 0) <= 0)
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 2)
            }
        }

        Section("Watchlist") {
            if model.watchlist.isEmpty {
                Text("Nothing on it.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(model.watchlist) { item in
                HStack {
                    WatchIcon(item: item, size: 18)
                    Text(item.name)
                    if let removeAt = item.removeAt {
                        Text("comes off \(Fmt.dateTime.string(from: removeAt))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Take Off Now") { Task { _ = await model.removeWatch(item.id, guardianApproved: true) } }
                        .controlSize(.small)
                }
            }
        }
    }

    private func adjust(_ value: Double) {
        model.adjustCredits(value, note: note)
        note = ""
    }

    private func priceBinding(_ wish: WishItem) -> Binding<Double> {
        Binding(get: { prices[wish.id] ?? wish.credits ?? 0 }, set: { prices[wish.id] = $0 })
    }
}

private extension WishItem {
    /// Bought ones to settle, and anything not yet bought to price.
    var isOpenToGuardian: Bool {
        switch state {
        case .given, .refunded: false
        default: true
        }
    }
}
