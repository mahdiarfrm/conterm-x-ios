import SwiftUI

/// The command a pane has been at for longer than a moment, as its server tells.
/// Named by `WorkName`, so what goes on is told by a word and a figure that moves
/// as the work does. Nil while somebody sits at it — an editor, a pager, a shell
/// — which is no work that goes on by itself, and nil once it is over.
struct PaneActivity: Equatable {
    let figure: DotFigure
    /// "Building", "Testing", or for a program that says nothing, its name.
    let title: String
    let began: Date

    init?(_ info: Cx.PaneInfo?, now: Date = Date()) {
        guard let w = info?.work, w.isOver != true, let name = WorkName(of: w.command) else { return nil }
        figure = name.kind.figure
        title = name.title
        began = now - w.ran
    }
}

extension WorkName.Kind {
    /// The figure that moves as this sort of work does.
    var figure: DotFigure {
        switch self {
        case .build: .build
        case .test: .check
        case .install: .pack
        case .download: .stack
        case .copy: .handover
        case .git: .branch
        case .search: .scan
        case .serve: .ripple
        case .remote: .twist
        case .other: .path
        }
    }
}

/// What a pane is at: its figure, the word for it, and for how long. The time is
/// counted by the system, and only while it is seen.
struct WorkTag: View {
    let activity: PaneActivity
    var size: CGFloat = 16
    var showsTime = true
    var body: some View {
        HStack(spacing: 6) {
            DotMotion(activity.figure, size: size)
            Text(activity.title).layoutPriority(1)
            if showsTime { Text(activity.began, style: .timer).monospacedDigit() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(activity.title))
    }
}
