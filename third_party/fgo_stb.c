/* fgo_stb.dll 导出单元：把 stb_image 与 stb_image_write 编译进独立 DLL，
 * 避免主程序链接 libc / C 源码而锁死在 LLVM 后端。 */

#define STB_IMAGE_IMPLEMENTATION
#define STB_IMAGE_STATIC
#include "stb_image.h"

#define STB_IMAGE_WRITE_IMPLEMENTATION
#define STB_IMAGE_WRITE_STATIC
#include "stb_image_write.h"

#ifdef _WIN32
#define FGO_STB_EXPORT __declspec(dllexport)
#else
#define FGO_STB_EXPORT __attribute__((visibility("default")))
#endif

FGO_STB_EXPORT unsigned char* fgo_stbi_load_from_memory(
    const unsigned char* buffer, int len, int* x, int* y, int* channels_in_file, int desired_channels) {
    return stbi_load_from_memory(buffer, len, x, y, channels_in_file, desired_channels);
}

FGO_STB_EXPORT void fgo_stbi_image_free(void* retval_from_stbi_load) {
    stbi_image_free(retval_from_stbi_load);
}

FGO_STB_EXPORT int fgo_stbi_write_jpg_to_func(
    stbi_write_func* func, void* context, int w, int h, int comp, const void* data, int quality) {
    return stbi_write_jpg_to_func(func, context, w, h, comp, data, quality);
}

FGO_STB_EXPORT int fgo_stbi_write_png_to_func(
    stbi_write_func* func, void* context, int w, int h, int comp, const void* data, int stride_in_bytes) {
    return stbi_write_png_to_func(func, context, w, h, comp, data, stride_in_bytes);
}
