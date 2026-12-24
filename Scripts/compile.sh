#!/bin/sh
# compile.sh <script> [arguments]  Compiles a C, C++ or Rust script with its library and runs it.
# MacPoly removes the private folder of the connection, and the program in it, when the script ends.
set -e
libraries=$(cd "$(dirname "$0")" && pwd)
script=$1
shift
build=$(mktemp -d "$(dirname "$MACPOLY_SOCKET")/build.XXXXXX")
c() { clang -std=c17 -O1 -I "$libraries/C" "$@"; }
case "$script" in
*.c)
    c -Wall "$script" "$libraries/C/macpoly.c" "$libraries/C/macpoly_commands.c" -o "$build/script" ;;
*.rs)
    rustc --edition 2021 -C opt-level=1 --crate-type rlib --crate-name macpoly "$libraries/Rust/src/lib.rs" --out-dir "$build"
    rustc --edition 2021 -C opt-level=1 --error-format=short --crate-name script --extern macpoly="$build/libmacpoly.rlib" "$script" -o "$build/script" ;;
*)
    # The C part and the script are independent, so they compile at the same time.
    (cd "$build" && c -c "$libraries/C/macpoly.c" "$libraries/C/macpoly_commands.c") &
    clang++ -std=c++20 -O1 -Wall -I "$libraries/C" -I "$libraries/Cpp" -c "$script" -o "$build/script.o"
    wait $!
    clang++ "$build"/*.o -o "$build/script" ;;
esac
exec "$build/script" "$@"
