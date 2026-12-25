#include "macpoly_private.h"

#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

typedef struct block { struct block *next; } block;

struct mp_scene {
    int socket;
    long count;
    bool failed;
    char code[48];
    char *message;
    block *kept;
    char *input; /* What came after the last line. */
    size_t input_length, input_room;
};

const mp_parts MP_ALL = {.target = "all"};
const mp_parts MP_LAST_RESULT = {.target = "result"};

/* Memory */

static void *need(void *memory) {
    if (memory) return memory;
    fputs("macpoly: out of memory\n", stderr);
    exit(1);
}

void *mp_keep(mp_scene *scene, size_t size) {
    size_t head = (sizeof(block) + 15) / 16 * 16;
    if (size > SIZE_MAX - head) need(NULL);
    block *made = need(calloc(1, head + size));
    made->next = scene->kept;
    scene->kept = made;
    return (char *)made + head;
}

/* Errors */

static void refuse(mp_scene *scene, const char *code, const char *message) {
    if (scene->failed) return;
    scene->failed = true;
    snprintf(scene->code, sizeof scene->code, "%s", code);
    scene->message = need(strdup(message));
}

bool mp_failed(const mp_scene *scene) { return scene->failed; }
const char *mp_error(const mp_scene *scene) { return scene->message ? scene->message : ""; }
const char *mp_error_code(const mp_scene *scene) { return scene->code; }
void mp_clear_error(mp_scene *scene) {
    free(scene->message);
    scene->message = NULL;
    scene->failed = false;
    scene->code[0] = 0;
}
void mp_fail(mp_scene *scene, const char *message) { refuse(scene, "script", message); }

/* Writing JSON */

static void add(mp_writer *w, const char *text, size_t length) {
    if (w->length + length + 1 > w->room) {
        w->room = (w->length + length + 1) * 2;
        w->text = need(realloc(w->text, w->room));
    }
    memcpy(w->text + w->length, text, length);
    w->length += length;
    w->text[w->length] = 0;
}

static void put(mp_writer *w, const char *text) { add(w, text, strlen(text)); }

static void put_quoted(mp_writer *w, const char *text) {
    put(w, "\"");
    for (const char *c = text; *c; c++) {
        unsigned char byte = (unsigned char)*c;
        if (byte == '"' || byte == '\\') { char pair[2] = {'\\', *c}; add(w, pair, 2); }
        else if (byte < 32) { char escape[8]; snprintf(escape, sizeof escape, "\\u%04x", byte); put(w, escape); }
        else add(w, c, 1);
    }
    put(w, "\"");
}

static void put_number(mp_writer *w, double value) {
    if (!isfinite(value)) { refuse(w->scene, "invalid_command", "Numbers must be finite."); value = 0; }
    char text[32];
    snprintf(text, sizeof text, "%.17g", value);
    put(w, text);
}

static void put_key(mp_writer *w, const char *key) {
    if (w->has_fields) put(w, ",");
    w->has_fields = true;
    put_quoted(w, key);
    put(w, ":");
}

mp_writer mp_begin(mp_scene *scene) {
    mp_writer w = {.scene = scene};
    put(&w, "{");
    return w;
}

const char *mp_end(mp_writer *w) {
    put(w, "}");
    char *text = memcpy(mp_keep(w->scene, w->length + 1), w->text, w->length + 1);
    free(w->text);
    w->text = NULL;
    return text;
}

void mp_put_text(mp_writer *w, const char *key, const char *value, bool required) {
    if (!value && !required) return;
    put_key(w, key);
    put_quoted(w, value ? value : "");
}
void mp_put_json(mp_writer *w, const char *key, const char *json) { if (json) { put_key(w, key); put(w, json); } }
void mp_put_double(mp_writer *w, const char *key, double value) { put_key(w, key); put_number(w, value); }
void mp_put_bool(mp_writer *w, const char *key, bool value) { put_key(w, key); put(w, value ? "true" : "false"); }
void mp_put_long(mp_writer *w, const char *key, long value) {
    char text[32];
    snprintf(text, sizeof text, "%ld", value);
    put_key(w, key);
    put(w, text);
}
void mp_put_numbers(mp_writer *w, const char *key, const double *values, size_t count) {
    put_key(w, key);
    put(w, "[");
    for (size_t i = 0; i < count; i++) { if (i) put(w, ","); put_number(w, values[i]); }
    put(w, "]");
}
void mp_put_integers(mp_writer *w, const char *key, mp_integers values, bool required) {
    if (!values.items && !required) return;
    put_key(w, key);
    put(w, "[");
    for (size_t i = 0; i < values.count; i++) {
        char text[16];
        snprintf(text, sizeof text, i ? ",%d" : "%d", values.items[i]);
        put(w, text);
    }
    put(w, "]");
}
void mp_put_texts(mp_writer *w, const char *key, mp_texts values, bool required) {
    if (!values.items && !required) return;
    put_key(w, key);
    put(w, "[");
    for (size_t i = 0; i < values.count; i++) { if (i) put(w, ","); put_quoted(w, values.items[i]); }
    put(w, "]");
}

