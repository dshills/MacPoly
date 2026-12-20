#include "poly_geometry.h"

// Upstream 1.6.0 decompression-only amalgamation under BSD-3-Clause.
// See docs/PARITY_BLEND.md for the pin and reproduction commands.
#pragma GCC visibility push(hidden)
#define ZSTDLIB_VISIBLE
#include "vendor/zstd/zstddeclib.h"
#pragma GCC visibility pop

// Retain the upstream notice in the application, workers and test executables.
__attribute__((used, retain))
static const char zstdNotice[] =
"BSD License\n"
"\n"
"For Zstandard software\n"
"\n"
"Copyright (c) Meta Platforms, Inc. and affiliates. All rights reserved.\n"
"\n"
"Redistribution and use in source and binary forms, with or without modification,\n"
"are permitted provided that the following conditions are met:\n"
"\n"
" * Redistributions of source code must retain the above copyright notice, this\n"
"   list of conditions and the following disclaimer.\n"
"\n"
" * Redistributions in binary form must reproduce the above copyright notice,\n"
"   this list of conditions and the following disclaimer in the documentation\n"
"   and/or other materials provided with the distribution.\n"
"\n"
" * Neither the name Facebook, nor Meta, nor the names of its contributors may\n"
"   be used to endorse or promote products derived from this software without\n"
"   specific prior written permission.\n"
"\n"
"THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS \"AS IS\" AND\n"
"ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED\n"
"WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE\n"
"DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR\n"
"ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES\n"
"(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;\n"
"LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON\n"
"ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT\n"
"(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS\n"
"SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.\n";

enum { maxInput = 256 << 20, maxExpanded = 512 << 20, maxFrames = 4096 };

size_t pg_zstd_decoded_size(const uint8_t* input, size_t length) {
    if (!input || !length || length > maxInput) return 0;
    size_t total = 0;
    // Blender appends a skippable seek table after independent frames.
    // Account for each frame and reject unknown sizes before allocating.
    for (size_t frame = 0; length; ++frame) {
        if (frame >= maxFrames) return 0;
        size_t n = ZSTD_findFrameCompressedSize(input, length);
        if (ZSTD_isError(n) || !n || n > length) return 0;
        unsigned long long size = ZSTD_getFrameContentSize(input, n);
        if (size > maxExpanded - total) return 0;
        total += (size_t)size;
        input += n;
        length -= n;
    }
    return total;
}

bool pg_decode_zstd(uint8_t* output, size_t capacity, const uint8_t* input, size_t length) {
    if (!output || !capacity || capacity > maxExpanded ||
        pg_zstd_decoded_size(input, length) != capacity) return false;
    // Decode the entire stream including empty frames to verify checksums.
    return ZSTD_decompress(output, capacity, input, length) == capacity;
}
