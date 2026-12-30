#pragma once

#include <json-c/json.h>
#include <openssl/evp.h>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <bit>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <memory>
#include <span>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace portable {

static_assert(std::endian::native == std::endian::little);
static_assert(sizeof(float) == 4 && std::numeric_limits<float>::is_iec559);

inline void require(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}

class File {
    int fd;
public:
    explicit File(int descriptor) : fd(descriptor) {
        require(fd >= 0, "Cannot open file");
    }
    File(const File&) = delete;
    File& operator=(const File&) = delete;
    ~File() { close(fd); }

    File directory(const char* path) const {
        return File(openat(fd, path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY));
    }

    // Inspect a regular file on its open descriptor before allocating any buffer.
    std::vector<uint8_t> readFile(const char* name, size_t limit, bool exact) const {
        File file(openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK));
        struct stat info{};
        require(fstat(file.fd, &info) == 0 && S_ISREG(info.st_mode) && info.st_size > 0 &&
                (exact ? size_t(info.st_size) == limit : size_t(info.st_size) <= limit),
                "Invalid file type or length");
        std::vector<uint8_t> data(info.st_size);
        size_t cursor = 0;
        while (cursor < data.size()) {
            auto result = read(file.fd, data.data() + cursor, data.size() - cursor);
            require(result > 0, "Short read");
            cursor += result;
        }
        uint8_t extra;
        require(read(file.fd, &extra, 1) == 0, "File length changed");
        return data;
    }

    static void writeFilm(const char* path, std::span<const float> pixels) {
        File output(open(path, O_WRONLY | O_CREAT | O_EXCL, 0600));
        auto bytes = std::as_bytes(pixels);
        while (!bytes.empty()) {
            auto result = write(output.fd, bytes.data(), bytes.size());
            if (result <= 0) {
                unlink(path);
                throw std::runtime_error("Cannot write film");
            }
            bytes = bytes.subspan(size_t(result));
        }
    }
};

inline std::string digest(std::span<const uint8_t> bytes) {
    std::array<unsigned char, 32> hash;
    require(EVP_Digest(bytes.data(), bytes.size(), hash.data(), nullptr, EVP_sha256(), nullptr) == 1,
            "Digest failure");
    constexpr char hex[] = "0123456789abcdef";
    std::string text;
    for (auto value : hash) {
        text += hex[value >> 4];
        text += hex[value & 15];
    }
    return text;
}

using JSON = json_object*;
using Document = std::unique_ptr<json_object, decltype(&json_object_put)>;

// Render the shortest round-trippable IEEE double using the v1 decimal
// boundaries. to_chars(scientific) uses a padded exponent even at zero.
inline std::string decimal(double n) {
    require(std::isfinite(n), "Nonfinite number");
    if (n == 0) return "0";
    char chars[48];
    auto [end, ec] = std::to_chars(chars, chars + sizeof chars, std::abs(n), std::chars_format::scientific);
    require(ec == std::errc{}, "Number conversion failed");
    std::string text(chars, end), sign = n < 0 ? "-" : "";
    auto split = text.find('e');
    int power = std::stoi(text.substr(split + 1));
    text.resize(split);
    if (power < -6 || power >= 21) return sign + text + "e" + (power >= 0 ? "+" : "") + std::to_string(power);
    if (text.size() > 1) text.erase(1, 1);
    if (power < 0) return sign + "0." + std::string(-1 - power, '0') + text;
    if (text.size() <= size_t(power + 1)) text.resize(power + 1, '0');
    else text.insert(power + 1, 1, '.');
    return sign + text;
}

// All accepted v1 strings are printable ASCII. Verify key order in source
// order and compare every byte to reject duplicates and alternate encodings.
inline void canonical(JSON value, std::string& out) {
    switch (json_object_get_type(value)) {
    case json_type_object: {
        out += '{';
        std::string_view previous;
        json_object_object_foreach(value, key, member) {
            require(previous < key, "Noncanonical field order");
            if (!previous.empty()) out += ',';
            out += '"';
            out += key;
            out += "\":";
            canonical(member, out);
            previous = key;
        }
        out += '}';
        break;
    }
    case json_type_array:
        out += '[';
        for (size_t i = 0; i < json_object_array_length(value); ++i) {
            if (i) out += ',';
            canonical(json_object_array_get_idx(value, i), out);
        }
        out += ']';
        break;
    case json_type_string:
        out += json_object_to_json_string_ext(value, JSON_C_TO_STRING_PLAIN | JSON_C_TO_STRING_NOSLASHESCAPE);
        break;
    case json_type_int:
    case json_type_double:
        out += decimal(json_object_get_double(value));
        break;
    case json_type_boolean:
        out += json_object_get_boolean(value) ? "true" : "false";
        break;
    default:
        throw std::runtime_error("Unexpected null");
    }
}

inline Document parse(std::span<const uint8_t> bytes) {
    std::unique_ptr<json_tokener, decltype(&json_tokener_free)> parser(json_tokener_new_ex(32), json_tokener_free);
    require(bool(parser), "Cannot initialize JSON parser");
    json_tokener_set_flags(parser.get(), JSON_TOKENER_STRICT | JSON_TOKENER_VALIDATE_UTF8);
    Document doc(json_tokener_parse_ex(parser.get(), reinterpret_cast<const char*>(bytes.data()),
                                      int(bytes.size())), json_object_put);
    require(doc && json_tokener_get_error(parser.get()) == json_tokener_success &&
            json_tokener_get_parse_end(parser.get()) == bytes.size(), "Invalid JSON");
    std::string encoded;
    canonical(doc.get(), encoded);
    require(encoded == std::string_view(reinterpret_cast<const char*>(bytes.data()), bytes.size()),
            "Noncanonical manifest");
    return doc;
}

inline JSON field(JSON object, const char* key) {
    JSON value = nullptr;
    if (!json_object_is_type(object, json_type_object) || !json_object_object_get_ex(object, key, &value))
        throw std::runtime_error(std::string("Missing field ") + key);
    return value;
}

inline std::string string(JSON value) {
    require(json_object_is_type(value, json_type_string), "Expected string");
    return std::string(json_object_get_string(value), json_object_get_string_len(value));
}

inline size_t count(JSON values, size_t maximum) {
    require(json_object_is_type(values, json_type_array) && json_object_array_length(values) <= maximum,
            "Invalid array");
    return json_object_array_length(values);
}

inline JSON at(JSON values, size_t i) {
    return json_object_array_get_idx(values, i);
}

inline int64_t integer(JSON value, int64_t lower, int64_t upper) {
    require(json_object_is_type(value, json_type_int), "Expected integer");
    int64_t n = json_object_get_int64(value);
    require(n >= lower && n <= upper, "Integer out of range");
    return n;
}

inline double number(JSON value) {
    require(json_object_is_type(value, json_type_double) || json_object_is_type(value, json_type_int),
            "Expected number");
    double n = json_object_get_double(value);
    require(std::isfinite(n), "Nonfinite number");
    return n;
}

template<size_t N>
std::array<double, N> vector(JSON values) {
    require(count(values, N) == N, "Wrong component count");
    std::array<double, N> result;
    for (size_t i = 0; i < N; ++i) {
        result[i] = number(at(values, i));
        require(std::abs(result[i]) <= 1e12, "Vector out of range");
    }
    return result;
}

} // namespace portable
