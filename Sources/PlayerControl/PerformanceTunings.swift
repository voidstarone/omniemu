/// The cores with presets. Save states load whichever preset they were made
/// with; keep it so when changing one.
extension PerformanceTuning {
    /// Our build draws with GLideN64, on the GPU; libretro's, on Intel Macs, with
    /// Angrylion. Each core passes over the other's options. In Angrylion there
    /// is less to work out without the console's own smoothing; keeping its
    /// threads in step takes much more, and is more exact.
    public static let mupen64PlusNext = PerformanceTuning(
        "mupen64plus-next", effect: .atNextStart,
        balanced: [
            "mupen64plus-43screensize": "1280x960",
            "mupen64plus-angrylion-vioverlay": "Filtered",
            "mupen64plus-angrylion-sync": "Low",
        ],
        performance: ["mupen64plus-43screensize": "640x480", "mupen64plus-angrylion-vioverlay": "Unfiltered"],
        quality: ["mupen64plus-43screensize": "1920x1440", "mupen64plus-angrylion-sync": "High"]
    )
    public static let beetlePSX = PerformanceTuning(
        "beetle-psx", effect: .atOnce,
        balanced: [
            "beetle_psx_hw_internal_resolution": "1x(native)",
            "beetle_psx_hw_dither_mode": "1x(native)",
            "beetle_psx_hw_pgxp_mode": "disabled",
            "beetle_psx_hw_pgxp_texture": "disabled",
            "beetle_psx_hw_cpu_dynarec": "disabled",
        ],
        performance: ["beetle_psx_hw_cpu_dynarec": "execute"],
        // PGXP keeps corners from wobbling, which a sharper picture shows more.
        quality: [
            "beetle_psx_hw_internal_resolution": "4x",
            "beetle_psx_hw_dither_mode": "internal resolution",
            "beetle_psx_hw_pgxp_mode": "memory only",
            "beetle_psx_hw_pgxp_texture": "enabled",
        ]
    )
    public static let beetleSaturn = PerformanceTuning(
        "beetle-saturn", effect: .atNextStart,
        balanced: ["beetle_saturn_sh2_interleave": "exact", "beetle_saturn_mesh_transparency": "disabled"],
        performance: ["beetle_saturn_sh2_interleave": "8"],
        quality: ["beetle_saturn_mesh_transparency": "enabled"]
    )
    public static let flycast = PerformanceTuning(
        "flycast", effect: .atOnce,
        balanced: [
            "reicast_internal_resolution": "640x480",
            "reicast_anisotropic_filtering": "4",
            "reicast_alpha_sorting": "per-triangle (normal)",
        ],
        performance: ["reicast_anisotropic_filtering": "off", "reicast_alpha_sorting": "per-strip (fast, least accurate)"],
        quality: ["reicast_internal_resolution": "1920x1440", "reicast_anisotropic_filtering": "16"]
    )
    /// Nothing is faster than the usual, which is the console's own resolution.
    public static let ppsspp = PerformanceTuning(
        "ppsspp", effect: .atOnce,
        balanced: ["ppsspp_internal_resolution": "480x272"],
        quality: ["ppsspp_internal_resolution": "1920x1088"]
    )
    /// Blending stays as it is: the core warns that less breaks effects.
    public static let pcee2 = PerformanceTuning(
        "pcee2", effect: .atOnce,
        balanced: [
            "pcsx2_upscale_multiplier": "3",
            "pcsx2_anisotropic_filtering": "0",
            "pcsx2_blending_accuracy": "basic",
        ],
        performance: ["pcsx2_upscale_multiplier": "1"],
        quality: ["pcsx2_upscale_multiplier": "4", "pcsx2_anisotropic_filtering": "16", "pcsx2_blending_accuracy": "high"]
    )
    /// The core takes a new resolution while a game runs, but goes on drawing
    /// in the old one.
    public static let dolphin = PerformanceTuning(
        "dolphin", effect: .atNextStart,
        balanced: ["dolphin_efb_scale": "3", "dolphin_max_anisotropy": "0"],
        performance: ["dolphin_efb_scale": "1"],
        // 4 stands for 16 times.
        quality: ["dolphin_efb_scale": "6", "dolphin_max_anisotropy": "4"]
    )

    public static let rpcs3 = PerformanceTuning(
        "rpcs3", effect: .atOnce,
        // In percent of the game's own.
        balanced: ["rpcs3_resolution_scale": "100", "rpcs3_anisotropic_filter": "auto"],
        performance: ["rpcs3_resolution_scale": "66"],
        quality: ["rpcs3_resolution_scale": "200", "rpcs3_anisotropic_filter": "16"]
    )
    /// Nothing is faster than the console's own resolution.
    public static let xemu = PerformanceTuning(
        "xemu", effect: .atNextStart,
        balanced: ["xemu_surface_scale": "1"],
        quality: ["xemu_surface_scale": "2"]
    )

    /// Nothing is faster than the console's own resolution.
    public static let macXenos = PerformanceTuning(
        "macxenos", effect: .atNextStart,
        balanced: ["macxenos_resolution_scale": "1x"],
        quality: ["macxenos_resolution_scale": "2x"]
    )

    /// Nothing is faster than the arcade board's own resolution.
    public static let xemuChihiro = PerformanceTuning(
        "xemu-chihiro", effect: .atNextStart,
        balanced: ["xemu_surface_scale": "1"],
        quality: ["xemu_surface_scale": "2"]
    )

    /// Games draw at the size they were made for, so there is no sharper
    /// resolution to choose, and nothing is faster than the usual.
    public static let shadPS4 = PerformanceTuning(
        "shadps4", effect: .atNextStart,
        balanced: ["shadps4_readbacks": "disabled", "shadps4_upscaling": "disabled"],
        quality: ["shadps4_readbacks": "relaxed", "shadps4_upscaling": "enabled"]
    )

    /// Nothing is faster than drawing in software, which is also what looks
    /// most like the console. States load in either renderer.
    public static let melonDS = PerformanceTuning(
        "melonds-ds", effect: .atNextStart,
        balanced: ["melonds_render_mode": "software", "melonds_opengl_resolution": "1"],
        quality: ["melonds_render_mode": "opengl", "melonds_opengl_resolution": "4"]
    )

    public static let all = [mupen64PlusNext, beetlePSX, beetleSaturn, flycast, ppsspp, pcee2, dolphin, rpcs3, xemu, xemuChihiro, shadPS4, macXenos, melonDS]
}
