#include <stdbool.h>
#include <stdio.h>
#include <SDL3/SDL.h>
#include <SDL3/SDL_vulkan.h>

int main(void) {
    printf("SDL_INIT_VIDEO %llu\n", (unsigned long long)SDL_INIT_VIDEO);
    printf("SDL_WINDOW_VULKAN %llu\n", (unsigned long long)SDL_WINDOW_VULKAN);
    printf("sizeof_SDL_InitFlags %zu\n", sizeof(SDL_InitFlags));
    printf("sizeof_SDL_WindowFlags %zu\n", sizeof(SDL_WindowFlags));
    printf("sizeof_bool %zu\n", sizeof(bool));
    printf("sizeof_VkSurfaceKHR %zu\n", sizeof(VkSurfaceKHR));
    return 0;
}
