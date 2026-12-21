# GLBLook — Quick Look preview for GLB and glTF files on macOS

GLBLook lets you preview `.glb` files on a Mac. Select a 3D model in Finder, press Space, and
Quick Look shows it: you can orbit, pan and zoom. It also gives glTF and GLB files real
thumbnails and icons in Finder. It is a Quick Look extension (plugin) for glTF 2.0 models,
and it renders them with Apple's RealityKit, with no web view and no network.

![GLBLook previewing a 3D model in Quick Look on macOS](docs/screenshots/quicklook-preview.png)

![GLBLook thumbnails for glTF and GLB files in a Finder window](docs/screenshots/finder-thumbnails.png)

macOS 15+ · free and open source (MIT) · signed and notarized · works offline

[Download the latest release](https://github.com/shemigon/glb-quicklook/releases)

## How do I preview GLB files on macOS?

1. [Install GLBLook](#install).
2. In Finder, select a `.glb` or `.gltf` file.
3. Press Space.

In the preview you can:

- Orbit, pan and zoom with the trackpad or mouse.
- Reset the camera.
- See model info: meshes, triangles, materials and animations.
- Play animations, with play/pause, a scrubber and a clip picker. If Reduce Motion is on,
  animations do not start by themselves.

If the file uses features GLBLook draws approximately, or cannot draw, an "Approximate render"
indicator appears. See [Which glTF features are supported?](#which-gltf-features-are-supported).

Finder thumbnails and file icons work the same way: no setup beyond installing the app.

## Install

Requirements: macOS 15 Sequoia or later, on Apple silicon or Intel.

1. Download the latest `GLBLook-<version>.dmg` from [GitHub Releases](https://github.com/shemigon/glb-quicklook/releases).
2. Open the DMG and drag GLBLook to Applications.
3. Open GLBLook once. This registers its extensions with macOS.
4. In Finder, select a `.glb` file and press Space.

If previews do not appear:

- Open System Settings > General > Login Items (Login Items & Extensions on macOS 15). Under
  Extensions > By App, click the ⓘ next to GLBLook and turn on both Quick Look extensions.
- Or run `qlmanage -r` in Terminal to reset Quick Look.

If Finder still shows plain icons for `.glb` files, the thumbnail service is still using the
handler it picked before GLBLook was installed. Log out and back in, or run
`killall com.apple.quicklook.ThumbnailsAgent` in Terminal; macOS restarts it on demand.

GLBLook is signed with a Developer ID ("Up To Speed LLC") and notarized by Apple. It is
distributed as a DMG on GitHub Releases. It is not on the Mac App Store.

## Does it work offline?

Yes. GLBLook does everything on your Mac. The app and both of its extensions are sandboxed and
have no network entitlement, so they cannot open a network connection. There is no web view.

## Which glTF features are supported?

| Feature | Status |
|---|---|
| Meshes | Supported |
| PBR metallic-roughness materials | Supported |
| Textures | Supported |
| Skinning | Supported |
| Morph targets (blend shapes) | Supported |
| Node animations | Supported |
| `KHR_draco_mesh_compression` | Supported |
| `KHR_materials_clearcoat` | Approximate. The clearcoat normal map is ignored. |
| `KHR_materials_unlit` | Supported |
| `KHR_lights_punctual` | Supported |
| `KHR_materials_transmission` | Approximate |
| `KHR_texture_transform` | Approximate. Offset, scale and rotation are ignored. |
| KTX2 textures (`KHR_texture_basisu`) | Supported |
| WebP textures (`EXT_texture_webp`) | Supported |
| `KHR_mesh_quantization` | Approximate. Quantized positions and normals are not read. |
| Sheen, specular, IOR, volume, iridescence, anisotropy | Approximate. The base material is drawn without them. |
| `EXT_meshopt_compression`, `KHR_meshopt_compression` | Not supported. A file that requires it shows a message naming the extension. |

"Approximate" means the model opens, but that feature is drawn differently from the glTF
specification. GLBLook shows the "Approximate render" indicator when this happens.

## Why does my .gltf say to open it in GLBLook?

A `.gltf` file can keep its data inside the file (embedded `data:` URIs), or in separate files
next to it (`.bin` buffers and texture images).

- `.glb` files, and `.gltf` files with embedded data, preview in Quick Look.
- A `.gltf` that keeps its data in separate files cannot be read by a sandboxed Quick Look
  extension. Quick Look shows "Textures and buffers are in separate files". Open the file in
  the GLBLook app instead: Control-click it in Finder and choose Open With › GLBLook. The app
  asks once for access to the folder, through the standard macOS Open panel.

This is deliberate. Finder thumbnails run on every file you browse, without a click. So the
extensions are given no access beyond the file itself.

## Verify the download

Each release publishes the DMG's SHA-256. In the folder with the download:

```sh
# Check the SHA-256 against the published .sha256 file
shasum -a 256 -c GLBLook-<version>.dmg.sha256

# Check the Developer ID signature and notarization.
# Expect: source=Notarized Developer ID
spctl -a -t open --context context:primary-signature -vv GLBLook-<version>.dmg

# Check that the notarization ticket is stapled
xcrun stapler validate GLBLook-<version>.dmg
```

Replace `<version>` with the version you downloaded. The app inside the DMG is stapled too, so it
opens without a network connection.

## Build from source

You need Xcode 26 or later (the macOS 26 SDK); the app itself runs on macOS 15 and later.

```sh
brew install xcodegen
xcodegen generate
open GLBLook.xcodeproj    # scheme: GLBLook
```

To sign with your own team, create `Config/Local.xcconfig` (it is gitignored):

```text
DEVELOPMENT_TEAM = <your team id>
BUNDLE_ID_PREFIX = <your reverse-DNS prefix>
CODE_SIGN_IDENTITY = Developer ID Application: <your name> (<your team id>)
```

Run the tests:

```sh
swift test --package-path Packages/GLBKit
```

## Uninstall

1. Quit GLBLook.
2. Move `/Applications/GLBLook.app` to the Trash.
3. Run `qlmanage -r` in Terminal.

## Security

Finder thumbnails parse every glTF file you browse, without a click, so GLBLook treats every file
as hostile:

- The app and both extensions are sandboxed, with no network access and no file access beyond
  the file being previewed (the app reads a model's folder only after you choose it).
- Before any parser sees a file, GLBLook checks its structure: every index, offset and length,
  image dimensions, node graph depth and cycles, and size limits on buffers, triangles, textures,
  animations and decoded Draco data. Extensions it does not check are removed.
- Known limitation: the Draco decoder allocates its working memory while it decodes, before
  GLBLook's limit on decoded size applies. A hostile Draco file can make a preview or thumbnail
  process run out of memory, and macOS then ends that process. It cannot read other files or
  reach the network.

Report security issues through GitHub's private vulnerability reporting on this repository.

## Privacy

GLBLook has no analytics and no network access. Nothing leaves your Mac.

## License and credits

GLBLook is released under the [MIT License](LICENSE). It uses GLTFKit2, DracoSwift, Draco and
one Poly Haven HDR environment map. Their licences are in
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

The sample models in the screenshots come from the
[Khronos glTF Sample Assets](https://github.com/KhronosGroup/glTF-Sample-Assets), all
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).

- [Avocado](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/Avocado), [Boom Box](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/BoomBox) and [Water Bottle](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/WaterBottle): Microsoft, 2017
- [Sheen Chair](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/SheenChair): Eric Chadwick, 2020, for Wayfair, LLC
- [Toy Car](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/ToyCar): Guido Odendahl and Eric Chadwick, 2020
