#include "poly_geometry.h"
#include "vendor/meshoptimizer/meshoptimizer.h"

// Retain the upstream notice in linked applications and headless workers.
__attribute__((used, retain))
static const char meshoptimizerNotice[] = R"MIT(MIT License

Copyright (c) 2016-2026 Arseny Kapoulkine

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
)MIT";

extern "C" bool pg_decode_meshopt(uint8_t* output, size_t capacity,
                                  const uint8_t* input, size_t length,
                                  size_t count, size_t stride, uint32_t mode, uint32_t filter) {
    constexpr size_t maxBytes = 512u << 20;
    if (!input || !output || length == 0 || length > maxBytes || !count ||
        stride == 0 || stride > 256 || count > maxBytes / stride || capacity != count * stride)
        return false;
    int status;
    if (mode == 0) {
        if (stride % 4 != 0) return false;
        status = meshopt_decodeVertexBuffer(output, count, stride, input, length);
    } else {
        if (filter != 0 || (stride != 2 && stride != 4)) return false;
        if (mode == 1 && count % 3 == 0)
            status = meshopt_decodeIndexBuffer(output, count, stride, input, length);
        else if (mode == 2)
            status = meshopt_decodeIndexSequence(output, count, stride, input, length);
        else return false;
    }
    if (status != 0) return false;
    switch (filter) {
    case 0: return true;
    case 1:
        if (stride != 4 && stride != 8) return false;
        meshopt_decodeFilterOct(output, count, stride);
        break;
    case 2:
        if (stride != 8) return false;
        meshopt_decodeFilterQuat(output, count, stride);
        break;
    case 3: meshopt_decodeFilterExp(output, count, stride); break;
    case 4:
        if (stride != 4 && stride != 8) return false;
        meshopt_decodeFilterColor(output, count, stride);
        break;
    default: return false;
    }
    return true;
}
