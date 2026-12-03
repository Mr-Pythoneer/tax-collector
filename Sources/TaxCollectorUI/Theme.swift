import AppKit
import SwiftUI
import TaxCore
import TaxCollectorKit

/// System colors and fonts throughout, so the app looks like it belongs on a Mac.
public enum Theme {
    /// One dot color per class, like calendars in Calendar. Red is left out: it means overdue.
    public static let courseColors: [Color] = [
        Color(nsColor: .systemBlue), Color(nsColor: .systemGreen), Color(nsColor: .systemOrange),
        Color(nsColor: .systemTeal), Color(nsColor: .systemPink), Color(nsColor: .systemBrown),
        Color(nsColor: .systemMint), Color(nsColor: .systemYellow),
    ]

    public static func courseColor(_ course: String) -> Color {
        courseColors[Agenda.colorSlot(for: course, slots: courseColors.count)]
    }

    /// Picked from the full class name ("Mathematics 7 - MAT7 - 7B"), so two maths classes
    /// usually get different dots even though both show as "Mathematics".
    public static func courseColor(for task: TaxTask) -> Color? {
        guard task.isImported, let course = BlackbaudMatch.split(task.title).course else { return nil }
        return courseColor(course)
    }

    public static func appearanceName(_ saved: String) -> String {
        switch saved {
        case "dark", "ink": "dark"
        case "system": "system"
        default: "light"
        }
    }
}

/// The class as a colored dot and its name.
struct CourseLabel: View {
    let course: String
    let color: Color

    init(_ task: TaxTask) {
        course = Agenda.courseAndTitle(task).course ?? ""
        color = Theme.courseColor(for: task) ?? .secondary
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(course)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.caption)
    }
}

extension TaxTask {
    /// A short word for where the task stands, and its color.
    func statusWord(now: Date, checking: Bool) -> (String, Color) {
        if checking { return ("Checking proof", .orange) }
        switch status {
        case .pending:
            return dueDate <= now ? ("Overdue", .red) : ("To do", .secondary)
        case .proven: return ("Done", .green)
        case let .provenLate(_, end):
            return end > now ? ("Late penalty", .red) : ("Done late", .green)
        case .excused: return ("Excused", .secondary)
        }
    }

    /// Red once it's late, orange within a day, otherwise the normal secondary color.
    func urgencyColor(now: Date) -> Color {
        let left = dueDate.timeIntervalSince(now)
        if left <= 0 { return .red }
        if left <= 24 * 3600 { return .orange }
        return .secondary
    }
}

/// Where a task came from: Teams, Blackbaud, or both when the teacher posted it in each.
/// Typed-in tasks show nothing unless the same work is also on Blackbaud.
struct SourceTag: View {
    let task: TaxTask
    init(_ task: TaxTask) { self.task = task }

    var body: some View {
        if let label = task.sourceLabel {
            HStack(spacing: 3) {
                if task.isFromTeams { Image(systemName: "person.3") }
                if task.isFromBlackbaud || task.alsoOnBlackbaud != nil { Image(systemName: "graduationcap") }
                Text(label)
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
            .help(help)
        }
    }

    private var help: String {
        switch task.source {
        case .teams where task.alsoOnBlackbaud != nil:
            return "Posted in Teams and on Blackbaud. It's one task here, so you only hand it in once."
        case .teams: return "Imported from Microsoft Teams"
        case .blackbaud: return "Imported from Blackbaud"
        case .manual: return "You added this, and the same work is on Blackbaud, so Blackbaud's copy wasn't added again."
        }
    }
}
