import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Images encoded in code by ImageIO, and headers that lie about them.
enum TestImages {
    static func encoded(_ type: UTType, width: Int = 2, height: Int = 2) -> Data {
        let pixels = [UInt8](repeating: 0x80, count: width * height * 4)
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        precondition(CGImageDestinationFinalize(destination))
        return output as Data
    }

    /// A real PNG whose IHDR (with a valid CRC) claims `width`×`height`.
    static func pngClaiming(width: UInt32, height: UInt32) -> Data {
        var png = encoded(.png)
        // Signature (8), IHDR length (4), "IHDR" (4), then width and height.
        let widthOffset = 16
        png.replaceSubrange(widthOffset..<(widthOffset + 8), with: bigEndian(width) + bigEndian(height))
        let crc = crc32(png[12..<29])
        png.replaceSubrange(29..<33, with: bigEndian(crc))
        return png
    }

    /// A KTX2 header and level index with one level of `levelBytes` bytes after it.
    static func ktx2(
        width: UInt32, height: UInt32, layers: UInt32, levelBytes: Int = 16, sgdByteLength: UInt64 = 0
    ) -> Data {
        var data = Data([0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A])
        let levelStart = 80 + 24
        // vkFormat (R8G8B8A8_UNORM), typeSize, width, height, depth, layers, faces, levels, scheme
        for field: UInt32 in [37, 1, width, height, 0, layers, 1, 1, 0] { data.appendLE(field) }
        for _ in 0..<4 { data.appendLE(UInt32(0)) }  // dfd and kvd offset and length
        data.appendLE(UInt64(0))  // sgd offset
        data.appendLE(sgdByteLength)
        data.appendLE(UInt64(levelStart))
        data.appendLE(UInt64(levelBytes))
        data.appendLE(UInt64(levelBytes))
        data.append(Data(count: levelBytes))
        return data
    }

    private static func bigEndian(_ value: UInt32) -> Data {
        Data([UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)])
    }

    private static func crc32(_ bytes: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }
}
