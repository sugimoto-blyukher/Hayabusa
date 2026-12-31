# Vulkan FFI declarations

`generated_structs.rb` is generated from the Khronos Vulkan-Headers `v1.4.309` registry. The source registry is `registry/vk.xml` from <https://github.com/KhronosGroup/Vulkan-Headers/tree/v1.4.309>.

Pinned upstream reference (`v1.4.309`):

- Tag SHA: `691fa560c8a27d1255fa97e350a04cdca676e772`
- Commit SHA: `952f776f6573aafbb62ea717d871cd1d6816c387`
- `registry/vk.xml` SHA-256: `1adbeb17c00be04771aac41bbb33850ff83c3503b42dcb2a25a96b4fd79c7e07`

Set `VULKAN_HEADERS` to the root of that extracted release, then regenerate with:

```sh
ruby bindings/vulkan/generate_ffi.rb --input "$VULKAN_HEADERS/registry/vk.xml"
```

For Debian's packaged layout, `--input "$VULKAN_HEADERS/share/vulkan/registry/vk.xml"` selects the same upstream registry file.

The focused 64-bit layout check verifies all generated Vulkan 1.2 FFI struct layouts (`VkApplicationInfo`, `VkInstanceCreateInfo`, `VkExtensionProperties`, `VkPhysicalDeviceFeatures`, `VkPhysicalDeviceFeatures2`, `VkPhysicalDeviceVulkan12Features`, `VkDeviceQueueCreateInfo`, `VkDeviceCreateInfo`). When `VULKAN_HEADERS` is set, it compiles `tools/vulkan_abi_probe.c` (using `CC`, defaulting to `cc`) against the headers and cross-checks C `sizeof` / `offsetof` against the Ruby FFI layouts and opaque property-buffer offsets (`VkPhysicalDeviceProperties`, `VkQueueFamilyProperties`):

```sh
VULKAN_HEADERS=/usr ruby tools/check_vulkan_abi.rb
```

The runtime passes Vulkan results as signed 32-bit values. Surface handles use 64-bit integers on the supported x86-64 targets.
