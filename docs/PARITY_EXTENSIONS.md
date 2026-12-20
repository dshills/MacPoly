# Extension workers, API v1

In the Extensions window, choose **Review package** and select one of the samples in [Examples/Extensions](../Examples/Extensions). Inspect its identifier, permissions, code and digest. Installation stores those reviewed bytes and leaves the extension disabled. **Grant** enables the requested permissions for the open document for this app session. A grant applies to one document at a time. Run a preview, inspect the proposed commands and explicitly apply or discard them.

* [Lift](../Examples/Extensions/Lift.mpx) adds a height slider. Select one or more objects, choose a height and run the panel.
* [Number](../Examples/Extensions/Number.mpx) renames the selected objects in document order.
* [Markers](../Examples/Extensions/Markers.mpx) reads [markers.json](../Examples/Extensions/markers.json) and creates three cubes. Choose the file on each import. The worker receives its contents without its path.

Each accepted document edit creates one undo group. A selection-only operation changes selection without creating an edit. Disabling, revoking or closing the window cancels pending work. Safe mode blocks grants and execution, revokes existing grants and persists across launches. Launch with `MACPOLY_SAFE_MODE=1` to force safe mode. Leaving safe mode requires new grants. Opening a project never installs or launches these scripts.

## Contract

A .mpx file is a UTF-8 JSON manifest with an inline JavaScript function body. Use the exact fields in the three examples. API v1 accepts `panel`, `operation` and `importer`. Controls are bounded numeric sliders. The script receives these two arguments.

* `input` supplies API version, permitted operation names, 256 fresh UUID strings in `ids`, and slider values in `controls`. With `document.read`, `objects` lists object IDs, names, translation, scale and selection flags. Without that grant, assets already in the document cannot be addressed.
* `api.readFile()` returns one explicitly selected regular UTF-8 text file up to 1 MiB for importers with `file.read`. No directories, ambient file APIs, network grants, native callbacks or process APIs are offered. API v1 rejects a network request in the manifest. Separate Python automation clients use the command registry outside this JavaScript host. Blender add-ons require porting.

Return a version 1 command envelope with up to 512 commands. The worker allowlist covers `object.add`, `object.transform`, `object.rename` and `selection.set`. Allocate object and mesh IDs for new primitives from different unused entries in `input.ids`. Target only IDs already disclosed or allocated in the batch. The host parses and checks the response, supplies the undo label, and invokes the shared automation registry. Any unknown operation, invalid field, missing grant, changed selection or stale document aborts the edit. A preview cannot be reused.

## Runtime boundaries

Each preview launches a fresh child with a standalone macOS JavaScriptCore context, an empty environment, root working directory and closed inherited descriptors except private standard streams. The host passes bounded JSON through unlinked files. It enforces a 100–10,000 ms wall deadline, polls resident memory every 8 ms with a 192 MiB threshold, limits replies to 1 MiB and kills expired or cancelled workers. The child sets CPU and output file limits. Memory sampling can miss brief spikes. Two consecutive execution failures suspend the grant until reviewed again. Activity history keeps 64 process-local entries with validated IDs, timestamps and host status codes. Worker exception strings, file contents and paths stay out of the activity history.

The app starts only `Contents/Helpers/macpoly-extension-worker`. Neither the app executable nor the CLI interprets extension code. Before handing over input the host checks the suspended process's code signature, bundle ID, runtime metadata and sole entitlement, `com.apple.security.app-sandbox`. A host with a signing team also checks the worker’s team and Apple trust anchor. Ad-hoc builds cannot establish a publisher identity. A missing or invalid worker blocks extensions. Normal app and CLI operations remain independent of it.

macOS provides [App Sandbox](https://developer.apple.com/documentation/xcode/configuring-the-macos-app-sandbox) for the helper with no network or user-selected file entitlements. The host reads only the explicitly chosen file and sends its contents. The OS still permits some access, including the [worker’s own container](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox). Before evaluating script code, the unprivileged worker sets and reads back hard and soft [resource limits](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/setrlimit.2.html) of zero for new descriptors, child processes and core dumps. Open streams remain available. Descriptor limits alone cannot restrict all path operations or prevent replacement of the running process image. Only use trusted scripts. An engine compromise, malicious local replacement on a development machine, or every possible channel of communication is outside the verification below.

## Q31 and Q34 verification

Build the app after running `Scripts/bootstrap.sh`. Use a normal user session. A pre-existing outer process sandbox can prevent macOS from initializing the worker's sandbox. Exercise the signed binary embedded in the app, then repeat the checks on the staged distribution. For the probe, keep the original compiled modules in `products` when replacing `worker` with the staged path.

```sh
set -eu
products=.build/DerivedData/Build/Products/Debug
worker="$products/MacPoly.app/Contents/Helpers/macpoly-extension-worker"
scratch=$(mktemp -d)
printf 'external test only\n' > "$scratch/canary"
test -r "$scratch/canary"
codesign --verify --strict "$worker"
codesign --display --entitlements - "$worker"
env -i "$worker" --check-isolation "$scratch/canary"
xcrun swiftc -swift-version 6 -parse-as-library -target arm64-apple-macos15.0 \
  -I "$products" -I Sources/PolyGeometry/include -L "$products" \
  -lPolyCore -lPolyGeometry -lc++ Scripts/Parity/extensions.swift -o "$scratch/extensions"
"$scratch/extensions" Examples/Extensions "$worker"
```

The native self-test requires OS permission denial for opening the readable canary outside the helper directory and connecting to the loopback address. It checks new file and socket creation after lowering limits and rejects a successful spawn of `/usr/bin/true`. Success returns zero. The probe tests all three samples, refusal of an unrelated executable, unauthorized inputs and operations, interrupted work, undo, stale approval, one-shot review, cancellation ownership, bounded restarts and safe-mode reopen.

Packaging re-signs the worker with its own entitlement before signing the host. The package manifest and benchmark identity carry its digest. A local ad-hoc check provides no Developer ID, notarization, clean-account installation or upgrade evidence. Verify these independently, including a new worker launch after upgrade.
