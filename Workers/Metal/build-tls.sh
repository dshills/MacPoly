#!/bin/sh
# Build a private server-only adapter for Apple's Python with LibreSSL.
set -eu
if [ "$#" -ne 1 ]; then
    echo "usage: sh build-tls.sh .build/metal_tls.so" >&2
    exit 2
fi
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
openssl=${OPENSSL_PREFIX:-/opt/homebrew/opt/openssl@3}
include=$(/usr/bin/python3 -c 'import sysconfig; print(sysconfig.get_config_var("INCLUDEPY"))')
test -r "$include/Python.h" || { echo "Missing system Python.h" >&2; exit 1; }
test -r "$openssl/include/openssl/ssl.h" || { echo "Set OPENSSL_PREFIX to the local OpenSSL 3 prefix" >&2; exit 1; }
mkdir -p "$(dirname -- "$1")"
xcrun clang -std=c11 -O2 -Wall -Wextra -Werror -bundle -undefined dynamic_lookup \
    -I"$include" -I"$openssl/include" "$base/metal_tls.c" \
    -L"$openssl/lib" -lssl -lcrypto -o "$1"
