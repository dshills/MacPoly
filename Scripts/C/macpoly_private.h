/* Shared by macpoly.c and the generated files. Not for scripts. */
#ifndef MACPOLY_PRIVATE_H
#define MACPOLY_PRIVATE_H
#include "macpoly.h"

#ifdef __cplusplus
extern "C" {
#endif

extern const char *const mp_permission_names[];
extern const size_t mp_permission_count;

typedef struct { mp_scene *scene; char *text; size_t length, room; bool has_fields; } mp_writer;
mp_writer mp_begin(mp_scene *scene);
const char *mp_end(mp_writer *writer);
void mp_put_text(mp_writer *w, const char *key, const char *value, bool required);
void mp_put_json(mp_writer *w, const char *key, const char *json);
void mp_put_double(mp_writer *w, const char *key, double value);
void mp_put_long(mp_writer *w, const char *key, long value);
void mp_put_bool(mp_writer *w, const char *key, bool value);
void mp_put_numbers(mp_writer *w, const char *key, const double *values, size_t count);
void mp_put_integers(mp_writer *w, const char *key, mp_integers values, bool required);
void mp_put_texts(mp_writer *w, const char *key, mp_texts values, bool required);
/* Little-endian numbers as base64. */
void mp_put_buffer(mp_writer *w, const char *key, const void *items, size_t bytes, bool required);

void *mp_keep(mp_scene *scene, size_t size);
mp_texts mp_take_texts(mp_scene *scene, const mp_json *value);
mp_vector mp_take_vector(const mp_json *value);
mp_quaternion mp_take_quaternion(const mp_json *value);
const void *mp_take_buffer(mp_scene *scene, const mp_json *value, size_t size, size_t *count);

/* The settings of tools. One that is left out is not sent, and MacPoly says when the tool needs it. */
void mp_set_text(mp_writer *w, const char *key, const char *value);
void mp_set_number(mp_writer *w, const char *key, mp_number value);
void mp_set_integer(mp_writer *w, const char *key, mp_integer value);
void mp_set_flag(mp_writer *w, const char *key, mp_flag value);
void mp_set_vector(mp_writer *w, const char *key, mp_vector value);
void mp_set_texts(mp_writer *w, const char *key, mp_texts value);
void mp_set_numbers(mp_writer *w, const char *key, mp_doubles value);
void mp_set_integers(mp_writer *w, const char *key, mp_integers value);
void mp_set_vectors(mp_writer *w, const char *key, mp_vectors value);
void mp_set_json(mp_writer *w, const char *key, const char *value);

#ifdef __cplusplus
}
#endif
#endif
