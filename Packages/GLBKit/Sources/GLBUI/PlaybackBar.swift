import SwiftUI

/// Play/pause, a scrubber and the clip menu. In `compact` layout the clip menu folds into an
/// overflow menu.
struct PlaybackBar: View {
    let playback: PlaybackController
    let compact: Bool

    var body: some View {
        HStack(spacing: 8) {
            Button(action: playback.toggle) {
                Label(
                    playback.isPlaying ? "Pause" : "Play",
                    systemImage: playback.isPlaying ? "pause.fill" : "play.fill"
                )
                .labelStyle(.iconOnly)
                .frame(width: ControlBarMetrics.target, height: ControlBarMetrics.target)
                .contentShape(.rect)
            }
            .help(playback.isPlaying ? "Pause" : "Play")

            PlaybackScrubber(playback: playback)

            if playback.clips.count > 1 {
                ClipMenu(playback: playback, compact: compact)
            }
        }
    }
}

/// The playback position, read per frame while playing; never stored in observable state.
private struct PlaybackScrubber: View {
    let playback: PlaybackController

    @State private var isDragging = false
    /// The thumb position while the pointer drags it; nil otherwise.
    @State private var dragFraction: Double?
    /// Bumped by a seek that isn't a drag (keyboard, VoiceOver), so a paused scrubber redraws.
    @State private var seekCount = 0

    var body: some View {
        let _ = seekCount
        // 30 fps is smooth for a thumb; the display's full rate only costs energy.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playback.isPlaying)) { _ in
            Slider(value: position, in: 0...1) { isEditing in
                isDragging = isEditing
                if !isEditing { dragFraction = nil }
            }
            .accessibilityLabel("Playback position")
            .accessibilityValue(elapsedText)
        }
        .frame(minWidth: 80, idealWidth: 180, maxWidth: .infinity)
    }

    private var position: Binding<Double> {
        Binding(
            get: { dragFraction ?? playback.currentFraction },
            set: { fraction in
                playback.seek(toFraction: fraction)
                if isDragging {
                    dragFraction = fraction
                } else {
                    seekCount += 1
                }
            }
        )
    }

    private var elapsedText: String {
        let elapsed = Duration.seconds(playback.currentFraction * playback.duration)
        let total = Duration.seconds(playback.duration)
        let pattern = Duration.TimeFormatStyle(pattern: .minuteSecond(padMinuteToLength: 1))
        return "\(elapsed.formatted(pattern)) of \(total.formatted(pattern))"
    }
}

private struct ClipMenu: View {
    let playback: PlaybackController
    let compact: Bool

    var body: some View {
        let selectedName = playback.selectedClip?.name ?? ""
        Menu {
            Picker("Animation", selection: selection) {
                ForEach(playback.clips) { clip in
                    Text(clip.name).tag(Optional(clip))
                }
            }
            .pickerStyle(.inline)
        } label: {
            if compact {
                Label("Animation", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            } else {
                Text(selectedName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 160)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(compact ? .hidden : .visible)
        .fixedSize()
        .help("Animation")
        .accessibilityLabel("Animation")
        .accessibilityValue(selectedName)
    }

    private var selection: Binding<PlaybackController.Clip?> {
        Binding(
            get: { playback.selectedClip },
            set: { clip in
                if let clip { playback.select(clip) }
            }
        )
    }
}