void mp_set_text(mp_writer *w, const char *key, const char *value) { mp_put_text(w, key, value, false); }
void mp_set_number(mp_writer *w, const char *key, mp_number value) { if (value.set) mp_put_double(w, key, value.value); }
void mp_set_integer(mp_writer *w, const char *key, mp_integer value) { if (value.set) mp_put_long(w, key, value.value); }
void mp_set_flag(mp_writer *w, const char *key, mp_flag value) { if (value.set) mp_put_bool(w, key, value.value); }
void mp_set_vector(mp_writer *w, const char *key, mp_vector v) { if (v.set) mp_put_numbers(w, key, (double[]){v.x, v.y, v.z}, 3); }
void mp_set_texts(mp_writer *w, const char *key, mp_texts value) { mp_put_texts(w, key, value, false); }
void mp_set_numbers(mp_writer *w, const char *key, mp_doubles value) { if (value.items) mp_put_numbers(w, key, value.items, value.count); }
void mp_set_integers(mp_writer *w, const char *key, mp_integers value) { mp_put_integers(w, key, value, false); }
void mp_set_json(mp_writer *w, const char *key, const char *value) { mp_put_json(w, key, value); }
void mp_set_vectors(mp_writer *w, const char *key, mp_vectors value) {
    if (!value.items) return;
    put_key(w, key);
    put(w, "[");
    for (size_t i = 0; i < value.count; i++) {
        const double parts[] = {value.items[i].x, value.items[i].y, value.items[i].z};
        for (int j = 0; j < 3; j++) { put(w, j ? "," : i ? ",[" : "["); put_number(w, parts[j]); }
        put(w, "]");
    }
    put(w, "]");
}

