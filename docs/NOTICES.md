# Third-Party Notices & Dependency Policy

**Product:** MacPoly 1.0 (`MacPoly.app` and bundled `macpoly` CLI)
**Baseline:** 1.0 · **Policy Reference:** `SPEC.md` (`ARCH-01`, `SHIP-01`)

---

## 1. Runtime Dependencies: Zero External Third-Party Libraries

MacPoly 1.0 ships with **zero external third-party runtime dependencies**.

Both `MacPoly.app` and the bundled `macpoly` command-line executable link exclusively against first-party MacPoly source modules (`PolyGeometry`, `PolyCore`, `PolyEvaluation`, `PolyStorage`, `PolyExchange`, `PolyMetal`, `PolyJobs`, `MacPoly`, `MacPolyCLI`) and standard **Apple macOS system frameworks & libraries** provided by macOS 15.0+:

- `AppKit.framework`
- `SwiftUI.framework`
- `Foundation.framework`
- `Metal.framework`
- `MetalKit.framework`
- `CoreGraphics.framework`
- `ImageIO.framework`
- `CryptoKit.framework`
- `UniformTypeIdentifiers.framework`
- `simd` / `Accelerate` (Apple system headers)
- `libc++` (Apple LLVM C++20 standard library)

No third-party dynamic libraries, static libraries, embedded scripting runtimes (e.g., Python), or external rendering engines (e.g., Blender) are bundled in the MacPoly distribution disk image.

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

If a future milestone or post-1.0 release adopts a third-party library (for example, a sparse linear solver or exact Boolean predicate kernel inside `PolyGeometry`), it MUST satisfy all of the following before merging:

1. **Version Pinning:** Pin an exact release tag and commit/archive SHA-256 digest.
2. **License Compatibility:** Confirm compatibility with closed/direct-download notarized macOS distribution (permissive licenses such as MIT, BSD, Apache 2.0, Zlib, or MPL-2.0 with compliance). Reject copyleft licenses incompatible with the distribution model.
3. **Notice Update:** Add the library's exact copyright notice and full license text to this `docs/NOTICES.md` file (which is bundled into `MacPoly.app/Contents/Resources/Docs/NOTICES.md`).
4. **Equivalence & Bounds Testing:** Verify numerical equivalence against MacPoly fixtures and enforce `DOC-02` / `ARCH-04` untrusted-input bounds before allocation.
