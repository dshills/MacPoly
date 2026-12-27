#!/bin/bash
# Exercise only Studio tests against an already-built, testable Debug app.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${MACPOLY_DERIVED_DATA:?Set MACPOLY_DERIVED_DATA to the DerivedData directory for the Debug app}"
products="$MACPOLY_DERIVED_DATA/Build/Products/Debug"
if [[ ! -f "$products/libPolyMCP.a" ]]; then
    echo "Build the MacPoly scheme in Debug before running this check." >&2
    exit 1
fi
root="${MACPOLY_REPORTS_DIR:-$MACPOLY_DERIVED_DATA/StudioChecks}"
mkdir -p "$root"
run="$(mktemp -d "$root/character-studio.XXXXXX")"
echo "Reports and disposable evidence in $run"
scratch="$run/tmp/"
if [[ "${TMPDIR:-}" == "$PWD/.build/tmp/" ]]; then scratch="$TMPDIR"; fi
export TMPDIR="$scratch" TEMP="$scratch" TMP="$scratch" HOME="$run/home" CFFIXED_USER_HOME="$run/home"
export XDG_CACHE_HOME="$run/cache" MACPOLY_STUDIO_EVIDENCE="$run/fixture"
mkdir -p "$TMPDIR" "$HOME" "$XDG_CACHE_HOME" "$MACPOLY_STUDIO_EVIDENCE"
dev="$(xcode-select -p)/Platforms/MacOSX.platform/Developer"
bundle="$run/StudioChecks.xctest"
mkdir -p "$bundle/Contents/MacOS"
cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>StudioChecks</string>
<key>CFBundleIdentifier</key><string>com.macpoly.StudioChecks</string>
<key>CFBundlePackageType</key><string>BNDL</string>
</dict></plist>
PLIST
xcrun swiftc -j 2 -swift-version 6 -enable-upcoming-feature ExistentialAny -target arm64-apple-macos15.0 \
    -module-name StudioChecks -emit-library -Xlinker -bundle -Xlinker -no_warn_duplicate_libraries \
    -module-cache-path "$XDG_CACHE_HOME/Swift" -I "$products" -I Sources/PolyGeometry/include \
    -F "$dev/Library/Frameworks" -I "$dev/usr/lib" -L "$dev/usr/lib" -L "$products" \
    -lPolyMCP -lPolyJobs -lPolyMetal -lPolyExchange -lPolyAutomation -lPolyEvaluation -lPolyStorage -lPolyCore -lPolyGeometry -lc++ \
    -framework XCTest -Xlinker -rpath -Xlinker "$dev/Library/Frameworks" -Xlinker -rpath -Xlinker "$dev/usr/lib" \
    Tests/PolyCoreTests/DynamicBoneTests.swift Tests/PolyEvaluationTests/DynamicMotionTests.swift \
    Tests/PolyEvaluationTests/BreastDynamicsTests.swift Tests/PolyExchangeTests/BodyDynamicsDeliveryTests.swift \
    Tests/PolyEvaluationTests/Studio*Tests.swift Tests/PolyEvaluationTests/RiggingSkinningTests.swift \
    Tests/PolyExchangeTests/Studio*Tests.swift \
    Tests/PolyExchangeTests/GLBCharacterTests.swift Tests/PolyExchangeTests/FBXFixture.swift \
    Tests/PolyMCPTests/CharacterToolTests.swift Tests/PolyMCPTests/ScriptToolsTests.swift \
    -o "$bundle/Contents/MacOS/StudioChecks"

suites=(StudioArmClearanceTests StudioWearTests StudioPoseClothingTests StudioLowerBodyTests StudioUpperBodyTests StudioHandAnimationTests StudioBodyShapingTests StudioBodyProfileTests StudioContourTests StudioPerformanceTests StudioEyeAnimationTests StudioCombTests StudioMotionRefinementTests StudioCharacterTests StudioDeliveryTests StudioDentitionTests StudioGarmentTests ScriptToolsTests/testTheGuideCountsTheTools)
suites+=(GLBCharacterTests/testTheRateComesFromTheFile GLBCharacterTests/testRunsComeBackOnTheirOwnFrames)
suites+=(RiggingSkinningTests/testLBSAndDualQuaternionSkinningAndShapeKeys RiggingSkinningTests/testDenseSkinningCacheValidatesOrderedVertexIDs)
while read -r method; do
    suites+=("CharacterToolTests/$method")
