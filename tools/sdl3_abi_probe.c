#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <SDL3/SDL.h>
#include <SDL3/SDL_vulkan.h>

/* Verify all SDL3 function prototypes attached in bindings/sdl3/sdl3.rb at compile time
 * without emitting runtime symbol references or unused-variable warnings. */
#define CHECK_SDL3_FN(ret, name, params) \
    (void)sizeof(*(ret (SDLCALL **) params)0 = name)

int main(void) {
    CHECK_SDL3_FN(bool, SDL_InitSubSystem, (uint32_t));
    CHECK_SDL3_FN(void, SDL_QuitSubSystem, (uint32_t));
    CHECK_SDL3_FN(const char *, SDL_GetError, (void));
    CHECK_SDL3_FN(SDL_Window *, SDL_CreateWindow, (const char *, int, int, uint64_t));
    CHECK_SDL3_FN(void, SDL_DestroyWindow, (SDL_Window *));
    CHECK_SDL3_FN(bool, SDL_Vulkan_LoadLibrary, (const char *));
    CHECK_SDL3_FN(void, SDL_Vulkan_UnloadLibrary, (void));
    CHECK_SDL3_FN(SDL_FunctionPointer, SDL_Vulkan_GetVkGetInstanceProcAddr, (void));
    CHECK_SDL3_FN(const char * const *, SDL_Vulkan_GetInstanceExtensions, (uint32_t *));
    CHECK_SDL3_FN(bool, SDL_Vulkan_CreateSurface, (SDL_Window *, VkInstance, const struct VkAllocationCallbacks *, VkSurfaceKHR *));
    CHECK_SDL3_FN(void, SDL_Vulkan_DestroySurface, (VkInstance, VkSurfaceKHR, const struct VkAllocationCallbacks *));

    printf("SDL_INIT_VIDEO %llu\n", (unsigned long long)SDL_INIT_VIDEO);
    printf("SDL_WINDOW_VULKAN %llu\n", (unsigned long long)SDL_WINDOW_VULKAN);
    printf("sizeof_SDL_InitFlags %zu\n", sizeof(SDL_InitFlags));
    printf("sizeof_SDL_WindowFlags %zu\n", sizeof(SDL_WindowFlags));
    printf("sizeof_bool %zu\n", sizeof(bool));
    printf("sizeof_int %zu\n", sizeof(int));
    printf("sizeof_VkSurfaceKHR %zu\n", sizeof(VkSurfaceKHR));
    return 0;
}
