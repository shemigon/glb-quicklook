import GLBFormat
import SwiftUI

enum ControlBarMetrics {
    /// The side of a control's hit area.
    static let target: CGFloat = 28
}

/// The one bottom container for every control: reset view, model info, the approximate-render
/// indicator and, for animated models, playback. Glass on macOS 26, a material before it.
///
/// Below a width the labels don't fit, the bar turns compact: the clip menu and the indicator
/// show only their icons. It stays one bar either way, so an open popover or a scrub in progress
/// survives a resize.
struct PreviewControlBar: View {
    let summary: ModelSummary
    let playback: PlaybackController
    let presentation: PreviewPresentation
    let resetView: () -> Void

    @State private var isCompact = false

    var body: some View {
        let compactBelowWidth = compactBelowWidth
        HStack(spacing: 4) {
            if presentation.showsPlaybackControls {
                PlaybackBar(playback: playback, compact: isCompact)
                Divider().frame(height: 16)
            }
            if let notes = presentation.approximateRenderNotes {
                ApproximateRenderIndicator(notes: notes, compact: isCompact)
            }
            ModelInfoButton(
                summary: summary, clips: playback.clips,
                approximateRenderNotes: presentation.approximateRenderNotes
            )
            Button(action: resetView) {
                Label("Reset View", systemImage: "arrow.counterclockwise")
                    .labelStyle(.iconOnly)
                    .frame(width: ControlBarMetrics.target, height: ControlBarMetrics.target)
                    .contentShape(.rect)
            }
            .help("Reset View")
            .keyboardShortcut("0", modifiers: .command)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .controlBarBackground()
        .padding(8)
        // Takes the width the preview offers, so the measurement is the room available, not
        // the bar's own size.
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width < compactBelowWidth
        } action: { isCompact in
            self.isCompact = isCompact
        }
    }

    /// The narrowest preview that fits the clip name and the indicator's text beside a scrubber
    /// of useful length (estimated from the controls' sizes). Without playback the full bar fits
    /// the preview's minimum width, so it never turns compact.
    private var compactBelowWidth: CGFloat {
        presentation.showsPlaybackControls ? 560 : 0
    }
}

/// "Approximate render", with what is approximate in a popover: a labelled control, so the
/// state never rests on colour alone.
private struct ApproximateRenderIndicator: View {
    let notes: [String]
    let compact: Bool

    @State private var isShowingNotes = false

    var body: some View {
        Button {
            isShowingNotes.toggle()
        } label: {
            Label("Approximate render", systemImage: "exclamationmark.triangle")
                .labelStyle(ApproximateLabelStyle(compact: compact))
                .frame(minHeight: ControlBarMetrics.target)
                .contentShape(.rect)
        }
        .help("Approximate render")
        .accessibilityHint("Shows what isn’t drawn exactly")
        .popover(isPresented: $isShowingNotes, arrowEdge: .top) {
            RenderNotesList(notes: notes)
                .padding()
                .frame(width: 280, alignment: .leading)
        }
    }

    private struct ApproximateLabelStyle: LabelStyle {
        let compact: Bool

        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) {
                configuration.icon
                if !compact {
                    configuration.title
                        .font(.callout)
                }
            }
        }
    }
}

private struct ModelInfoButton: View {
    let summary: ModelSummary
    let clips: [PlaybackController.Clip]
    let approximateRenderNotes: [String]?

    @State private var isShowingInfo = false

    var body: some View {
        Button {
            isShowingInfo.toggle()
        } label: {
            Label("Model Info", systemImage: "info.circle")
                .labelStyle(.iconOnly)
                .frame(width: ControlBarMetrics.target, height: ControlBarMetrics.target)
                .contentShape(.rect)
        }
        .help("Model Info")
        .keyboardShortcut("i", modifiers: .command)
        .popover(isPresented: $isShowingInfo, arrowEdge: .top) {
            ModelInfoView(summary: summary, clips: clips, approximateRenderNotes: approximateRenderNotes)
        }
    }
}

extension View {
    /// The control bar's surface: Liquid Glass where the system has it.
    @ViewBuilder
    fileprivate func controlBarBackground() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: .capsule)
        } else {
            background(.regularMaterial, in: .capsule)
        }
    }
}
