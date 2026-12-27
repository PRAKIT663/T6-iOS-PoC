// The C interface between the Swift app and the engine parts under test.
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct { int run, passed, failed, known, missing; double seconds; } t6_ppc_result;
t6_ppc_result t6_ppc_tests(const char* data_path, const char* names_path, const char* report_path);

// ReXGlue's guest memory layer (sdk/src/core/memory_posix.cpp with the iOS patch): one 4.5 GB object, mapped at the
// guest views, checked for aliasing and protection. 1 = passed; `text` gets the details.
int t6_memory_test(char* text, int size);

// plume's Metal back end with Renut's own host shaders. `layer`: a CAMetalLayer; `view`: its UIView.
typedef struct t6_renderer t6_renderer;
t6_renderer* t6_renderer_create(void* view, void* layer, const char* shader_dir, int height, char* text, int size);
int t6_renderer_frame(t6_renderer*, float seconds, float x, float y, uint32_t buttons);
void t6_renderer_destroy(t6_renderer*);
// Draws one frame off screen at 16:9 `height`, reads both passes back and checks known pixels. 1 = passed.
// `rgba` (may be null): width * height * 4 bytes of the final pass.
int t6_render_selftest(const char* shader_dir, int height, uint8_t* rgba, char* text, int size);

#ifdef __cplusplus
}
#endif