static const char digits[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

/* Macs are little-endian, so numbers in memory already have the right order. */
void mp_put_buffer(mp_writer *w, const char *key, const void *items, size_t bytes, bool required) {
    if (!items && !required) return;
    const unsigned char *raw = items;
    put_key(w, key);
    put(w, "\"");
    for (size_t i = 0; i < bytes; i += 3) {
        size_t left = bytes - i;
        uint32_t three = (uint32_t)raw[i] << 16 | (left > 1 ? (uint32_t)raw[i + 1] << 8 : 0) | (left > 2 ? raw[i + 2] : 0);
        char four[4] = {digits[three >> 18], digits[three >> 12 & 63], left > 1 ? digits[three >> 6 & 63] : '=', left > 2 ? digits[three & 63] : '='};
        add(w, four, 4);
    }
    put(w, "\"");
}

/* Reading JSON. Text is decoded in place, because it never gets longer. */

typedef struct { mp_scene *scene; char *at; int depth; bool bad; } reader;

static void space(reader *r) { while (*r->at == ' ' || *r->at == '\t' || *r->at == '\r' || *r->at == '\n') r->at++; }

static uint32_t hex(reader *r) {
    uint32_t value = 0;
    for (int i = 0; i < 4; i++) {
        char c = *r->at;
        int digit = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1;
        if (digit < 0) { r->bad = true; return 0; }
        value = value << 4 | (uint32_t)digit;
        r->at++;
    }
    return value;
}

static const char *read_text(reader *r) {
    char *start = ++r->at, *out = start;
    while (*r->at && *r->at != '"') {
        if (*r->at != '\\') { *out++ = *r->at++; continue; }
        char c = *++r->at;
        if (!c) break;
        r->at++;
        if (c != 'u') {
            const char *from = "bfnrt", *to = "\b\f\n\r\t", *found = strchr(from, c);
            *out++ = found ? to[found - from] : c;
            continue;
        }
        uint32_t code = hex(r);
        if (code >= 0xD800 && code < 0xDC00 && r->at[0] == '\\' && r->at[1] == 'u') {
            r->at += 2;
            code = 0x10000 + ((code - 0xD800) << 10) + ((hex(r) - 0xDC00) & 0x3FF);
        }
        if (code < 0x80) *out++ = (char)code;
        else if (code < 0x800) { *out++ = (char)(0xC0 | code >> 6); *out++ = (char)(0x80 | (code & 63)); }
        else if (code < 0x10000) { *out++ = (char)(0xE0 | code >> 12); *out++ = (char)(0x80 | (code >> 6 & 63)); *out++ = (char)(0x80 | (code & 63)); }
        else { *out++ = (char)(0xF0 | code >> 18); *out++ = (char)(0x80 | (code >> 12 & 63)); *out++ = (char)(0x80 | (code >> 6 & 63)); *out++ = (char)(0x80 | (code & 63)); }
    }
    if (*r->at != '"') { r->bad = true; return ""; }
    r->at++;
    *out = 0;
    return start;
}

static mp_json read_value(reader *r) {
    mp_json value = {.kind = MP_NULL};
    space(r);
    char c = *r->at;
    if (r->bad) return value;
    if (c == '"') { value.kind = MP_TEXT; value.text = read_text(r); return value; }
    if (!strncmp(r->at, "true", 4)) { value.kind = MP_BOOL; value.flag = true; r->at += 4; return value; }
    if (!strncmp(r->at, "false", 5)) { value.kind = MP_BOOL; r->at += 5; return value; }
    if (!strncmp(r->at, "null", 4)) { r->at += 4; return value; }
    if (c != '[' && c != '{') {
        char *end;
        value.kind = MP_NUMBER;
        value.number = strtod(r->at, &end);
        r->bad = end == r->at;
        r->at = end;
        return value;
    }
    char close = c == '[' ? ']' : '}';
    value.kind = c == '[' ? MP_LIST : MP_RECORD;
    if (++r->depth > 64) { r->bad = true; return value; }
    r->at++;
    mp_json *items = NULL;
    const char **keys = NULL;
    size_t room = 0;
    for (space(r); *r->at != close && !r->bad; space(r)) {
        if (value.count) { if (*r->at != ',') { r->bad = true; break; } r->at++; space(r); }
        if (value.count == room) {
            room = room ? room * 2 : 8;
            items = need(realloc(items, room * sizeof *items));
            keys = need(realloc(keys, room * sizeof *keys));
        }
        keys[value.count] = "";
        if (close == '}') {
            if (*r->at != '"') { r->bad = true; break; }
            keys[value.count] = read_text(r);
            space(r);
            if (*r->at != ':') { r->bad = true; break; }
            r->at++;
        }
        items[value.count] = read_value(r);
        value.count++;
    }
    if (!r->bad) r->at++;
    r->depth--;
    if (value.count) {
        value.items = memcpy(mp_keep(r->scene, value.count * sizeof *items), items, value.count * sizeof *items);
        value.keys = memcpy(mp_keep(r->scene, value.count * sizeof *keys), keys, value.count * sizeof *keys);
    }
    free(items);
    free(keys);
    return value;
}

const mp_json *mp_get(const mp_json *record, const char *key) {
    if (record && record->kind == MP_RECORD)
        for (size_t i = 0; i < record->count; i++) if (!strcmp(record->keys[i], key)) return &record->items[i];
    return NULL;
}
const char *mp_text(const mp_json *value) { return value && value->kind == MP_TEXT ? value->text : ""; }
double mp_value(const mp_json *value) { return value && value->kind == MP_NUMBER ? value->number : 0; }

static double item(const mp_json *list, size_t i) { return list && list->kind == MP_LIST && i < list->count ? mp_value(&list->items[i]) : 0; }

mp_vector mp_take_vector(const mp_json *v) {
    mp_vector out = {.x = item(v, 0), .y = item(v, 1), .z = item(v, 2), .set = v != NULL};
    return out;
}
mp_quaternion mp_take_quaternion(const mp_json *v) {
    mp_quaternion out = {.x = item(v, 0), .y = item(v, 1), .z = item(v, 2), .w = item(v, 3), .set = v != NULL};
    return out;
}
mp_texts mp_take_texts(mp_scene *scene, const mp_json *value) {
    mp_texts out = {0};
    if (!value || value->kind != MP_LIST || !value->count) return out;
    const char **items = mp_keep(scene, value->count * sizeof *items);
    for (size_t i = 0; i < value->count; i++) items[i] = mp_text(&value->items[i]);
    out.items = items;
    out.count = value->count;
    return out;
}

const void *mp_take_buffer(mp_scene *scene, const mp_json *value, size_t size, size_t *count) {
    *count = 0;
    if (!value) return NULL;
    static const signed char bad = -1;
    signed char table[256];
    memset(table, bad, sizeof table);
    for (int i = 0; i < 64; i++) table[(unsigned char)digits[i]] = (signed char)i;
    const char *text = mp_text(value);
    size_t length = strlen(text);
    while (length && text[length - 1] == '=') length--;
    unsigned char *raw = mp_keep(scene, length * 3 / 4 + 1);
    size_t bytes = 0;
    uint32_t bits = 0;
    for (size_t i = 0; i < length; i++) {
        int digit = table[(unsigned char)text[i]];
        if (digit < 0) { refuse(scene, "invalid_reply", "MacPoly sent a damaged buffer."); return NULL; }
        bits = bits << 6 | (uint32_t)digit;
        if (i % 4) raw[bytes++] = (unsigned char)(bits >> (6 - 2 * (i % 4)));
    }
    if (bytes % size) { refuse(scene, "invalid_reply", "MacPoly sent an incomplete buffer."); return NULL; }
    *count = bytes / size;
    return raw;
}

/* The connection */

static void lost(mp_scene *scene) { refuse(scene, "cancelled", "MacPoly closed the connection."); }

static bool send_all(mp_scene *scene, const char *text, size_t length) {
    while (length) {
        ssize_t sent = write(scene->socket, text, length);
        if (sent < 0 && errno == EINTR) continue;
        if (sent <= 0) { lost(scene); return false; }
        text += sent;
        length -= (size_t)sent;
    }
    return true;
}

/* One line, without its end. */
static char *receive(mp_scene *scene) {
    size_t searched = 0;
    for (;;) {
        char *end = scene->input_length > searched ? memchr(scene->input + searched, '\n', scene->input_length - searched) : NULL;
        if (end) {
            size_t length = (size_t)(end - scene->input);
            char *line = mp_keep(scene, length + 1);
            memcpy(line, scene->input, length);
            scene->input_length -= length + 1;
            memmove(scene->input, end + 1, scene->input_length);
            return line;
        }
        searched = scene->input_length;
        if (scene->input_room - scene->input_length < 65536) {
            scene->input_room = scene->input_room * 2 + 65536;
            scene->input = need(realloc(scene->input, scene->input_room));
        }
        ssize_t got = read(scene->socket, scene->input + scene->input_length, scene->input_room - scene->input_length);
        if (got < 0 && errno == EINTR) continue;
        if (got <= 0) { lost(scene); return NULL; }
        scene->input_length += (size_t)got;
    }
}

/* `context` names the refused command in the message. */
static const mp_json *call(mp_scene *scene, const char *method, const char *params, const char *context) {
    if (scene->failed) return NULL;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "jsonrpc", "2.0", true);
    mp_put_long(&w, "id", ++scene->count);
    mp_put_text(&w, "method", method, true);
    mp_put_json(&w, "params", params);
    put(&w, "}\n");
    bool sent = send_all(scene, w.text, w.length);
    free(w.text);
    char *line = sent ? receive(scene) : NULL;
    if (!line) return NULL;
    reader r = {.scene = scene, .at = line};
    mp_json *reply = mp_keep(scene, sizeof *reply);
    *reply = read_value(&r);
    const mp_json *error = mp_get(reply, "error"), *result = mp_get(reply, "result");
    if (r.bad || (!error && !result)) { refuse(scene, "invalid_reply", "MacPoly sent a reply that could not be read."); return NULL; }
    if (error) {
        const char *text = mp_text(mp_get(error, "message"));
        size_t room = strlen(text) + (context ? strlen(context) : 0) + 3;
        char *message = mp_keep(scene, room);
        /* Many messages already start with the command. */
        if (context && strncmp(text, context, strlen(context))) snprintf(message, room, "%s: %s", context, text);
        else snprintf(message, room, "%s", text);
        refuse(scene, mp_text(mp_get(mp_get(error, "data"), "code")), message);
        return NULL;
    }
    return result;
}

