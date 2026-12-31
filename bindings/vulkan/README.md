# Vulkan FFI declarations

`generated_structs.rb` is generated from the Khronos Vulkan-Headers `v1.4.309` registry. The source registry is `registry/vk.xml` from <https://github.com/KhronosGroup/Vulkan-Headers/tree/v1.4.309>.

Set `VULKAN_HEADERS` to the root of that extracted release, then regenerate with:

```sh
ruby bindings/vulkan/generate_ffi.rb --input "$VULKAN_HEADERS/registry/vk.xml"
```

For Debian's packaged layout, `--input "$VULKAN_HEADERS/share/vulkan/registry/vk.xml"` selects the same upstream registry file.

The focused 64-bit layout check compiles `tools/vulkan_abi_probe.c` against the same headers and compares the FFI create-info layouts and the opaque property-buffer fields used by the probe:

```sh
ruby tools/check_vulkan_abi.rb
```

The runtime passes Vulkan results as signed 32-bit values. Surface handles use 64-bit integers on the supported x86-64 targets.
