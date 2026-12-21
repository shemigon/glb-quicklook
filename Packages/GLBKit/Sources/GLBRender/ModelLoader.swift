import Foundation
import GLBFormat
import GLTFConverter
import GLTFKit2
import RealityKit

/// The single entry from a file to a `LoadedModel`, for every target: validates and parses off the
/// main actor (`ValidatedGLTF`, then GLTFKit2), then converts on it, checking cancellation between
/// steps.
public enum ModelLoader {
    @MainActor
    public static func load(
        _ url: URL, folderAccess: URL?, limits: Limits, capabilities: Capabilities = .current()
    ) async throws(ModelLoadError) -> LoadedModel {
        let conversionLimits = GLTFConversionLimits(
            maxAnimationFrames: GLTFConversionLimits.standard.maxAnimationFrames,
            maxAnimationSamples: limits.maxAnimationSamples
        )
        let converted = try await convert(
            limits: limits, conversionLimits: conversionLimits
        ) { () throws(ModelLoadError) -> ValidatedBytes in
            let validated = try ValidatedGLTF(
                contentsOf: url, folderAccess: folderAccess, limits: limits, capabilities: capabilities
            )
            return ValidatedBytes(data: validated.data, summary: validated.summary)
        }
        let framing = Framing(
            boundsMin: converted.bounds.min, boundsMax: converted.bounds.max
        )
        return LoadedModel(entity: converted.entity, summary: converted.summary, framing: framing)
    }

    /// A self-contained GLB that passed validation, and what validation learned about it.
    struct ValidatedBytes: Sendable {
        let data: Data
        let summary: ModelSummary
    }

    @MainActor
    struct ConvertedModel {
        let entity: Entity
        let summary: ModelSummary
        /// Finite and non-empty; a unit box at the origin when the scene draws nothing.
        let bounds: BoundingBox
    }

    /// Everything `load` does short of framing: `validate` runs off the main actor and stands in
    /// for `ValidatedGLTF`, so tests feed bytes that never passed validation.
    @MainActor
    static func convert(
        limits: Limits, conversionLimits: GLTFConversionLimits = .standard,
        validate: @escaping @Sendable () throws(ModelLoadError) -> ValidatedBytes
    ) async throws(ModelLoadError) -> ConvertedModel {
        DracoRegistration.register()
        try checkCancellation()
        let parsed = try await parse(validate, limits: limits)
        try checkCancellation()

        let started = ContinuousClock.now
        let result: GLTFConversionResult
        do {
            result = try GLTFRealityKitConverter.convert(
                scene: parsed.scene, asset: parsed.asset, limits: conversionLimits
            )
        } catch GLTFConverterError.cancelled {
            throw .cancelled
        } catch {
            log.error("Conversion failed: \(String(describing: error), privacy: .public)")
            throw .conversionFailed(String(describing: error))
        }
        log.info("Converted on the main actor in \(ContinuousClock.now - started, privacy: .public)")
        try checkCancellation()

        return ConvertedModel(entity: result.entity, summary: convertedSummary(parsed.summary, result),
                              bounds: drawnBounds(of: result.entity))
    }

    /// `validated` as conversion left it: the names of the clips stored on the entity, index for
    /// index with `availableAnimations`, and a note for each clip and image the converter could
    /// not use.
    private static func convertedSummary(
        _ validated: ModelSummary, _ result: GLTFConversionResult
    ) -> ModelSummary {
        // The validator named the clips of the GLB it wrote, in this order. GLTFKit2 fills in its
        // own name for an unnamed clip, so the converter's name cannot tell unnamed from named.
        func displayName(_ animation: GLTFConversionResult.Animation) -> String {
            validated.animationNames.indices.contains(animation.index)
                ? validated.animationNames[animation.index]
                : ModelSummary.animationDisplayName(animation.name, index: animation.index)
        }
        var summary = validated
        summary.animationNames = result.storedAnimations.map(displayName)
        let notes = result.skippedAnimations.map { ModelSummary.RenderNote.animationSkipped(displayName($0)) }
            + result.failedImages.map { ModelSummary.RenderNote.resourceMissing($0 ?? "An image") }
        for note in notes where !summary.renderNotes.contains(note) {
            summary.renderNotes.append(note)
        }
        return summary
    }

    private static let log = Log.logger("loader")

    /// A parsed asset and the scene to show. Not `Sendable`: it moves to the main actor once.
    struct ParsedAsset {
        let asset: GLTFAsset
        let scene: GLTFScene
        let summary: ModelSummary
    }

    @concurrent
    private static func parse(
        _ validate: @Sendable () throws(ModelLoadError) -> ValidatedBytes, limits: Limits
    ) async throws(ModelLoadError) -> sending ParsedAsset {
        let started = ContinuousClock.now
        let validated = try validate()
        try checkCancellation()
        let (parsed, dracoOverBudget) = DracoRegistration.withDecodeBudget(limits) {
            try GLTFAsset(data: validated.data, options: [:])
        }
        if dracoOverBudget { throw .overBudget("Draco-compressed geometry decodes past the limits") }
        let asset: GLTFAsset
        switch parsed {
        case .success(let value): asset = value
        case .failure(let error): throw loadError(forParseError: error as NSError)
        }
        guard let scene = asset.defaultScene ?? asset.scenes.first else { throw .notGLTF("no scene") }
        log.info("Validated and parsed in \(ContinuousClock.now - started, privacy: .public)")
        return ParsedAsset(asset: asset, scene: scene, summary: validated.summary)
    }

    static func loadError(forParseError error: NSError) -> ModelLoadError {
        let description = error.localizedDescription
        guard error.domain == GLTFErrorDomain else { return .conversionFailed(description) }
        switch error.code {
        case GLTFErrorCodeUnsupportedExtension:
            let names = extensionNames(inUnsupportedExtensionMessage: description)
            return names.isEmpty ? .conversionFailed(description) : .requiresExtension(names)
        case GLTFErrorCodeDataTooShort, GLTFErrorCodeUnknownFormat, GLTFErrorCodeInvalidJSON,
             GLTFErrorCodeInvalidGLTF, GLTFErrorCodeLegacyGLTF, GLTFErrorCodeNoDataToLoad:
            return .notGLTF(description)
        default:
            return .conversionFailed(description)
        }
    }

    /// GLTFKit2 (pinned) names the extensions only in its message, as an `NSArray` description:
    /// "Asset contains unsupported required extensions: ( EXT_a, \"EXT_b\" )".
    static func extensionNames(inUnsupportedExtensionMessage message: String) -> [String] {
        guard let open = message.lastIndex(of: "("), let close = message.lastIndex(of: ")"), open < close else {
            return []
        }
        let unwanted = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\""))
        return message[message.index(after: open)..<close]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: unwanted) }
            .filter { !$0.isEmpty }
    }

    @MainActor
    private static func drawnBounds(of entity: Entity) -> BoundingBox {
        let bounds = entity.visualBounds(relativeTo: nil)
        let isFinite = (0..<3).allSatisfy { bounds.min[$0].isFinite && bounds.max[$0].isFinite }
        guard isFinite, !bounds.isEmpty else {
            log.notice("Scene draws nothing; framing a unit box")
            return BoundingBox(min: SIMD3(repeating: -0.5), max: SIMD3(repeating: 0.5))
        }
        return bounds
    }

    private static func checkCancellation() throws(ModelLoadError) {
        if Task.isCancelled { throw .cancelled }
    }
}