const mp_json *mp_batch(mp_scene *scene, const mp_step *steps, size_t count) {
    if (scene->failed) return NULL;
    mp_writer w = {.scene = scene};
    put(&w, "{\"commands\":[");
    for (size_t i = 0; i < count; i++) {
        const char *fields = steps[i].fields ? steps[i].fields : "{}";
        put(&w, i ? ",{\"op\":" : "{\"op\":");
        put_quoted(&w, steps[i].name);
        if (strcmp(fields, "{}")) { put(&w, ","); put(&w, fields + 1); } else put(&w, "}");
    }
    put(&w, "]");
    const mp_json *results = mp_get(call(scene, "session.run", mp_end(&w), count == 1 ? steps->name : NULL), "results");
    if (scene->failed) return NULL;
    if (results && results->kind == MP_LIST && results->count == count) return results;
    refuse(scene, "invalid_reply", "MacPoly sent an incomplete reply.");
    return NULL;
}

const mp_json *mp_command(mp_scene *scene, const char *name, const char *fields) {
    mp_step step = {name, fields};
    const mp_json *results = mp_batch(scene, &step, 1);
    return results ? results->items : NULL;
}

mp_tool_reply mp_tool(mp_scene *scene, const char *name, const char *settings) {
    mp_tool_reply out = {0};
    if (scene->failed) return out;
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "tool", name, true);
    mp_put_json(&w, "settings", settings);
    const mp_json *reply = call(scene, "session.tool", mp_end(&w), name), *pictures = mp_get(reply, "pictures");
    if (!reply) return out;
    out.result = mp_get(reply, "result");
    out.notes = mp_take_texts(scene, mp_get(reply, "notes"));
    out.selection = mp_take_texts(scene, mp_get(reply, "selection"));
    if (!pictures || !pictures->count) return out;
    mp_picture *items = mp_keep(scene, pictures->count * sizeof *items);
    for (size_t i = 0; i < pictures->count; i++) {
        items[i].type = mp_text(mp_get(&pictures->items[i], "type"));
        items[i].data = mp_take_buffer(scene, mp_get(&pictures->items[i], "data"), 1, &items[i].size);
    }
    out.pictures = items;
    out.picture_count = pictures->count;
    return out;
}

