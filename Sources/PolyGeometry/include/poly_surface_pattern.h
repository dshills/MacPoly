#ifndef POLY_SURFACE_PATTERN_H
#define POLY_SURFACE_PATTERN_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The built-in surface patterns, worked out on the processor with the code of the shader.
/// `position` is a point of the mesh times the size of the object along each axis.
/// Changes the linear color and the roughness, and writes the light that the pattern gives off.
void pg_surface_pattern_color(uint32_t code, float scale, const float position[3], float color[3], float *roughness, float glow[3]);

/// Tilts a unit normal the way the pattern does. Both are in the space of `position`.
void pg_surface_pattern_bump(uint32_t code, float scale, const float position[3], const float facing[3], float normal[3]);

#ifdef __cplusplus
}
#endif

#endif
