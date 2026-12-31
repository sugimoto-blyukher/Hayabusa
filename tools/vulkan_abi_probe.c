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
    printf("extension_properties %zu %zu %zu\n",
           sizeof(VkExtensionProperties),
           offsetof(VkExtensionProperties, extensionName),
           offsetof(VkExtensionProperties, specVersion));
    printf("physical_device_features %zu %zu %zu %zu %zu\n",
           sizeof(VkPhysicalDeviceFeatures),
           offsetof(VkPhysicalDeviceFeatures, robustBufferAccess),
           offsetof(VkPhysicalDeviceFeatures, geometryShader),
           offsetof(VkPhysicalDeviceFeatures, samplerAnisotropy),
           offsetof(VkPhysicalDeviceFeatures, inheritedQueries));
    printf("physical_device_features_2 %zu %zu %zu %zu\n",
           sizeof(VkPhysicalDeviceFeatures2),
           offsetof(VkPhysicalDeviceFeatures2, sType),
           offsetof(VkPhysicalDeviceFeatures2, pNext),
           offsetof(VkPhysicalDeviceFeatures2, features));
    printf("physical_device_vulkan_1_2_features %zu %zu %zu %zu %zu %zu %zu\n",
           sizeof(VkPhysicalDeviceVulkan12Features),
           offsetof(VkPhysicalDeviceVulkan12Features, sType),
           offsetof(VkPhysicalDeviceVulkan12Features, pNext),
           offsetof(VkPhysicalDeviceVulkan12Features, samplerMirrorClampToEdge),
           offsetof(VkPhysicalDeviceVulkan12Features, descriptorIndexing),
           offsetof(VkPhysicalDeviceVulkan12Features, timelineSemaphore),
           offsetof(VkPhysicalDeviceVulkan12Features, subgroupBroadcastDynamicId));
    printf("device_queue_create_info %zu %zu %zu %zu %zu %zu %zu\n",
           sizeof(VkDeviceQueueCreateInfo),
           offsetof(VkDeviceQueueCreateInfo, sType),
           offsetof(VkDeviceQueueCreateInfo, pNext),
           offsetof(VkDeviceQueueCreateInfo, flags),
           offsetof(VkDeviceQueueCreateInfo, queueFamilyIndex),
           offsetof(VkDeviceQueueCreateInfo, queueCount),
           offsetof(VkDeviceQueueCreateInfo, pQueuePriorities));
    printf("device_create_info %zu %zu %zu %zu %zu %zu %zu %zu %zu %zu %zu\n",
           sizeof(VkDeviceCreateInfo),
           offsetof(VkDeviceCreateInfo, sType),
           offsetof(VkDeviceCreateInfo, pNext),
           offsetof(VkDeviceCreateInfo, flags),
           offsetof(VkDeviceCreateInfo, queueCreateInfoCount),
           offsetof(VkDeviceCreateInfo, pQueueCreateInfos),
           offsetof(VkDeviceCreateInfo, enabledLayerCount),
           offsetof(VkDeviceCreateInfo, ppEnabledLayerNames),
           offsetof(VkDeviceCreateInfo, enabledExtensionCount),
           offsetof(VkDeviceCreateInfo, ppEnabledExtensionNames),
           offsetof(VkDeviceCreateInfo, pEnabledFeatures));
    printf("physical_device_properties %zu %zu %zu %zu %zu\n",
           sizeof(VkPhysicalDeviceProperties),
           offsetof(VkPhysicalDeviceProperties, apiVersion),
           offsetof(VkPhysicalDeviceProperties, deviceType),
           sizeof(((VkPhysicalDeviceProperties *)0)->deviceType),
           offsetof(VkPhysicalDeviceProperties, deviceName));
    printf("queue_family_properties %zu %zu %zu\n",
           sizeof(VkQueueFamilyProperties),
           offsetof(VkQueueFamilyProperties, queueFlags),
           offsetof(VkQueueFamilyProperties, queueCount));
    printf("surface_khr %zu\n", sizeof(VkSurfaceKHR));
    printf("VK_SUCCESS %d\n", (int)VK_SUCCESS);
    printf("VK_INCOMPLETE %d\n", (int)VK_INCOMPLETE);
    printf("VK_ERROR_LAYER_NOT_PRESENT %d\n", (int)VK_ERROR_LAYER_NOT_PRESENT);
    printf("VK_STRUCTURE_TYPE_APPLICATION_INFO %d\n", (int)VK_STRUCTURE_TYPE_APPLICATION_INFO);
    printf("VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO %d\n", (int)VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO);
    printf("VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO %d\n", (int)VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO);
    printf("VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO %d\n", (int)VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO);
    printf("VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2 %d\n", (int)VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2);
    printf("VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES %d\n", (int)VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES);
    printf("VK_QUEUE_GRAPHICS_BIT %d\n", (int)VK_QUEUE_GRAPHICS_BIT);
    printf("VK_MAX_PHYSICAL_DEVICE_NAME_SIZE %d\n", (int)VK_MAX_PHYSICAL_DEVICE_NAME_SIZE);
    printf("VK_PHYSICAL_DEVICE_TYPE_OTHER %d\n", (int)VK_PHYSICAL_DEVICE_TYPE_OTHER);
    printf("VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU %d\n", (int)VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU);
    printf("VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU %d\n", (int)VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU);
    printf("VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU %d\n", (int)VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU);
    printf("VK_PHYSICAL_DEVICE_TYPE_CPU %d\n", (int)VK_PHYSICAL_DEVICE_TYPE_CPU);
    return 0;
}