mp_scene *mp_open(unsigned needs) {
    mp_scene *scene = need(calloc(1, sizeof *scene));
    scene->socket = -1;
    const char *path = getenv("MACPOLY_SOCKET"), *token = getenv("MACPOLY_TOKEN");
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    if (!path || !token || strlen(path) >= sizeof address.sun_path) {
        refuse(scene, "invalid_request", "Run this script in MacPoly, or with: macpoly script run <script> --project <project> --preview");
        return scene;
    }
    strcpy(address.sun_path, path);
    scene->socket = socket(AF_UNIX, SOCK_STREAM, 0);
    if (scene->socket < 0 || connect(scene->socket, (struct sockaddr *)&address, sizeof address)) { lost(scene); return scene; }
#ifdef SO_NOSIGPIPE
    int on = 1;
    setsockopt(scene->socket, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
#endif
    const char *names[32];
    mp_texts permissions = {names, 0};
    for (size_t i = 0; i < mp_permission_count; i++) if (needs >> i & 1) names[permissions.count++] = mp_permission_names[i];
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "token", token, true);
    mp_put_long(&w, "protocol", MP_PROTOCOL);
    mp_put_text(&w, "client", "c", true);
    if (permissions.count) mp_put_texts(&w, "permissions", permissions, true);
    call(scene, "session.open", mp_end(&w), NULL);
    return scene;
}

void mp_commit(mp_scene *scene, const char *label) {
    mp_writer w = mp_begin(scene);
    mp_put_text(&w, "label", label, true);
    call(scene, "session.finish", mp_end(&w), NULL);
}

void mp_discard(mp_scene *scene) {
    if (!scene) return;
    /* Without session.finish, MacPoly drops the copy. */
    if (scene->socket >= 0) close(scene->socket);
    for (block *b = scene->kept; b;) { block *next = b->next; free(b); b = next; }
    free(scene->message);
    free(scene->input);
    free(scene);
}

int mp_finish(mp_scene *scene, const char *label) {
    mp_commit(scene, label);
    bool failed = scene->failed;
    if (failed) fprintf(stderr, "%s\n", scene->message);
    mp_discard(scene);
    return failed;
}

/* The scene */

void mp_new_id(char id[37]) {
    unsigned char b[16];
    arc4random_buf(b, sizeof b);
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    for (int i = 0, at = 0; i < 16; i++) {
        if (i == 4 || i == 6 || i == 8 || i == 10) id[at++] = '-';
        at += snprintf(id + at, (size_t)(37 - at), "%02x", b[i]);
    }
}

mp_parts mp_faces(const int *numbers, size_t count) { return (mp_parts){.faces = {numbers, count}}; }
mp_parts mp_edges(const int *numbers, size_t count) { return (mp_parts){.edges = {numbers, count}}; }
mp_parts mp_vertices(const int *numbers, size_t count) { return (mp_parts){.vertices = {numbers, count}}; }
mp_parts mp_part(const char *words) { return (mp_parts){.part = words}; }

mp_object mp_add(mp_scene *scene, const char *name, const char *shape) {
    return mp_add_sized(scene, name, shape, (mp_vector){0});
}

