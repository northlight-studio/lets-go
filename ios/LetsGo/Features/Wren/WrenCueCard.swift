import SwiftUI

/// One quiet next step. Tapping always opens an existing detail screen, with no action taken.
struct WrenCueCard: View {
    let cue: WrenWindow.Cue
    let open: () -> Void

    private var label: String {
        switch cue.kind {
        case .gap: "Wren · Before your next plan"
        case .departure, .late: "Wren · Your next walk"
        case .conflict: "Wren · Check your plans"
        }
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(label, systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.compass)
                    Text(cue.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Palette.ink)
                    Text(cue.detail)
                        .font(.body)
                        .monospacedDigit()
                        .foregroundStyle(Palette.soft)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.muted)
            }
            .padding(16)
            .card(radius: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the details")
    }
}
