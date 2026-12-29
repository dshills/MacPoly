#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
mkdir -p .build/tmp .build/module
export TMPDIR="$PWD/.build/tmp/"
p="${P:-$PWD/.build/DD/Build/Products/Debug}"
sources=(Scripts/Iona/main.swift)
tool=iona
if [[ "${1:-}" == pearl ]]; then
    sources=(Scripts/Iona/{Pearl,Waves,Relief,Styled}.swift)
    tool=pearl
elif [[ "${1:-}" == mouth ]]; then
    sources=(Scripts/Iona/{Pearl,Waves,Mouth}.swift)
    tool=mouth
elif [[ "${1:-}" == chin ]]; then
    sources=(Scripts/Iona/{Pearl,Waves,Chin}.swift)
    tool=chinpass
elif [[ "${1:-}" == silk ]]; then
    sources=(Scripts/Iona/{Pearl,Waves,Silk,Nose,Flax}.swift)
    tool=silkpass
elif [[ "${1:-}" == eyes ]]; then
    sources=(Scripts/Iona/{Pearl,Waves,Flax,Eyes}.swift)
    tool=eyepass
elif [[ "${1:-}" == gossamer ]]; then
    sources=(Scripts/Iona/{Pearl,Waves,Flax,Gossamer}.swift)
    tool=gossamerpass
elif [[ "${1:-}" == contour ]]; then
    sources=(Scripts/Iona/Contour/main.swift)
    tool=contourpass
elif [[ "${1:-}" == daylight ]]; then
    sources=(Scripts/Iona/SkinField.swift Scripts/Iona/Daylight/main.swift)
    tool=daylightpass
elif [[ "${1:-}" == strandcheck ]]; then
    sources=(Scripts/Iona/Filaments/Check.swift)
    tool=strandcheck
elif [[ "${1:-}" == strandshots ]]; then
    sources=(Scripts/Iona/Filaments/Shots.swift)
    tool=strandshots
elif [[ "${1:-}" == filaments ]]; then
    sources=(Scripts/Iona/Filaments/main.swift)
    tool=filamentpass
elif [[ "${1:-}" == dental ]]; then
    sources=(Scripts/Iona/Dental/main.swift)
    tool=dentalpass
elif [[ "${1:-}" == smile ]]; then
    sources=(Scripts/Iona/Smile/main.swift)
    tool=smilestudy
elif [[ "${1:-}" == optics ]]; then
    sources=(Scripts/Iona/EyeFrame.swift Scripts/Iona/Optics/{Optics,main}.swift)
    tool=opticpass
elif [[ "${1:-}" == wrinkles ]]; then
    sources=(Scripts/Iona/Expression/main.swift)
    tool=wrinklepass
elif [[ "${1:-}" == dermis ]]; then
    sources=(Scripts/Iona/SkinField.swift Scripts/Iona/Dermis/main.swift)
    tool=dermispass
elif [[ "${1:-}" == brows ]]; then
    sources=(Scripts/Iona/EyeFrame.swift Scripts/Iona/Brows/{Brows,main}.swift)
    tool=browpass
elif [[ "${1:-}" == orbit ]]; then
    sources=(Scripts/Iona/EyeFrame.swift Scripts/Iona/Orbit/{Orbit,main}.swift)
    tool=orbitpass
elif [[ "${1:-}" == gaze ]]; then
    sources=(-parse-as-library Scripts/Iona/{EyeFrame,Orbit/Orbit,Brows/Brows,Optics/Optics,Gaze/Cameras,Gaze/Fit}.swift)
    tool=gazepass
elif [[ "${1:-}" == foundation ]]; then
    sources=(Scripts/Iona/Foundation/main.swift)
    tool=foundation
elif [[ "${1:-}" == gazeshots ]]; then
    sources=(Scripts/Iona/{EyeFrame,Gaze/Cameras,Gaze/main}.swift)
    tool=gazeshots
elif [[ "${1:-}" == review ]]; then
    sources=(-parse-as-library Scripts/Iona/Review.swift)
    tool=review
fi
xcrun swiftc -j 2 -swift-version 5 -O -target arm64-apple-macos15.0 -module-cache-path "$PWD/.build/module" -I "$p" -I Sources/PolyGeometry/include -L "$p" "${sources[@]}" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o .build/"$tool"