mp_object mp_add_sized(mp_scene *scene, const char *name, const char *shape, mp_vector size) {
    mp_object object = {.scene = scene};
    char mesh[37];
    mp_new_id(object.id);
    mp_new_id(mesh);
    mp_cmd_object_add(scene, (mp_object_add_fields){.id = object.id, .mesh_id = mesh, .name = name, .primitive = shape, .size = size});
    return object;
}

/* What a list of things holds: the ID and the name of each. */
typedef struct { const char **ids, **names; size_t count, room; } found_list;

static void collect(found_list *list, const mp_json *records) {
    for (size_t i = 0; records && i < records->count; i++) {
        if (list->count == list->room) {
            list->room = list->room ? list->room * 2 : 64;
            list->ids = need(realloc(list->ids, list->room * sizeof *list->ids));
            list->names = need(realloc(list->names, list->room * sizeof *list->names));
        }
        list->ids[list->count] = mp_text(mp_get(&records->items[i], "id"));
        list->names[list->count++] = mp_text(mp_get(&records->items[i], "name"));
    }
}

/* Reads a list to its end, one page after another. */
#define ALL_PAGES(list, command, key) \
    for (long total = 1; (long)list.count < total;) { \
        mp_##command##_result page = mp_cmd_##command(scene, (mp_##command##_fields){.offset = mp_int((long)list.count), .count = mp_int(1024)}); \
        if (scene->failed || !page.key || !page.key->count) break; \
        total = page.total; \
        collect(&list, page.key); \
    }

/* Turns it into a list that lives as long as the scene. `owner` is what the things belong to. */
#define KEEP(out, list, type, owner, value) do { \
        if (list.count) { \
            size_t size = list.count * sizeof *out.items; \
            char *items = mp_keep(scene, size); \
            for (size_t i = 0; i < list.count; i++) { \
                type item = {.owner = value}; \
                snprintf(item.id, sizeof item.id, "%s", list.ids[i]); \
                memcpy(items + i * sizeof item, &item, sizeof item); \
            } \
            out.items = (void *)items; \
            out.names = memcpy(mp_keep(scene, list.count * sizeof *list.names), list.names, list.count * sizeof *list.names); \
            out.count = list.count; \
        } \
        free(list.ids); \
        free(list.names); \
    } while (0)

/* Where the one thing with this name is. Without it, the script fails. */
static size_t only(mp_scene *scene, const char *kind, const char *name, const char *const *names, size_t count, const void *items, size_t size, size_t id) {
    size_t found = 0, matches = 0, used = 0;
    char ids[320] = "", message[640];
    for (size_t i = 0; i < count; i++) {
        if (strcmp(names[i], name)) continue;
        if (!matches++) found = i;
        if (matches <= 8) used += (size_t)snprintf(ids + used, sizeof ids - used, "%s%s", used ? ", " : "", (const char *)items + i * size + id);
    }
    if (matches == 1 || scene->failed) return found;
    if (matches) snprintf(message, sizeof message, "%zu %s are named \"%.200s\". Use the ID of the one you mean: %s", matches, kind, name, ids);
    else snprintf(message, sizeof message, "No %s are named \"%.200s\".", kind, name);
    mp_fail(scene, message);
    return found;
}
#define ONLY(kind, all, name) only(scene, kind, name, all.names, all.count, all.items, sizeof *all.items, offsetof(__typeof__(*all.items), id))

mp_objects mp_list_objects(mp_scene *scene) {
    found_list list = {0};
    mp_objects out = {0};
    ALL_PAGES(list, objects_list, objects)
    KEEP(out, list, mp_object, scene, scene);
    return out;
}
mp_materials mp_list_materials(mp_scene *scene) {
    found_list list = {0};
    mp_materials out = {0};
    ALL_PAGES(list, materials_list, materials)
    KEEP(out, list, mp_material, scene, scene);
    return out;
}
mp_collections mp_list_collections(mp_scene *scene) {
    found_list list = {0};
    mp_collections out = {0};
    ALL_PAGES(list, collections_list, collections)
    KEEP(out, list, mp_collection, scene, scene);
    return out;
}
mp_modifiers mp_list_modifiers(mp_object object) {
    mp_scene *scene = object.scene;
    found_list list = {0};
    mp_modifiers out = {0};
    collect(&list, mp_cmd_modifiers_list(scene, (mp_modifiers_list_fields){.id = object.id}).modifiers);
    KEEP(out, list, mp_modifier, object, object);
    return out;
}

