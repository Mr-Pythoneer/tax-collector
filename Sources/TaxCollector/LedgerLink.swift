import AppKit
import Foundation
import TaxCore
import TaxCollectorUI

/// Ledger's links to Tax Collector's screens (Ledger opens only these; each just shows a screen):
/// `ledger://tc/assignments`, `/todo`, `/new`, `/task/<uuid>` (details) and `/task/<uuid>/proof|extend|guardian`.
enum LedgerLink {
    static func url(_ path: String) -> URL? { URL(string: "ledger://tc/" + path) }

    /// Whether an app on this Mac opens `ledger://` links.
    static var isInstalled: Bool {
        url("assignments").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } != nil
    }

    static func path(for link: DeepLink) -> String {
        let task = "task/" + link.taskID.uuidString
        switch link.action {
        case .details: return task
        case .proof: return task + "/proof"
        case .extend: return task + "/extend"
        case .guardian: return task + "/guardian"
        }
    }

    /// The link for a screen. Ledger's links name only some of them; the rest open the task list.
    static func path(for sheet: Sheet) -> String {
        switch sheet {
        case .newTask: return "new"
        case let .details(id): return "task/\(id.uuidString)"
        case let .proof(id): return "task/\(id.uuidString)/proof"
        case let .extend(id): return "task/\(id.uuidString)/extend"
        case let .guardianTask(id): return "task/\(id.uuidString)/guardian"
        default: return "assignments"
        }
    }
}
