#include <stdbool.h>
#include <stddef.h>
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
    CHECK_SDL3_FN(SDL_WindowID, SDL_GetWindowID, (SDL_Window *));
    CHECK_SDL3_FN(bool, SDL_GetWindowSizeInPixels, (SDL_Window *, int *, int *));
    CHECK_SDL3_FN(bool, SDL_SetWindowSize, (SDL_Window *, int, int));
    CHECK_SDL3_FN(bool, SDL_PollEvent, (SDL_Event *));
    CHECK_SDL3_FN(bool, SDL_Vulkan_LoadLibrary, (const char *));
    CHECK_SDL3_FN(void, SDL_Vulkan_UnloadLibrary, (void));
    CHECK_SDL3_FN(SDL_FunctionPointer, SDL_Vulkan_GetVkGetInstanceProcAddr, (void));
    CHECK_SDL3_FN(const char * const *, SDL_Vulkan_GetInstanceExtensions, (uint32_t *));
    CHECK_SDL3_FN(bool, SDL_Vulkan_CreateSurface, (SDL_Window *, VkInstance, const struct VkAllocationCallbacks *, VkSurfaceKHR *));
    CHECK_SDL3_FN(void, SDL_Vulkan_DestroySurface, (VkInstance, VkSurfaceKHR, const struct VkAllocationCallbacks *));
    CHECK_SDL3_FN(SDL_AudioDeviceID, SDL_OpenAudioDevice, (SDL_AudioDeviceID, const SDL_AudioSpec *));
    CHECK_SDL3_FN(void, SDL_CloseAudioDevice, (SDL_AudioDeviceID));
    CHECK_SDL3_FN(bool, SDL_SetAudioDeviceGain, (SDL_AudioDeviceID, float));
    CHECK_SDL3_FN(bool, SDL_PauseAudioDevice, (SDL_AudioDeviceID));
    CHECK_SDL3_FN(bool, SDL_ResumeAudioDevice, (SDL_AudioDeviceID));
    CHECK_SDL3_FN(SDL_AudioStream *, SDL_CreateAudioStream, (const SDL_AudioSpec *, const SDL_AudioSpec *));
    CHECK_SDL3_FN(void, SDL_DestroyAudioStream, (SDL_AudioStream *));
    CHECK_SDL3_FN(bool, SDL_BindAudioStream, (SDL_AudioDeviceID, SDL_AudioStream *));
    CHECK_SDL3_FN(void, SDL_UnbindAudioStream, (SDL_AudioStream *));
    CHECK_SDL3_FN(bool, SDL_PutAudioStreamData, (SDL_AudioStream *, const void *, int));
    CHECK_SDL3_FN(bool, SDL_ClearAudioStream, (SDL_AudioStream *));
    CHECK_SDL3_FN(int, SDL_GetAudioStreamQueued, (SDL_AudioStream *));
    CHECK_SDL3_FN(int, SDL_GetAudioStreamAvailable, (SDL_AudioStream *));
    CHECK_SDL3_FN(bool, SDL_SetAudioStreamGain, (SDL_AudioStream *, float));
    CHECK_SDL3_FN(bool, SDL_SetAudioStreamFrequencyRatio, (SDL_AudioStream *, float));
    CHECK_SDL3_FN(bool, SDL_FlushAudioStream, (SDL_AudioStream *));

    printf("SDL_INIT_VIDEO %llu\n", (unsigned long long)SDL_INIT_VIDEO);
    printf("SDL_INIT_AUDIO %llu\n", (unsigned long long)SDL_INIT_AUDIO);
    printf("SDL_WINDOW_VULKAN %llu\n", (unsigned long long)SDL_WINDOW_VULKAN);
    printf("SDL_WINDOW_RESIZABLE %llu\n", (unsigned long long)SDL_WINDOW_RESIZABLE);
    printf("SDL_EVENT_QUIT %llu\n", (unsigned long long)SDL_EVENT_QUIT);
    printf("SDL_EVENT_WINDOW_SHOWN %llu\n", (unsigned long long)SDL_EVENT_WINDOW_SHOWN);
    printf("SDL_EVENT_WINDOW_HIDDEN %llu\n", (unsigned long long)SDL_EVENT_WINDOW_HIDDEN);
    printf("SDL_EVENT_WINDOW_RESIZED %llu\n", (unsigned long long)SDL_EVENT_WINDOW_RESIZED);
    printf("SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED %llu\n", (unsigned long long)SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED);
    printf("SDL_EVENT_WINDOW_MINIMIZED %llu\n", (unsigned long long)SDL_EVENT_WINDOW_MINIMIZED);
    printf("SDL_EVENT_WINDOW_RESTORED %llu\n", (unsigned long long)SDL_EVENT_WINDOW_RESTORED);
    printf("SDL_EVENT_WINDOW_CLOSE_REQUESTED %llu\n", (unsigned long long)SDL_EVENT_WINDOW_CLOSE_REQUESTED);
    printf("sizeof_SDL_InitFlags %zu\n", sizeof(SDL_InitFlags));
    printf("sizeof_SDL_WindowFlags %zu\n", sizeof(SDL_WindowFlags));
    printf("sizeof_bool %zu\n", sizeof(bool));
    printf("sizeof_int %zu\n", sizeof(int));
    printf("sizeof_VkSurfaceKHR %zu\n", sizeof(VkSurfaceKHR));
    printf("sizeof_SDL_Event %zu\n", sizeof(SDL_Event));
    printf("sizeof_SDL_EventType %zu\n", sizeof(SDL_EventType));
    printf("sizeof_SDL_WindowID %zu\n", sizeof(SDL_WindowID));
    printf("offsetof_SDL_WindowEvent_type %zu\n", offsetof(SDL_WindowEvent, type));
    printf("offsetof_SDL_WindowEvent_windowID %zu\n", offsetof(SDL_WindowEvent, windowID));
    printf("offsetof_SDL_WindowEvent_data1 %zu\n", offsetof(SDL_WindowEvent, data1));
    printf("offsetof_SDL_WindowEvent_data2 %zu\n", offsetof(SDL_WindowEvent, data2));
    printf("SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK %llu\n", (unsigned long long)SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK);
    printf("SDL_AUDIO_U8 %llu\n", (unsigned long long)SDL_AUDIO_U8);
    printf("SDL_AUDIO_S16 %llu\n", (unsigned long long)SDL_AUDIO_S16);
    printf("SDL_AUDIO_S32 %llu\n", (unsigned long long)SDL_AUDIO_S32);
    printf("SDL_AUDIO_F32 %llu\n", (unsigned long long)SDL_AUDIO_F32);
    printf("sizeof_SDL_AudioSpec %zu\n", sizeof(SDL_AudioSpec));
    printf("offsetof_SDL_AudioSpec_format %zu\n", offsetof(SDL_AudioSpec, format));
    printf("offsetof_SDL_AudioSpec_channels %zu\n", offsetof(SDL_AudioSpec, channels));
    printf("offsetof_SDL_AudioSpec_freq %zu\n", offsetof(SDL_AudioSpec, freq));
    printf("sizeof_SDL_AudioDeviceID %zu\n", sizeof(SDL_AudioDeviceID));
    printf("sizeof_SDL_AudioFormat %zu\n", sizeof(SDL_AudioFormat));
    return 0;
}