mp_object mp_find(mp_scene *scene, const char *name) {
    mp_objects all = mp_list_objects(scene);
    size_t index = ONLY("objects", all, name);
    return all.count ? all.items[index] : (mp_object){.scene = scene};
}
mp_material mp_find_material(mp_scene *scene, const char *name) {
    mp_materials all = mp_list_materials(scene);
    size_t index = ONLY("materials", all, name);
    return all.count ? all.items[index] : (mp_material){.scene = scene};
}
mp_collection mp_find_collection(mp_scene *scene, const char *name) {
    mp_collections all = mp_list_collections(scene);
    size_t index = ONLY("collections", all, name);
    return all.count ? all.items[index] : (mp_collection){.scene = scene};
}

mp_objects mp_selection(mp_scene *scene) {
    mp_texts ids = mp_cmd_selection_get(scene).ids;
    mp_objects out = {0};
    if (scene->failed || !ids.count) return out;
    mp_object *items = mp_keep(scene, ids.count * sizeof *items);
    for (size_t i = 0; i < ids.count; i++) {
        items[i] = (mp_object){.scene = scene};
        snprintf(items[i].id, sizeof items[i].id, "%s", ids.items[i]);
    }
    out.items = items;
    out.count = ids.count;
    return out;
}

void mp_select(mp_scene *scene, const mp_object *objects, size_t count) {
    const char **ids = mp_keep(scene, (count + 1) * sizeof *ids);
    for (size_t i = 0; i < count; i++) ids[i] = objects[i].id;
    mp_cmd_selection_set(scene, (mp_selection_set_fields){.ids = {ids, count}});
}

void mp_place_object(mp_object object, mp_place place) {
    mp_cmd_object_transform(object.scene, (mp_object_transform_fields){.id = object.id, .translation = place.position, .rotation = place.rotation,
        .degrees = place.degrees, .scale = place.scale});
}
mp_object_get_result mp_read(mp_object object) { return mp_cmd_object_get(object.scene, (mp_object_get_fields){.id = object.id}); }
void mp_show(mp_object object, bool visible) {
    const char *id = object.id;
    mp_cmd_object_visibility(object.scene, (mp_object_visibility_fields){.ids = {&id, 1}, .visible = visible});
}
void mp_lock(mp_object object, bool locked) {
    const char *id = object.id;
    mp_cmd_object_lock(object.scene, (mp_object_lock_fields){.ids = {&id, 1}, .locked = locked});
}
void mp_clear_parent(mp_object object) { mp_cmd_object_parent(object.scene, (mp_object_parent_fields){.id = object.id}); }
void mp_clear_material(mp_object object) { mp_cmd_material_unassign(object.scene, (mp_material_unassign_fields){.id = object.id}); }

void mp_rename_material(mp_material material, const char *name) {
    mp_cmd_material_set(material.scene, (mp_material_set_fields){.material_id = material.id, .name = name});
}
mp_material mp_copy_material(mp_material material) {
    mp_material copy = {.scene = material.scene};
    mp_new_id(copy.id);
    mp_cmd_material_copy(material.scene, (mp_material_copy_fields){.material_id = material.id, .new_material_id = copy.id});
    return copy;
}
void mp_clear_texture(mp_material material, const char *channel) {
    mp_cmd_material_clear_texture(material.scene, (mp_material_clear_texture_fields){.material_id = material.id, .channel = channel});
}
void mp_remove_material(mp_material material) { mp_cmd_material_remove(material.scene, (mp_material_remove_fields){.material_id = material.id}); }
void mp_remove_unused_materials(mp_scene *scene) { mp_cmd_materials_remove_unused(scene); }

mp_collection mp_add_collection(mp_scene *scene, const char *name) {
    mp_collection made = {.scene = scene};
    mp_new_id(made.id);
    mp_cmd_collection_add(scene, (mp_collection_add_fields){.collection_id = made.id, .name = name});
    return made;
}
void mp_set_collection(mp_object object, mp_collection collection) {
    const char *id = object.id;
    mp_cmd_object_collection(object.scene, (mp_object_collection_fields){.ids = {&id, 1}, .collection_id = collection.id});
}
void mp_rename_collection(mp_collection collection, const char *name) {
    mp_cmd_collection_set(collection.scene, (mp_collection_set_fields){.collection_id = collection.id, .name = name});
}
void mp_show_collection(mp_collection collection, bool visible) {
    mp_cmd_collection_set(collection.scene, (mp_collection_set_fields){.collection_id = collection.id, .visible = visible ? mp_yes : mp_no});
}
void mp_lock_collection(mp_collection collection, bool locked) {
    mp_cmd_collection_set(collection.scene, (mp_collection_set_fields){.collection_id = collection.id, .locked = locked ? mp_yes : mp_no});
}
void mp_set_collection_parent(mp_collection collection, mp_collection parent) {
    mp_cmd_collection_set(collection.scene, (mp_collection_set_fields){.collection_id = collection.id, .parent_collection_id = parent.id});
}
void mp_look_at(mp_object object, mp_vector point) {
    mp_cmd_object_look_at(object.scene, (mp_object_look_at_fields){.id = object.id, .look_at = point});
}

