import LibretroPlayerLib
import PlayerControl

/// The filters' Metal code, compiled at launch, which spares the build the
/// Metal toolchain. A new filter is a case in `PictureFilter` and a function
/// here or in `TubeShaders`.
enum PictureShaders {
    static let cabinet = "cabinet_fragment"
    static let glow = "glow_fragment"
    static let part = "part_vertex"
    static func function(for filter: PictureFilter) -> String { "\(filter.rawValue)_fragment" }

    static let source = common + "\n" + TubeShaders.source

    private static let common = """
        #include <metal_stdlib>
        using namespace metal;

        struct Uniforms { float2 center; float2 extent; float2 outputSize; float lines; float stripe; };
        struct Vertex { float4 position [[position]]; float2 uv; };

        constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);

        vertex Vertex quad_vertex(uint id [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
            float2 corner = float2(id & 1, id >> 1);
            Vertex out;
            out.position = float4((u.center + (corner * 2 - 1) * u.extent) * float2(1, -1), 0, 1);
            out.uv = corner;
            return out;
        }

        struct Corner { float4 position; float2 uv; };

        // Something on the cabinet that is not flat in front of the camera.
        vertex Vertex part_vertex(uint id [[vertex_id]], constant Corner *corners [[buffer(0)]]) {
            return { corners[id].position, corners[id].uv };
        }

        // Pixels keep hard edges, blended only where one straddles two
        // screen pixels, so they look even at scales that are not whole
        // numbers.
        static float3 sharp(texture2d<float> image, float2 uv, float2 outputSize) {
            float2 size = float2(image.get_width(), image.get_height());
            float2 pixel = uv * size;
            float2 seam = floor(pixel + 0.5);
            float2 texel = seam + clamp((pixel - seam) * outputSize / size, -0.5, 0.5);
            return image.sample(linearSampler, texel / size).rgb;
        }

        static float brightness(float3 color) { return dot(color, float3(0.299, 0.587, 0.114)); }

        // Darkens the gaps between a television's lines. Bright lines swell
        // and leave less of a gap. Without the room to draw gaps evenly
        // there are none.
        static float3 scanlines(float3 color, float y, constant Uniforms &u, float strength) {
            float beam = 0.5 + 0.5 * cos(2 * M_PI_F * (y * u.lines - 0.5));
            float room = smoothstep(2.0, 3.0, u.outputSize.y / u.lines);
            float depth = strength * room * mix(1.0, 0.5, brightness(color));
            return color * (1 - depth * (1 - beam)) * (1 + 0.45 * depth);
        }

        // The red, green and blue stripes on the inside of a tube.
        static float3 mask(float3 color, float x, constant Uniforms &u) {
            uint stripe = uint(x / u.stripe) % 3;
            float3 tint = float3(0.82);
            tint[stripe] = 1.28;
            return color * tint;
        }

        static float3 tube(texture2d<float> image, float2 uv, float x, constant Uniforms &u) {
            // A beam cannot change as sharply as a pixel does, sideways.
            float3 color = mix(sharp(image, uv, u.outputSize), image.sample(linearSampler, uv).rgb, 0.6);
            color = pow(color, 2.2);
            color = mask(scanlines(color, uv.y, u, 0.75), x, u);
            return pow(saturate(color * 1.08), 1 / 2.2);
        }

        fragment float4 pixels_fragment(Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                        texture2d<float> image [[texture(0)]]) {
            return float4(sharp(image, in.uv, u.outputSize), 1);
        }

        fragment float4 smooth_fragment(Vertex in [[stage_in]], texture2d<float> image [[texture(0)]]) {
            return float4(image.sample(linearSampler, in.uv).rgb, 1);
        }

        fragment float4 scanlines_fragment(Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                           texture2d<float> image [[texture(0)]]) {
            return float4(saturate(scanlines(sharp(image, in.uv, u.outputSize), in.uv.y, u, 0.45)), 1);
        }

        fragment float4 crt_fragment(Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                     texture2d<float> image [[texture(0)]]) {
            return float4(tube(image, in.uv, in.position.x, u), 1);
        }

        fragment float4 curvedCRT_fragment(Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                           texture2d<float> image [[texture(0)]]) {
            float2 glass = in.uv * 2 - 1;
            glass *= 1 + glass.yx * glass.yx * float2(0.030, 0.042);
            float2 uv = glass * 0.5 + 0.5;
            // The edge of the tube, softened over a pixel or two.
            float2 inside = (1 - abs(glass)) * u.outputSize * 0.5;
            float edge = saturate(min(inside.x, inside.y) / 2);
            float vignette = 1 - 0.18 * dot(glass * glass, glass * glass) * 0.5;
            return float4(tube(image, uv, in.position.x, u) * vignette * edge, 1);
        }

        constexpr sampler shrinkingSampler(filter::linear, mip_filter::linear, address::clamp_to_edge);

        struct Cut { float width; float start; float blend; };

        // The middle as it is, then the sides from further out: what is
        // between them is left out, and the seam blended over.
        fragment float4 cabinet_fragment(Vertex in [[stage_in]], constant Cut &cut [[buffer(1)]],
                                         texture2d<float> image [[texture(0)]]) {
            float x = (in.uv.x - 0.5) * (1 - 2 * cut.width);
            float2 middle = float2(0.5 + x, in.uv.y);
            float2 side = float2(0.5 + x + (x < 0 ? -cut.width : cut.width), in.uv.y);
            // Both sides' gradients, which the jump between them would spoil.
            gradient2d slope = gradient2d(dfdx(middle), dfdy(middle));
            float share = smoothstep(cut.start, cut.start + cut.blend, abs(x));
            return mix(image.sample(shrinkingSampler, middle, slope), image.sample(shrinkingSampler, side, slope), share);
        }

        // Light from inside a lens with corners, added to it.
        fragment float4 glow_fragment(Vertex in [[stage_in]], constant float &strength [[buffer(0)]]) {
            float2 place = abs(in.uv * 2 - 1);
            float inside = 1 - smoothstep(0.62, 0.70, max(place.x, place.y));
            float light = 0.45 * inside + 0.30 * pow(saturate(1 - length(place)), 1.5);
            return float4(float3(1.0, 0.72, 0.30) * light * strength, 0);
        }

        // The gaps between a handheld screen's pixels.
        fragment float4 lcd_fragment(Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                     texture2d<float> image [[texture(0)]]) {
            float2 size = float2(image.get_width(), image.get_height());
            float2 scale = u.outputSize / size;
            float2 gap = abs(fract(in.uv * size) - 0.5) * 2;
            float2 line = smoothstep(0.72, 1.0, gap) * smoothstep(2.0, 4.0, scale);
            float3 color = sharp(image, in.uv, u.outputSize);
            return float4(color * (1 - 0.35 * max(line.x, line.y)), 1);
        }
        """
}
