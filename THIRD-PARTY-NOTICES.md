# Third-party notices

GLBLook is licensed under the MIT License (see [LICENSE](LICENSE)). It includes or links the
software and data below. Each is used under its own licence, reproduced or referenced here.

| Component | Author | Licence | Source |
|---|---|---|---|
| GLTFKit2 | Warren Moore | MIT | https://github.com/warrenm/GLTFKit2 |
| DracoSwift | Warren Moore | Apache-2.0 | https://github.com/warrenm/DracoSwift |
| Draco | Google | Apache-2.0 | https://github.com/google/draco |
| HDR environment map | Poly Haven | CC0 1.0 | https://polyhaven.com |

## GLTFKit2

https://github.com/warrenm/GLTFKit2

GLTFKit2 0.5.16 is linked as a binary XCFramework (Swift package, pinned to the exact version
and revision in `Packages/GLBKit/Package.resolved`; the XCFramework's checksum is declared in
GLTFKit2's own `Package.swift` at that revision, and SwiftPM verifies the download against it).

Two of its Swift source files are vendored, each with the upstream copyright and licence header:

- `Packages/GLBKit/Sources/GLTFConverter/GLTFRealityKit.swift` — the RealityKit converter
- `Packages/GLBKit/Sources/GLTFConverter/GLTFAnimationHelpers.swift` — animation sampling helpers

Both are modified for GLBLook: errors are thrown instead of crashing, accessor reads are
bounds-checked, conversion can be cancelled, and logging was added. `GLBLook:` comments in the
source explain the main changes; not every modified line carries one.

Licence text (from the upstream `LICENSE` file):

```text
MIT License

Copyright (c) 2021 Warren Moore

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## DracoSwift

https://github.com/warrenm/DracoSwift — by Warren Moore.

DracoSwift packages the Draco C++ library as an XCFramework Swift package. Its README states it
is licensed under the same terms as Draco (Apache License 2.0). The repository's `LICENSE`
file is the unmodified Apache License 2.0 text and names no copyright holder in its appendix.
DracoSwift 1.5.9 is a Swift package dependency, pinned to the exact version (revision
`61b625a44a3b1f6256dc13008686cc7e73192883`). It ships Draco 1.5.9 as a prebuilt static library;
GLBLook links it into its own Draco decoder plugin. A Draco security release upstream triggers a
dependency bump.

```text
Licensed under the Apache License, Version 2.0 (the "License");
you may not use this software except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
```

The full Apache License 2.0 text: https://www.apache.org/licenses/LICENSE-2.0.txt
(also the `LICENSE` file in the DracoSwift repository).

## Draco

https://github.com/google/draco — Copyright Google Inc. and other contributors (per the
project's `AUTHORS` file).

Draco is licensed under the Apache License 2.0. The Draco repository has no `NOTICE` file, so there is
no NOTICE text to reproduce. Its `LICENSE` file also carries notices for third-party files
under `docs/` (ASCIIMathML.js and pygments styles); those files are documentation assets and
are not part of GLBLook.

```text
Licensed under the Apache License, Version 2.0 (the "License");
you may not use this software except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
```

The full Apache License 2.0 text: https://www.apache.org/licenses/LICENSE-2.0.txt
(also the `LICENSE` file in the Draco repository).

## HDR environment map (Poly Haven)

GLBLook ships one HDR environment map from Poly Haven: "Studio Small 09" by Sergej Majboroda,
1K resolution, bundled as `studio_small_09_1k.hdr`. Source:
https://polyhaven.com/a/studio_small_09

Poly Haven assets are released under CC0 1.0 Universal (public domain dedication):
https://creativecommons.org/publicdomain/zero/1.0/. No attribution is required; it is given
here as a courtesy.
