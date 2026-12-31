#include <stddef.h>
#include <stdio.h>
#include <vulkan/vulkan.h>

int main(void) {
    printf("application_info %zu %zu %zu %zu %zu %zu %zu %zu\n",
           sizeof(VkApplicationInfo),
           offsetof(VkApplicationInfo, sType),
           offsetof(VkApplicationInfo, pNext),
           offsetof(VkApplicationInfo, pApplicationName),
           offsetof(VkApplicationInfo, applicationVersion),
           offsetof(VkApplicationInfo, pEngineName),
           offsetof(VkApplicationInfo, engineVersion),
           offsetof(VkApplicationInfo, apiVersion));
    printf("instance_create_info %zu %zu %zu %zu %zu %zu %zu %zu %zu\n",
           sizeof(VkInstanceCreateInfo),
           offsetof(VkInstanceCreateInfo, sType),
           offsetof(VkInstanceCreateInfo, pNext),
           offsetof(VkInstanceCreateInfo, flags),
           offsetof(VkInstanceCreateInfo, pApplicationInfo),
           offsetof(VkInstanceCreateInfo, enabledLayerCount),
           offsetof(VkInstanceCreateInfo, ppEnabledLayerNames),
           offsetof(VkInstanceCreateInfo, enabledExtensionCount),
           offsetof(VkInstanceCreateInfo, ppEnabledExtensionNames));
    printf("physical_device_properties %zu %zu %zu\n",
           sizeof(VkPhysicalDeviceProperties),
           offsetof(VkPhysicalDeviceProperties, apiVersion),
           offsetof(VkPhysicalDeviceProperties, deviceName));
    printf("queue_family_properties %zu %zu %zu\n",
           sizeof(VkQueueFamilyProperties),
           offsetof(VkQueueFamilyProperties, queueFlags),
           offsetof(VkQueueFamilyProperties, queueCount));
    return 0;
}
