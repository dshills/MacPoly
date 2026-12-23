#include "poly_geometry.h"
#include <charconv>

size_t pg_format_general(double value, int precision, char* output, size_t capacity) {
    if (!output) return 0;
    const auto result = std::to_chars(output, output + capacity, value, std::chars_format::general, precision);
    return result.ec == std::errc() ? static_cast<size_t>(result.ptr - output) : 0;
}
