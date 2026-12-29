import CLibretro
import IOSurface

/// Lets a core draw with the GPU: gives it an OpenGL context and an
/// offscreen framebuffer, and hands each finished picture on as an
/// IOSurface, which Metal shows without copying it through memory.
final class HardwareRenderer {
    private let target: OpaquePointer
    private let core: retro_hw_render_callback
    /// The screen may still read the surfaces shown last.
    private var surfaces: [IOSurfaceRef?] = Array(repeating: nil, count: 4)
    private var next = 0

    /// Nil when the core asks for a graphics API other than desktop
    /// OpenGL's core profile, the only one macOS has.
    init?(request: retro_hw_render_callback) {
        guard request.context_type == RETRO_HW_CONTEXT_OPENGL_CORE,
              let target = omniemu_gl_create(request.version_major, request.version_minor) else { return nil }
        self.target = target
        core = request
    }

    deinit { omniemu_gl_destroy(target) }

    var framebuffer: UInt { omniemu_gl_framebuffer(target) }

    func makeCurrent() { omniemu_gl_make_current(target) }

    /// Room for the largest picture the core announced.
    func resize(for geometry: retro_game_geometry) -> Bool {
        makeCurrent()
        return omniemu_gl_resize(
            target,
            Int32(max(geometry.max_width, geometry.base_width)),
            Int32(max(geometry.max_height, geometry.base_height))
        )
    }

    /// Tells the core its context is ready.
    func contextReady() {
        makeCurrent()
        core.context_reset?()
    }

    /// The picture the core just drew.
    func finishFrame(width: Int, height: Int) -> IOSurfaceRef? {
        guard width > 0, height > 0 else { return nil }
        next = (next + 1) % surfaces.count
        if surfaces[next].map({ IOSurfaceGetWidth($0) != width || IOSurfaceGetHeight($0) != height }) ?? true {
            surfaces[next] = IOSurfaceCreate([
                kIOSurfaceWidth: width,
                kIOSurfaceHeight: height,
                kIOSurfaceBytesPerElement: 4,
                kIOSurfacePixelFormat: 0x4247_5241, // "BGRA"
            ] as CFDictionary)
        }
        guard let surface = surfaces[next],
              omniemu_gl_copy(target, surface, core.bottom_left_origin) else { return nil }
        return surface
    }
}
