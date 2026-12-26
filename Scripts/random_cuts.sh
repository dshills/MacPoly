#!/bin/zsh
# Joins, cuts and intersects many random shapes and lists every broken result.
# usage: Scripts/random_cuts.sh [first seed] [count] [smallest cases to write out]
#        Scripts/random_cuts.sh plane [first seed] [count]: straight cuts along a plane
set -euo pipefail
here=${0:A}
cd "${here:h}/.."
geometry=Sources/PolyGeometry out=.build/random-cuts

if [[ ${1:-} == --compile ]]; then  # one source file, called by the line below
  object=$out/${2:t}.o
  [[ -e $object && ! $2 -nt $object && -z $(find $geometry -name '*.h*' -newer $object -print -quit) ]] && exit 0
  if [[ $2 == *.c ]]; then compiler=(clang) else compiler=(clang++ -std=c++20) fi
  exec ${DRY:+echo} $compiler -O2 -I $geometry/include -c $2 -o $object
fi

mkdir -p $out
print -l $geometry/src/**/*.cpp $geometry/src/**/*.c | xargs -P 4 -n 1 $here --compile
${DRY:+echo} swiftc -O -swift-version 5 -I $geometry/include Tests/PolyGeometryTests/RandomCuts.swift Tests/PolyGeometryTests/RandomPlaneCuts.swift Scripts/RandomCuts/main.swift $out/*.o(N) -lc++ -o $out/random-cuts
exec ${DRY:+echo} $out/random-cuts "$@"