done < <(awk '/func testStudio/ { sub(/\(.*/,"",$2); print $2 }' Tests/PolyMCPTests/CharacterToolTests.swift)
if [[ "${MACPOLY_STUDIO_DYNAMICS:-0}" == 1 ]]; then
    suites=(DynamicBoneTests DynamicMotionTests BreastDynamicsTests BodyDynamicsDeliveryTests)
    while read -r method; do
        suites+=("CharacterToolTests/$method")
    done < <(awk '/func testStudio(NaturalV1|Dynamics|Upper|Lower|MotionMask)/ { sub(/\(.*/,"",$2); print $2 }' Tests/PolyMCPTests/CharacterToolTests.swift)
elif [[ "${MACPOLY_STUDIO_FINGER_DRAG:-0}" == 1 ]]; then
    suites=(StudioHandAnimationTests StudioCharacterTests/testSingleFingerKeepsOtherDigitsAndKeysEveryClip
            StudioCharacterTests/testHandPoseCanBeClearedWithoutChangingTheCachedRig
            StudioUpperBodyTests/testKeyedWristHeadAndFingerInInsertedAndReopenedGLB)
elif [[ "${MACPOLY_STUDIO_FIGURE:-0}" == 1 ]]; then
    suites=(StudioBodyShapingTests StudioBodyProfileTests/testIsolatedRestDepthAndFittedSurfacesOnBothStyles
            StudioBodyProfileTests/testFigureEndpointsAndDressedDraftAreIndependentOfPreviousDragSamples
            StudioBodyProfileTests/testInnerHemDoesNotChangeCoverageOrOuterRows
            StudioWearTests/testCoverageAndMotionInvalidation StudioContourTests/testDefaultEncodingResetAndInvalidOffsets)
elif [[ "${MACPOLY_STUDIO_PORTRAIT:-0}" == 1 ]]; then
    suites=(StudioContourTests StudioPerformanceTests/testNaturalFacePreviewUpdatesOnSameMeshAndLoopsToFirstPose
            StudioCharacterTests/testExpressionSidesDriveSeparateMorphsAndSurviveReopen)
elif [[ -n "${MACPOLY_STUDIO_ARM_INPUT:-}" ]]; then
    suites=(StudioArmClearanceTests StudioWearTests/testCoverageAndMotionInvalidation
            StudioUpperBodyTests/testArmPlaneLimitsSpineAndIdleLoop StudioUpperBodyTests/testKeyedWristHeadAndFingerInInsertedAndReopenedGLB
            StudioPoseClothingTests/testRangeCoverageUsesProjectedJointKeysAndOnlyPlayableFrames)
elif [[ -n "${MACPOLY_STUDIO_WEAR_INPUT:-}" ]]; then
    suites=(StudioWearTests StudioBodyProfileTests StudioPoseClothingTests/testRangeCoverageUsesProjectedJointKeysAndOnlyPlayableFrames
            StudioCharacterTests/testLocalMotionFitRechecksAllWaveFramesWithoutHidingGeometry)
elif [[ "${MACPOLY_STUDIO_PROFILE:-0}" == 1 || -n "${MACPOLY_STUDIO_PROFILE_INPUT:-}" ]]; then
    suites=(StudioBodyProfileTests StudioBodyShapingTests StudioContourTests/testDefaultEncodingResetAndInvalidOffsets
            StudioPoseClothingTests/testRangeCoverageUsesProjectedJointKeysAndOnlyPlayableFrames)
elif [[ "${MACPOLY_STUDIO_CONTOUR:-0}" == 1 || -n "${MACPOLY_STUDIO_CONTOUR_INPUT:-}" ]]; then
    suites=(StudioContourTests StudioPerformanceTests/testNaturalFacePreviewUpdatesOnSameMeshAndLoopsToFirstPose
            StudioCharacterTests/testExpressionSidesDriveSeparateMorphsAndSurviveReopen
            StudioEyeAnimationTests/testTimedMeshMatchesDirectLookAtIntermediateAndClosedFrames)
elif [[ "${MACPOLY_STUDIO_COMB:-0}" == 1 || -n "${MACPOLY_STUDIO_COMB_INPUT:-}" ]]; then
    suites=(StudioCombTests StudioCharacterTests/testSideLocksSeparateGuideBendsAndTipsAndPreserveOtherSide
            StudioCharacterTests/testGroomingFollowsTheFittedHeadAndIsScopedToItsCut
            StudioCharacterTests/testEditedSkirtAndPonytailKeepTheirOwnSettingsAndRig)
