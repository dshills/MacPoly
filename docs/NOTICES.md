# Third-party notices and dependency policy

MacPoly.app and its bundled macpoly CLI include two third-party source components in PolyGeometry. They use Apple system libraries and frameworks on macOS 15 and later, including AppKit, Metal, ImageIO, AVFoundation, Accelerate, CryptoKit, zlib and libc++. No separate codec installation is required. The optional Blender test tools, Python integration clients and external applications are distributed separately.

## 1. Bundled components

### meshoptimizer v1.3

MacPoly imports compressed glTF buffers with the codec subset of meshoptimizer by Arseny Kapoulkine. The [source record](third-party/meshoptimizer/PROVENANCE.md) identifies upstream commit `9e1f07b159d3cb777f1c67ed31fc11fd117986f4`, the archive digest and the selected files.

```text
MIT License

Copyright (c) 2016-2026 Arseny Kapoulkine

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

### Zstandard 1.6.0

MacPoly reads Zstandard-compressed Blender files with the decompression-only amalgamation. The [source and build record](PARITY_BLEND.md) identifies the upstream archive and generated decoder digests. This distribution uses the BSD license option.

```text
BSD License

For Zstandard software

Copyright (c) Meta Platforms, Inc. and affiliates. All rights reserved.

Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the following conditions are met:

 * Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

 * Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

 * Neither the name Facebook, nor Meta, nor the names of its contributors may
   be used to endorse or promote products derived from this software without
   specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

---

## 2. Build & Development Tools (Not Bundled at Runtime)

The following tools are used strictly at build time or during external QA verification and are **not** linked into or redistributed with MacPoly:

### XcodeGen (Build-Time Project Generator)

- **Usage:** Generates `MacPoly.xcodeproj` reproducibly from `project.yml` via `Scripts/bootstrap.sh`.
- **Pinned Version:** `2.49.x`
- **Project URL:** https://github.com/yonaskolb/XcodeGen
- **License:** MIT License

```text
MIT License

Copyright (c) 2017 Yonas Kolb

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

### Apple Developer Tools (Build-Time Only)

- **Usage:** `xcodebuild`, `swiftc`, `clang++`, `metal`, `metallib`, `codesign`, `notarytool`, and `stapler` from Xcode 16+ / macOS 15+ SDK.
- **License:** Apple Xcode and Apple SDKs Agreement.

### External Interoperability Verification Tools (QA Only, Never Bundled)

Per `ACCEPTANCE.md` (`T11`, `QA-01`), exported `.glb` and `.obj` fixtures are validated externally using independent tools during release qualification:

- **Khronos glTF-Validator** — https://github.com/KhronosGroup/glTF-Validator (Apache License 2.0)
- **Godot Engine** — https://godotengine.org (MIT License)
- **Blender** — https://www.blender.org (GNU General Public License v3.0 or later)

None of these tools are required to install or run MacPoly, and none of their source code or binaries are included in MacPoly.

---

## 3. Policy for Future Third-Party Dependency Adoption (`ARCH-01`)

Each new bundled dependency must satisfy the following requirements before merging.

1. **Version Pinning:** Pin an exact release tag and commit/archive SHA-256 digest.
2. **License Compatibility:** Confirm compatibility with closed/direct-download notarized macOS distribution (permissive licenses such as MIT, BSD, Apache 2.0, Zlib, or MPL-2.0 with compliance). Reject copyleft licenses incompatible with the distribution model.
3. **Notice Update:** Add the library's exact copyright notice and full license text to this `docs/NOTICES.md` file (which is bundled into `MacPoly.app/Contents/Resources/Docs/NOTICES.md`).
4. **Equivalence & Bounds Testing:** Verify numerical equivalence against MacPoly fixtures and enforce `DOC-02` / `ARCH-04` untrusted-input bounds before allocation.
