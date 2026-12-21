import SwiftUI

/// A spinner that appears only once loading has lasted `PreviewPresentation.spinnerDelay`, so a
/// fast load never flashes one.
struct LoadingIndicator: View {
    @State private var isVisible = false

    var body: some View {
        ProgressView("Loading model…")
            .controlSize(.regular)
            .opacity(isVisible ? 1 : 0)
            .accessibilityHidden(!isVisible)
            .task {
                do {
                    try await Task.sleep(for: PreviewPresentation.spinnerDelay)
                    isVisible = true
                } catch {
                    // Loading ended first; the spinner was never needed.
                }
            }
    }
}

/// A failed load: what went wrong and, when the host can fix it, the button that does.
struct FailureMessage: View {
    let failure: PreviewFailure
    let recovery: PreviewRecoveryAction?

    @State private var recoveryState = RecoveryState.ready

    private enum RecoveryState {
        case ready
        case running
        case failed
    }

    var body: some View {
        let message = PreviewMessage(
            failure, recovery: recovery?.kind, recoveryFailed: recoveryState == .failed
        )
        VStack(spacing: 8) {
            Image(systemName: "cube.transparent")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message.title)
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(message.detail)
                .font(.callout)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let recovery, message.action != nil {
                Button(recovery.kind.title) {
                    run(recovery)
                }
                .controlSize(.large)
                .disabled(recoveryState == .running)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: 360)
        .padding(24)
        .accessibilityElement(children: .contain)
    }

    private func run(_ recovery: PreviewRecoveryAction) {
        guard recoveryState != .running else { return }
        recoveryState = .running
        Task {
            recoveryState = await recovery.perform() ? .ready : .failed
        }
    }
}

/// A notice over the scene, such as a model with nothing to draw.
struct NoticeOverlay: View {
    let notice: PreviewPresentation.Notice

    var body: some View {
        VStack(spacing: 4) {
            Text(notice.title)
                .font(.headline)
            Text(notice.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