elif [[ "${MACPOLY_STUDIO_EYE_KEYS:-0}" == 1 || -n "${MACPOLY_STUDIO_EYE_KEYS_INPUT:-}" ]]; then
    suites=(StudioEyeAnimationTests StudioPerformanceTests/testEyePadsPreserveLegacyRecipesAndFacialPerformance
            StudioPerformanceTests/testNaturalFacePreviewUpdatesOnSameMeshAndLoopsToFirstPose)
elif [[ -n "${MACPOLY_STUDIO_EYES_INPUT:-}" ]]; then
    suites=(StudioPerformanceTests StudioCharacterTests/testExpressionSidesDriveSeparateMorphsAndSurviveReopen)
elif [[ "${MACPOLY_STUDIO_CLOTH:-0}" == 1 || -n "${MACPOLY_STUDIO_CLOTH_INPUT:-}" ]]; then
    suites=(StudioPoseClothingTests StudioLowerBodyTests StudioUpperBodyTests/testOnlyWristAndHeadChainChangeAcrossWave
            StudioCharacterTests/testFittedClothesAndPosedGlovesSurviveDelivery)
elif [[ "${MACPOLY_STUDIO_LEGS:-0}" == 1 || -n "${MACPOLY_STUDIO_LEG_INPUT:-}" ]]; then
    suites=(StudioLowerBodyTests StudioUpperBodyTests StudioHandAnimationTests StudioPerformanceTests
            StudioCharacterTests/testStandingJointsMatchPoseClipWithoutChangingWalk)
elif [[ "${MACPOLY_STUDIO_POSES:-0}" == 1 || -n "${MACPOLY_STUDIO_POSE_INPUT:-}" ]]; then
    suites=(StudioUpperBodyTests StudioHandAnimationTests StudioPerformanceTests
            StudioCharacterTests/testStandingJointsMatchPoseClipWithoutChangingWalk)
elif [[ "${MACPOLY_STUDIO_HANDS:-0}" == 1 || -n "${MACPOLY_STUDIO_HAND_INPUT:-}" ]]; then
    suites=(StudioHandAnimationTests StudioPerformanceTests StudioCharacterTests/testSingleFingerKeepsOtherDigitsAndKeysEveryClip
            StudioCharacterTests/testHandPoseCanBeClearedWithoutChangingTheCachedRig)
elif [[ "${MACPOLY_STUDIO_REFINE:-0}" == 1 || -n "${MACPOLY_STUDIO_REFINE_INPUT:-}" ]]; then
    suites=(StudioMotionRefinementTests StudioCharacterTests/testLocalMotionFitRechecksAllWaveFramesWithoutHidingGeometry)
elif [[ "${MACPOLY_STUDIO_BODY:-0}" == 1 ]]; then
    suites=(StudioBodyShapingTests StudioPerformanceTests)
elif [[ "${MACPOLY_STUDIO_PERFORMANCE:-0}" == 1 ]]; then
    suites=(StudioPerformanceTests)
fi
if [[ "${MACPOLY_STUDIO_STUDY:-0}" == 1 ]]; then
    suites=(CharacterToolTests/testPortraitStudyMatchesNativeContourAndScript
            CharacterToolTests/testSavedPortraitMatchesScriptAndAllowsTemporaryPlainView
            StudioCharacterTests/testExpressionSidesDriveSeparateMorphsAndSurviveReopen)
fi
failed=0
for suite in "${suites[@]}"; do
    log="$run/${suite//\//-}.log"
    if xcrun xctest -XCTest "StudioChecks.$suite" "$bundle" > "$log" 2>&1 && grep -Eq 'Executed [1-9]' "$log"; then
        grep -E 'passed \(' "$log"
    else
        cat "$log"
        failed=1
    fi
