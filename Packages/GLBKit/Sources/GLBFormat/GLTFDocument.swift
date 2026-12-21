/// The typed view of a glTF 2.0 document that validation reads: every field that holds an index,
/// offset, length, count or stride in core glTF and in the extensions GLBFormat keeps. Fields
/// nothing references (names, factors, extras) are not modeled; they survive in the JSON object
/// the output is built from. Decoded after unmodeled extensions are stripped, so an extension
/// listed here is one that reaches the converter.
struct GLTFDocument: Decodable {
    var asset: Asset
    var scene: Int?
    var scenes: [Scene]?
    var nodes: [Node]?
    var meshes: [Mesh]?
    var accessors: [Accessor]?
    var bufferViews: [BufferView]?
    var buffers: [Buffer]?
    var images: [Image]?
    var textures: [Texture]?
    var samplers: [Sampler]?
    var materials: [Material]?
    var skins: [Skin]?
    var animations: [Animation]?
    var cameras: [Camera]?
    var extensions: RootExtensions?

    struct Asset: Decodable {
        var version: String
        var minVersion: String?
        var generator: String?
    }

    struct Scene: Decodable {
        var nodes: [Int]?
    }

    struct Node: Decodable {
        var children: [Int]?
        var mesh: Int?
        var skin: Int?
        var camera: Int?
        var matrix: [Double]?
        var translation: [Double]?
        var rotation: [Double]?
        var scale: [Double]?
        var weights: [Double]?
        var extensions: NodeExtensions?
    }

    struct NodeExtensions: Decodable {
        var lightsPunctual: LightReference?
        enum CodingKeys: String, CodingKey { case lightsPunctual = "KHR_lights_punctual" }
    }

    struct LightReference: Decodable {
        var light: Int
    }

    struct Mesh: Decodable {
        var primitives: [Primitive]
        var weights: [Double]?
    }

    struct Primitive: Decodable {
        var attributes: [String: Int]
        var indices: Int?
        var material: Int?
        var mode: Int?
        var targets: [[String: Int]]?
        var extensions: PrimitiveExtensions?
    }

    struct PrimitiveExtensions: Decodable {
        var draco: Draco?
        var gaussianSplatting: GaussianSplatting?
        enum CodingKeys: String, CodingKey {
            case draco = "KHR_draco_mesh_compression"
            case gaussianSplatting = "KHR_gaussian_splatting"
        }
    }

    struct Draco: Decodable {
        var bufferView: Int
        var attributes: [String: Int]
    }

    /// No references: the splat attributes are ordinary primitive attributes.
    struct GaussianSplatting: Decodable {}

    struct Accessor: Decodable {
        var bufferView: Int?
        var byteOffset: Int?
        var componentType: Int
        var normalized: Bool?
        var count: Int
        var type: String
        var max: [Double]?
        var min: [Double]?
        var sparse: Sparse?
    }

    struct Sparse: Decodable {
        var count: Int
        var indices: SparseIndices
        var values: SparseValues
    }

    struct SparseIndices: Decodable {
        var bufferView: Int
        var byteOffset: Int?
        var componentType: Int
    }

    struct SparseValues: Decodable {
        var bufferView: Int
        var byteOffset: Int?
    }

    struct BufferView: Decodable {
        var buffer: Int
        var byteOffset: Int?
        var byteLength: Int
        var byteStride: Int?
        var target: Int?
    }

    struct Buffer: Decodable {
        var byteLength: Int
        var uri: String?
    }

    struct Image: Decodable {
        var uri: String?
        var bufferView: Int?
        var mimeType: String?
        var name: String?
    }

    struct Texture: Decodable {
        var sampler: Int?
        var source: Int?
        var extensions: TextureExtensions?
    }

    struct TextureExtensions: Decodable {
        var basisu: ImageReference?
        var webp: ImageReference?
        enum CodingKeys: String, CodingKey {
            case basisu = "KHR_texture_basisu"
            case webp = "EXT_texture_webp"
        }
    }

    struct ImageReference: Decodable {
        var source: Int
    }

    struct Sampler: Decodable {
        var magFilter: Int?
        var minFilter: Int?
        var wrapS: Int?
        var wrapT: Int?
    }

    struct TextureInfo: Decodable {
        var index: Int
        var texCoord: Int?
        var extensions: TextureInfoExtensions?
    }

    struct TextureInfoExtensions: Decodable {
        var textureTransform: TextureTransform?
        enum CodingKeys: String, CodingKey { case textureTransform = "KHR_texture_transform" }
    }

    struct TextureTransform: Decodable {
        var texCoord: Int?
    }

    struct Material: Decodable {
        var pbrMetallicRoughness: PBRMetallicRoughness?
        var normalTexture: TextureInfo?
        var occlusionTexture: TextureInfo?
        var emissiveTexture: TextureInfo?
        var alphaMode: String?
        var extensions: MaterialExtensions?

        var textureInfos: [TextureInfo] {
            [pbrMetallicRoughness?.baseColorTexture, pbrMetallicRoughness?.metallicRoughnessTexture,
             normalTexture, occlusionTexture, emissiveTexture,
             extensions?.clearcoat?.clearcoatTexture, extensions?.clearcoat?.clearcoatRoughnessTexture,
             extensions?.clearcoat?.clearcoatNormalTexture].compactMap { $0 }
        }
    }

    struct PBRMetallicRoughness: Decodable {
        var baseColorTexture: TextureInfo?
        var metallicRoughnessTexture: TextureInfo?
    }

    struct MaterialExtensions: Decodable {
        var clearcoat: Clearcoat?
        enum CodingKeys: String, CodingKey { case clearcoat = "KHR_materials_clearcoat" }
    }

    struct Clearcoat: Decodable {
        var clearcoatTexture: TextureInfo?
        var clearcoatRoughnessTexture: TextureInfo?
        var clearcoatNormalTexture: TextureInfo?
    }

    struct Skin: Decodable {
        var inverseBindMatrices: Int?
        var skeleton: Int?
        var joints: [Int]
    }

    struct Animation: Decodable {
        var name: String?
        var channels: [Channel]
        var samplers: [AnimationSampler]
    }

    struct Channel: Decodable {
        var sampler: Int
        var target: ChannelTarget
    }

    struct ChannelTarget: Decodable {
        var node: Int?
        var path: String
    }

    struct AnimationSampler: Decodable {
        var input: Int
        var output: Int
        var interpolation: String?
    }

    struct Camera: Decodable {
        var type: String
        var perspective: Perspective?
        var orthographic: Orthographic?
    }

    struct Perspective: Decodable {
        var aspectRatio: Double?
        var yfov: Double
        var zfar: Double?
        var znear: Double
    }

    struct Orthographic: Decodable {
        var xmag: Double
        var ymag: Double
        var zfar: Double
        var znear: Double
    }

    struct RootExtensions: Decodable {
        var lightsPunctual: Lights?
        enum CodingKeys: String, CodingKey { case lightsPunctual = "KHR_lights_punctual" }
    }

    struct Lights: Decodable {
        var lights: [Light]
    }

    struct Light: Decodable {
        var type: String
        var range: Double?
    }
}