void mp_rename(mp_object object, const char *name) { mp_cmd_object_rename(object.scene, (mp_object_rename_fields){.id = object.id, .name = name}); }
void mp_remove(mp_object object) {
    const char *id = object.id;
    mp_cmd_object_remove(object.scene, (mp_object_remove_fields){.ids = {&id, 1}});
}
void mp_set_parent(mp_object object, mp_object parent) {
    mp_cmd_object_parent(object.scene, (mp_object_parent_fields){.id = object.id, .parent_id = parent.id});
}
void mp_set_material(mp_object object, mp_material material) {
    mp_cmd_material_assign(object.scene, (mp_material_assign_fields){.id = object.id, .material_id = material.id});
}

mp_mesh mp_read_mesh(mp_object object) {
    mp_mesh_read_result data = mp_cmd_mesh_read(object.scene, (mp_mesh_read_fields){.id = object.id});
    mp_mesh mesh = {0};
    if (object.scene->failed) return mesh;
    size_t count = data.positions.count / 3;
    mp_vector *points = mp_keep(object.scene, (count + 1) * sizeof *points);
    for (size_t i = 0; i < count; i++) points[i] = mp_vec(data.positions.items[i * 3], data.positions.items[i * 3 + 1], data.positions.items[i * 3 + 2]);
    return (mp_mesh){points, count, data.counts.items, data.counts.count, data.indices.items, data.indices.count};
}

static mp_doubles positions(mp_scene *scene, mp_mesh mesh) {
    double *numbers = mp_keep(scene, (mesh.point_count + 1) * 3 * sizeof *numbers);
    for (size_t i = 0; i < mesh.point_count; i++) {
        numbers[i * 3] = mesh.points[i].x;
        numbers[i * 3 + 1] = mesh.points[i].y;
        numbers[i * 3 + 2] = mesh.points[i].z;
    }
    return (mp_doubles){numbers, mesh.point_count * 3};
}
mp_object mp_add_mesh(mp_scene *scene, const char *name, mp_mesh mesh) {
    mp_object object = {.scene = scene};
    char id[37];
    mp_new_id(object.id);
    mp_new_id(id);
    mp_cmd_mesh_add(scene, (mp_mesh_add_fields){.id = object.id, .mesh_id = id, .name = name, .positions = positions(scene, mesh),
        .counts = {mesh.counts, mesh.face_count}, .indices = {mesh.indices, mesh.index_count}});
    return object;
}
void mp_replace_mesh(mp_object object, mp_mesh mesh) {
    mp_cmd_mesh_replace(object.scene, (mp_mesh_replace_fields){.id = object.id, .positions = positions(object.scene, mesh),
        .counts = {mesh.counts, mesh.face_count}, .indices = {mesh.indices, mesh.index_count}});
}

void mp_reduce_mesh(mp_object object, long triangles) {
    mp_cmd_mesh_reduce(object.scene, (mp_mesh_reduce_fields){.id = object.id, .triangles = triangles});
}

static void change(mp_modifier modifier, mp_modifier_set_fields fields) {
    fields.id = modifier.object.id;
    fields.modifier_id = modifier.id;
    mp_cmd_modifier_set(modifier.object.scene, fields);
}
void mp_rename_modifier(mp_modifier modifier, const char *name) { change(modifier, (mp_modifier_set_fields){.name = name}); }
void mp_enable_modifier(mp_modifier modifier, bool enabled) { change(modifier, (mp_modifier_set_fields){.enabled = enabled ? mp_yes : mp_no}); }
void mp_move_modifier(mp_modifier modifier, int index) {
    mp_cmd_modifier_move(modifier.object.scene, (mp_modifier_move_fields){.id = modifier.object.id, .modifier_id = modifier.id, .index = index});
}
void mp_remove_modifier(mp_modifier modifier) {
    mp_cmd_modifier_remove(modifier.object.scene, (mp_modifier_remove_fields){.id = modifier.object.id, .modifier_id = modifier.id});
}
void mp_apply_modifier(mp_modifier modifier) {
    mp_cmd_modifier_apply(modifier.object.scene, (mp_modifier_apply_fields){.id = modifier.object.id, .modifier_id = modifier.id});
}