done
if [[ "$failed" == 0 && "${MACPOLY_STUDIO_CONTROLS:-0}" == 1 ]]; then
    # This process dispatches only to its own offscreen window. Use the CPU
    # renderer and a disposable NSDocument. Never open the installed app.
    export MACPOLY_SNAPSHOT_DIR="$run/controls" MACPOLY_SNAPSHOT_ONLY=character-studio
    export MACPOLY_OFFSCREEN=1 MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_SIMULATE_NO_METAL=1
    export MACPOLY_RECOVERY_DIR="$run/recovery"
    unset MACPOLY_MCP_SOCKET MACPOLY_CHECK_DIR
    mkdir -p "$MACPOLY_SNAPSHOT_DIR" "$MACPOLY_RECOVERY_DIR"
    log="$run/controls.log"
    if [[ "${MACPOLY_STUDIO_STUDY:-0}" == 1 ]]; then
        if "$products/MacPoly.app/Contents/MacOS/MacPoly" --isolated-defaults --empty > "$log" 2>&1 &&
            grep -q '^STUDIO PASS portrait study' "$log" && grep -q '^READY character-studio true' "$log" &&
            [[ -s "$MACPOLY_SNAPSHOT_DIR/Controls.mpcharacter" && -s "$MACPOLY_SNAPSHOT_DIR/character-studio.png" ]]; then
            grep -E '^STUDIO PASS |^READY |^SNAPSHOT ' "$log"
            exit 0
        fi
        cat "$log"
        exit 1
    fi
    output=Controls
    if [[ "${MACPOLY_STUDIO_PORTRAIT:-0}" == 1 || "${MACPOLY_STUDIO_FINGER_DRAG:-0}" == 1 ]]; then output=Mira; fi
    if [[ -n "${MACPOLY_STUDIO_ARM_INPUT:-}${MACPOLY_STUDIO_WEAR_INPUT:-}${MACPOLY_STUDIO_PROFILE_INPUT:-}${MACPOLY_STUDIO_CONTOUR_INPUT:-}${MACPOLY_STUDIO_COMB_INPUT:-}${MACPOLY_STUDIO_EYE_KEYS_INPUT:-}${MACPOLY_STUDIO_EYES_INPUT:-}${MACPOLY_STUDIO_CLOTH_INPUT:-}${MACPOLY_STUDIO_LEG_INPUT:-}${MACPOLY_STUDIO_POSE_INPUT:-}${MACPOLY_STUDIO_REFINE_INPUT:-}${MACPOLY_STUDIO_HAND_INPUT:-}" ]]; then output=Mira; fi
    if "$products/MacPoly.app/Contents/MacOS/MacPoly" --isolated-defaults --empty > "$log" 2>&1 &&
        grep -q '^STUDIO PASS ' "$log" && grep -q '^READY character-studio true' "$log" &&
        [[ -s "$MACPOLY_SNAPSHOT_DIR/$output.glb" && -s "$MACPOLY_SNAPSHOT_DIR/$output.mpcharacter" ]]; then
        grep -E '^STUDIO PASS |^READY |^SNAPSHOT ' "$log"
        views=(body left digits right thumb face expression hair wardrobe standing spine legs wave fit
               clearance-before clearance-after strength profile-before profile-after locks-before locks-after)
        if [[ "${MACPOLY_STUDIO_FINGER_DRAG:-0}" == 1 ]]; then
            views=({Mira,Theo}-{before,after,overlap,key-before,key-after})
            for file in {Mira,Theo}.{glb,mpcharacter} {Mira,Theo}-{source,static}.mpcharacter {Mira,Theo}-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
        elif [[ "${MACPOLY_STUDIO_PORTRAIT:-0}" == 1 ]]; then
            views=({Mira,Theo}-{clean-before,before,after,clean-after,reopened})
            if [[ "${MACPOLY_STUDIO_SIDE:-0}" == 1 ]]; then views+=({Mira,Theo}-exposed); fi
            for file in {Mira,Theo}.{glb,mpcharacter} {Mira,Theo}-audit.txt Presets/{Mira,Theo}.mpcharacter; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
            for who in Mira Theo; do test -d "$MACPOLY_SNAPSHOT_DIR/$who.macpoly"; done
        elif [[ -n "${MACPOLY_STUDIO_ARM_INPUT:-}" ]]; then
            views=({Mira,Theo}-{trial,f{35,36,37}-{before,after},reopened})
            for file in {Mira,Theo}.{glb,mpcharacter} {Mira,Theo}-arm.csv {Mira,Theo}-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
            for who in Mira Theo; do test -d "$MACPOLY_SNAPSHOT_DIR/$who.macpoly"; done
        elif [[ -n "${MACPOLY_STUDIO_WEAR_INPUT:-}" ]]; then
            views=({Mira,Theo}-{start,exposed-before,exposed-after,wave36-before,wave36-after,reopened})
            for file in {Mira,Theo}.{glb,mpcharacter} {Mira,Theo}-wear.csv {Mira,Theo}-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
            for who in Mira Theo; do test -d "$MACPOLY_SNAPSHOT_DIR/$who.macpoly"; done
        elif [[ -n "${MACPOLY_STUDIO_PROFILE_INPUT:-}" ]]; then
            measurements=profile
            views=({Mira,Theo}-{before,chest,profile,front,reopened,wave15,wave36})
            if [[ "${MACPOLY_STUDIO_FIGURE:-0}" == 1 ]]; then
                measurements=widths
                views=({Mira,Theo}-{before,clean-before,draft,after,clean-after,reopened,profile,wave36,map})
                if [[ "${MACPOLY_STUDIO_HEM:-0}" == 1 ]]; then
                    views+=({Mira,Theo}-hem-{before,after})
                fi
            fi
            for file in {Mira,Theo}.{glb,mpcharacter} {Mira,Theo}-"$measurements".csv {Mira,Theo}-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
            for who in Mira Theo; do test -d "$MACPOLY_SNAPSHOT_DIR/$who.macpoly"; done
        elif [[ -n "${MACPOLY_STUDIO_CONTOUR_INPUT:-}" ]]; then
            views=({Mira,Theo}-{base,left,right,linked,reopened,smile})
            for file in Theo.mpcharacter Theo.glb Mira-audit.txt Theo-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
        elif [[ -n "${MACPOLY_STUDIO_COMB_INPUT:-}" ]]; then
            views=({Mira,Theo}-{base,sweep,length,profile,mirror,reopened})
            for file in Theo.mpcharacter Theo.glb Mira-audit.txt Theo-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
        elif [[ -n "${MACPOLY_STUDIO_EYE_KEYS_INPUT:-}" ]]; then
            views=({Mira,Theo}-{high,closed,low,between,face,reopened})
            for file in Theo.mpcharacter Theo.glb Mira-audit.txt Theo-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
        elif [[ -n "${MACPOLY_STUDIO_EYES_INPUT:-}" ]]; then
            views=({Mira,Theo}-{front,linked,squint,split,wave-9,wave-12,wave-15,wave-21,reopened})
            for file in Theo.mpcharacter Theo.glb Mira-audit.txt Theo-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
        elif [[ -n "${MACPOLY_STUDIO_CLOTH_INPUT:-}" ]]; then
            views=({Mira,Theo}-{keyed,source,adjusted,reopened})
            for file in Theo.mpcharacter Theo.glb Mira-audit.txt Theo-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
        elif [[ -n "${MACPOLY_STUDIO_LEG_INPUT:-}" ]]; then
            views=({Mira,Theo}-{before,step,compare,foot,full,swing,plant})
            for file in Theo.mpcharacter Theo.glb Mira-audit.txt Theo-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
        elif [[ -n "${MACPOLY_STUDIO_POSE_INPUT:-}" ]]; then
            views=({Mira,Theo}-{before,retime,wrist,arm,head-18,head-36})
            for file in Theo.mpcharacter Theo.glb Mira-audit.txt Theo-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
        elif [[ -n "${MACPOLY_STUDIO_HAND_INPUT:-}" ]]; then
            views=({Mira,Theo}-{fist,retime,digit,right,left,source,middle})
            for file in Theo.mpcharacter Theo.glb Mira-audit.txt Theo-audit.txt; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
        elif [[ -n "${MACPOLY_STUDIO_REFINE_INPUT:-}" ]]; then
            views=(Mira-wardrobe Mira-before Mira-after Mira-peak Mira-trim Theo-wardrobe Theo-before Theo-after Theo-peak Theo-trim)
            for file in Theo.mpcharacter Theo.glb Mira-audit.txt Theo-audit.txt Mira-fit.csv Theo-fit.csv; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
        elif [[ "${MACPOLY_STUDIO_BODY:-0}" == 1 ]]; then
            views=(shape-before shape-drag shape-after shape-wave natural-before natural-after natural-wave)
            for file in Natural.mpcharacter Natural.glb shape-audit.txt natural-audit.txt shape-dimensions.csv natural-dimensions.csv; do
                test -s "$MACPOLY_SNAPSHOT_DIR/$file"
            done
        elif [[ "${MACPOLY_STUDIO_PERFORMANCE:-0}" == 1 ]]; then
            views=(performance-before performance-peak performance-between performance-reopened)
        fi
        for view in "${views[@]}"; do
            if ! grep -q "^STUDIO PANEL $view visible " "$log"; then
                echo "Missing visibility check for $view. Rebuild the Debug app and rerun the Studio check." >&2
                failed=1
            fi
            test -s "$MACPOLY_SNAPSHOT_DIR/controls-$view.png"
            test -s "$MACPOLY_SNAPSHOT_DIR/controls-$view-panel.png"
        done
        if [[ "$failed" == 0 ]]; then
            echo "Verified ${#views[@]} Studio panels in $MACPOLY_SNAPSHOT_DIR"
        fi
    else
        tail -50 "$log"
        failed=1
    fi
fi
exit "$failed"
