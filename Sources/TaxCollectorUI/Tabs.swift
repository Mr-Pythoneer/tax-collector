import SwiftUI
import TaxCore
import TaxCollectorKit

/// Tax Collector's assignments list, for another app's window. Needs a `TCClient` and a `Router` in the
/// environment. Shows first-time setup instead while no guardian code is set.
public struct AssignmentsTab: View {
    @Environment(TCClient.self) private var model

    public init() {}

    public var body: some View {
        Group {
            if !model.hasState {
                ProgressView("Connecting to Tax Collector…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.needsParentForGuardianSetup {
                AskParentView()
            } else if !model.hasGuardian {
                OnboardingView()
            } else {
                TaskListView()
            }
        }
        .taxCollectorSheets()
    }
}

/// Tax Collector's to-do list, for another app's window. Needs a `TCClient` and a `Router` in the environment.
public struct TodoTab: View {
    public init() {}

    public var body: some View {
        TodoListView().taxCollectorSheets()
    }
}

private struct TaxCollectorSheets: ViewModifier {
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        @Bindable var router = router
        content.sheet(item: $router.mainSheet) { sheet in
            SheetContent(sheet: sheet, dismiss: { router.mainSheet = nil }, present: { router.mainSheet = $0 })
        }
    }
}

extension View {
    /// Shows whatever `Router.mainSheet` asks for (new task, proof, more time, guardian, details…) over this view.
    public func taxCollectorSheets() -> some View { modifier(TaxCollectorSheets()) }
}
