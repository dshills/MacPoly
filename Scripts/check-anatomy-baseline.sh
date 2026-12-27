#!/bin/bash
# Run from the repository root after building MacPoly-Focused-ExchangeTests for testing.
set -euo pipefail
cd "$(dirname "$0")/.."
derived="${MACPOLY_DERIVED_DATA:-$PWD/.build/DD}"
suite="$derived/Build/Products/Debug/PolyExchangeTests.xctest"
test -d "$suite" || { echo "Build MacPoly-Focused-ExchangeTests for testing first." >&2; exit 1; }
mkdir -p .build/anatomy
run=$(mktemp -d "$PWD/.build/anatomy/baseline.XXXXXX")
echo "Results in $run"
export TMPDIR="$run/tmp/" MACPOLY_STUDIO_EVIDENCE="$run/fixture"
mkdir -p "$TMPDIR" "$MACPOLY_STUDIO_EVIDENCE"
git rev-parse HEAD > "$run/revision"
for test in \
  StudioBodyProfileTests/testOldRecipeResetAndBounds \
  StudioCharacterTests/testSaveReopenAndDeliverEditedCharacter \
  StudioCharacterTests/testEditedSkirtAndPonytailKeepTheirOwnSettingsAndRig \
  StudioCharacterTests/testReviewShirtThroughMotionAndRebuildProposedFit \
  BlendCharacterTests/testKeepPosesFollowsLayeredIKGoal \
  GLBCharacterTests/testAHolderThatMovesBecomesABone
do
  log="$run/${test##*/}.log"
  if /usr/bin/time -l xcrun xctest -XCTest "PolyExchangeTests.$test" "$suite" > "$log" 2>&1 &&
     grep -Eq 'Executed 1 test, with 0 failures' "$log"; then
    echo "PASS $test"
  else
    tail -30 "$log"
    exit 1
  fi
done
