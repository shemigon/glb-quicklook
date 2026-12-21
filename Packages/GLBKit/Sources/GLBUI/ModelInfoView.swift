import GLBFormat
import SwiftUI

/// What the file holds: counts, animations, the tool that wrote it, and what is approximate.
struct ModelInfoView: View {
    let summary: ModelSummary
    /// The animations, named as the clip menu names them.
    let clips: [PlaybackController.Clip]
    let approximateRenderNotes: [String]?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(summary.fileName)
                .font(.headline)
                .lineLimit(2)
                .truncationMode(.middle)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                row("Triangles", summary.triangleCount)
                row("Vertices", summary.vertexCount)
                row("Meshes", summary.meshCount)
                row("Primitives", summary.primitiveCount)
                row("Materials", summary.materialCount)
                row("Textures", summary.textureCount)
                row("Nodes", summary.nodeCount)
                if let generator = summary.generator, !generator.isEmpty {
                    GridRow {
                        Text("Created with").foregroundStyle(.secondary)
                        Text(generator).textSelection(.enabled)
                    }
                }
            }

            if !clips.isEmpty {
                section("Animations") {
                    ForEach(clips) { clip in
                        Text(clip.name)
                    }
                }
            }

            if let approximateRenderNotes {
                section("Approximate render") {
                    RenderNotesList(notes: approximateRenderNotes)
                }
            }
        }
        .font(.callout)
        .padding()
        .frame(minWidth: 240, maxWidth: 320, alignment: .leading)
    }

    private func row(_ title: String, _ value: Int) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value.formatted())
                .monospacedDigit()
                .gridColumnAlignment(.trailing)
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }
}

/// The reasons a render is approximate, one per line.
struct RenderNotesList: View {
    let notes: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                Text(note)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
    }
}
