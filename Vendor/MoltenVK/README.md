# MoltenVK

Vulkan on top of Metal, which the RPCS3 core draws with. macOS has no Vulkan
of its own, and the core expects the app that opens it to bring one.

`libMoltenVKDriver.dylib` is the arm64 part of `libMoltenVK.dylib` from the
official 1.4.2 release (https://github.com/KhronosGroup/MoltenVK/releases),
unchanged but for its install name. `Sources/MoltenVKShim` stands in front of
it under the names the core looks for.

To update it:

    lipo -thin arm64 libMoltenVK.dylib -output libMoltenVKDriver.dylib
    install_name_tool -id @rpath/libMoltenVKDriver.dylib libMoltenVKDriver.dylib
    codesign -f -s - libMoltenVKDriver.dylib
