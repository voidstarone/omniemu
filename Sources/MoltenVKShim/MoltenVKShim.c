// MoltenVK as the RPCS3 core needs it: everything comes from the real
// library, re-exported, except vkCreateInstance.
//
// The core asks for VK_KHR_portability_enumeration, which belongs to the
// Vulkan loader. There is no loader here, and MoltenVK by itself refuses to
// start when asked for an extension it does not know.

#include <dlfcn.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// From vulkan_core.h; Vulkan never changes the layout of its structures.
typedef struct {
    int32_t type;
    const void *next;
    uint32_t flags;
    const void *applicationInfo;
    uint32_t layerCount;
    const char *const *layerNames;
    uint32_t extensionCount;
    const char *const *extensionNames;
} InstanceCreateInfo;

typedef int32_t (*CreateInstance)(const InstanceCreateInfo *, const void *allocator, void **instance);

enum {
    enumeratePortabilityFlag = 1,
    errorOutOfHostMemory = -1,
    errorInitializationFailed = -3,
};

static const char *const portabilityEnumeration = "VK_KHR_portability_enumeration";

static CreateInstance driverCreateInstance(void) {
    // Loaded already, as this library depends on it.
    void *driver = dlopen("@rpath/libMoltenVKDriver.dylib", RTLD_NOW | RTLD_NOLOAD);
    return driver ? (CreateInstance)dlsym(driver, "vkCreateInstance") : NULL;
}

__attribute__((visibility("default")))
int32_t vkCreateInstance(const InstanceCreateInfo *info, const void *allocator, void **instance) {
    CreateInstance create = driverCreateInstance();
    if (!create) return errorInitializationFailed;

    const char **names = calloc((size_t)info->extensionCount + 1, sizeof *names);
    if (!names) return errorOutOfHostMemory;
    uint32_t count = 0;
    for (uint32_t index = 0; index < info->extensionCount; index++) {
        if (strcmp(info->extensionNames[index], portabilityEnumeration) != 0) {
            names[count++] = info->extensionNames[index];
        }
    }

    InstanceCreateInfo supported = *info;
    supported.flags &= ~(uint32_t)enumeratePortabilityFlag;
    supported.extensionCount = count;
    supported.extensionNames = names;
    int32_t result = create(&supported, allocator, instance);
    free(names);
    return result;
}
