set -e
M=${MACPOLY_ROOT:?Set MACPOLY_ROOT to the MacPoly checkout}
P=${PRODUCTS:-$M/.build/DerivedData/Build/Products/Release}
G=${GEOMETRY_HEADERS:-$M/Sources/PolyGeometry/include}
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos15.0 -module-cache-path "$PWD/cache" -I "$P" -I "$G" -L "$P" Model.swift -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o Model
