import Foundation
import GLBFormat
import Observation
import RealityKit

/// Animation playback for one loaded model; created per load, so no state survives to the next.
///
/// Pausing sets the controller's speed to 0 instead of pausing it, so seeking still poses the
/// model. The playback position is read per frame (`currentFraction`) and is deliberately not
/// observable: only the play state and the selected clip are.
@MainActor
@Observable
public final class PlaybackController {
    public struct Clip: Identifiable, Hashable, Sendable {
        /// The clip's index in the file, which is also its index in `availableAnimations`.
        public let id: Int
        public let name: String

        init(id: Int, fileName: String?) {
            self.id = id
            name = ModelSummary.animationDisplayName(fileName, index: id)
        }
    }

    public let clips: [Clip]
    public private(set) var selectedClip: Clip?
    public private(set) var isPlaying = false

    @ObservationIgnored private let entity: Entity
    @ObservationIgnored private let animations: [AnimationResource]
    @ObservationIgnored private var controller: AnimationPlaybackController?
    /// Where `restartIfStopped` resumes the selected clip; set by `holdPosition`, read once.
    @ObservationIgnored private var heldTime: TimeInterval?

    /// Clips come from `entity.availableAnimations`, named by index from `clipNames`; the first
    /// clip is selected, and plays when `autoplay` is set.
    public convenience init(entity: Entity, clipNames: [String], autoplay: Bool) {
        self.init(
            entity: entity, animations: entity.availableAnimations, clipNames: clipNames,
            autoplay: autoplay
        )
    }

    init(entity: Entity, animations: [AnimationResource], clipNames: [String], autoplay: Bool) {
        self.entity = entity
        self.animations = animations
        self.clips = animations.indices.map { index in
            Clip(id: index, fileName: clipNames.indices.contains(index) ? clipNames[index] : nil)
        }
        if let first = clips.first {
            start(first, playing: autoplay)
        }
    }

    /// The selected clip's length in seconds; 0 without a clip.
    public var duration: TimeInterval {
        guard let selectedClip else { return 0 }
        return animations[selectedClip.id].definition.duration
    }

    /// Where the selected clip is, from 0 to 1. Read it per frame; it is not observable.
    public var currentFraction: Double {
        let duration = duration
        guard let controller, controller.isValid, duration > 0 else { return 0 }
        let time = controller.time.truncatingRemainder(dividingBy: duration)
        return min(max(time / duration, 0), 1)
    }

    public func play() {
        guard let controller else { return }
        controller.speed = 1
        isPlaying = true
    }

    public func pause() {
        guard let controller else { return }
        controller.speed = 0
        isPlaying = false
    }

    public func toggle() {
        isPlaying ? pause() : play()
    }

    /// Switches to `clip` from its start, keeping the play state.
    public func select(_ clip: Clip) {
        guard clip != selectedClip, clips.contains(clip) else { return }
        controller?.stop()
        heldTime = nil
        start(clip, playing: isPlaying)
    }

    public func seek(toFraction fraction: Double) {
        guard let controller else { return }
        controller.time = min(max(fraction, 0), 1) * duration
    }

    /// Notes the selected clip's position before the scene is rebuilt, so `restartIfStopped`
    /// resumes from here instead of the clip's start.
    func holdPosition() {
        guard let controller, controller.isValid, duration > 0 else { return }
        // A repeating clip's time keeps counting past its duration.
        heldTime = controller.time.truncatingRemainder(dividingBy: duration)
    }

    /// Restarts the selected clip, in the same play state, after the scene that held the entity
    /// was rebuilt: at the held position when there is one, else when its controller stopped.
    /// A held position restarts even a controller that still reads valid: `isValid` stayed true
    /// right after `stop()` and after the entity left its scene (probed 2026-12-21, macOS 27.2).
    func restartIfStopped() {
        guard let selectedClip, let controller else { return }
        if let heldTime {
            controller.stop()
            start(selectedClip, playing: isPlaying, at: heldTime)
            self.heldTime = nil
        } else if !controller.isValid {
            start(selectedClip, playing: isPlaying)
        }
    }

    private func start(_ clip: Clip, playing: Bool, at time: TimeInterval = 0) {
        let controller = entity.playAnimation(
            animations[clip.id].repeat(), transitionDuration: 0, startsPaused: false
        )
        controller.speed = playing ? 1 : 0
        controller.time = time
        self.controller = controller
        selectedClip = clip
        isPlaying = playing
    }
}
