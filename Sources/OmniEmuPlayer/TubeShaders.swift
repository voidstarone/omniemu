/// Metal code for the filters modelled on well-known CRT shaders. It follows
/// `PictureShaders.common`, whose types and samplers it uses.
///
/// `lottes` is ported from Timothy Lottes' public domain shader and `hyllian`
/// from Hyllian's crt-hyllian-fast (see Hyllian-LICENSE.txt). The other two
/// were written for OmniEmu. Shaders under the GPL, such as crt-royale,
/// crt-guest-advanced and crt-geom, must not be copied here.
enum TubeShaders {
    static let source = """
        // Room on the screen to draw gaps between the lines evenly.
        static float roomForLines(constant Uniforms &u) {
            return smoothstep(2.0, 3.0, u.outputSize.y / u.lines);
        }

        // Pixels across and television lines down. More pixels than the
        // screen shows would only flicker.
        static float2 rasterSize(texture2d<float> image, constant Uniforms &u) {
            return float2(min(float(image.get_width()), u.outputSize.x), u.lines);
        }

        // The mask's own pixels, larger on a dense screen.
        static float2 maskPixel(float2 position, constant Uniforms &u) { return floor(position / u.stripe); }

        // A polynomial close to the sRGB curve. The filters below read dozens
        // of pixels for each one they draw, too many for `pow`.
        static float3 linearFromSRGB(float3 c) {
            return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
        }

        // ---- CRT Lottes ----
        // PUBLIC DOMAIN CRT STYLED SCAN-LINE SHADER by Timothy Lottes, with
        // its usual settings but flat glass.

        static float3 sRGBFromLinear(float3 c) {
            return select(1.055 * pow(c, 0.41666) - 0.055, c * 12.92, c < 0.0031308);
        }

        fragment float4 lottes_fragment(Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                        texture2d<float> image [[texture(0)]]) {
            float2 size = rasterSize(image, u);
            float2 pixel = in.uv * size;
            float2 cell = floor(pixel);
            float2 away = 0.5 - (pixel - cell);
            // The beam and its bloom are Gaussians over the same pixels.
            float2 across[7];
            float2 total = 0;
            for (int i = 0; i < 7; i++) {
                float distance = away.x + i - 3;
                across[i] = exp2(float2(-3.0, -1.5) * distance * distance);
                total += across[i];
            }
            float3 beam = 0, bloom = 0;
            float beams = 0;
            for (int line = -2; line <= 2; line++) {
                float3 sharpLine = 0, softLine = 0;
                for (int i = 0; i < 7; i++) {
                    float2 place = (cell + float2(i - 3, line) + 0.5) / size;
                    float3 color = linearFromSRGB(image.sample(linearSampler, place).rgb);
                    sharpLine += across[i].x * color;
                    softLine += across[i].y * color;
                }
                float distance = away.y + line;
                float2 down = exp2(float2(-8.0, -2.0) * distance * distance);
                beam += down.x * sharpLine / total.x;
                bloom += down.y * softLine / total.y;
                beams += down.x;
            }
            float3 color = beam / mix(beams, 1.0, roomForLines(u)) + 0.15 * bloom;

            // Stretched VGA shadow mask.
            float2 dot = maskPixel(in.position.xy, u);
            float3 mask = 0.5;
            mask[uint(dot.x + dot.y * 3) % 6 / 2] = 1.5;
            return float4(saturate(sRGBFromLinear(color * mask)), 1);
        }

        // ---- CRT Hyllian ----
        // Copyright (C) 2011-2015 Hyllian - sergiogdb@gmail.com
        // MIT License, see Hyllian-LICENSE.txt. With cgwg's magenta and green
        // dot mask; ported to GLSL by DariusG and hunterk.

        fragment float4 hyllian_fragment(Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                         texture2d<float> image [[texture(0)]]) {
            float2 size = rasterSize(image, u);
            float2 pixel = in.uv * size - float2(0.5, 0);
            float2 cell = floor(pixel), part = pixel - cell;
            float4 lobes = float4(part.x * part.x * part.x, part.x * part.x, part.x, 1);
            // Catmull-Rom sideways.
            float4 weights = float4(
                dot(float4(-0.5, 1.0, -0.5, 0.0), lobes), dot(float4(1.5, -2.5, 0.0, 1.0), lobes),
                dot(float4(-1.5, 2.0, 0.5, 0.0), lobes), dot(float4(0.5, -0.5, 0.0, 0.0), lobes)
            );
            float3 color = 0;
            for (int i = 0; i < 4; i++) {
                color += weights[i] * image.sample(linearSampler, (cell + float2(i - 1, 0) + 0.5) / size).rgb;
            }
            color = pow(max(color, 0), 2.4);
            float reach = saturate(1.5 - 0.72 - abs(part.y - 0.5));
            color *= mix(1.0, reach * reach * (3.0 + 1.5 - 2.0 * reach), roomForLines(u));
            bool isGreen = uint(maskPixel(in.position.xy, u).x) % 2 == 1;
            color *= isGreen ? float3(0.5, 1, 0.5) : float3(1, 0.5, 1);
            return float4(saturate(pow(color, 1 / 2.2)), 1);
        }

        // ---- OmniEmu's own tubes ----

        // What the beams paint, in linear light: they are as wide as they are
        // bright, separately for each colour. `blur` is in pixels.
        static float3 beams(texture2d<float> image, float2 uv, constant Uniforms &u, float blur, float thin, float thick) {
            float2 size = rasterSize(image, u);
            float2 pixel = uv * size - 0.5;
            float2 cell = floor(pixel), part = pixel - cell;
            float4 across = (float4(-1, 0, 1, 2) - part.x) / blur;
            across = exp(-0.5 * across * across);
            across /= dot(across, 1);
            float3 painted = 0, weights = 0;
            for (int line = -1; line <= 2; line++) {
                float3 color = 0;
                for (int i = 0; i < 4; i++) {
                    color += across[i] * linearFromSRGB(image.sample(linearSampler, (cell + float2(i - 1, line) + 0.5) / size).rgb);
                }
                float3 width = mix(float3(thin), float3(thick), sqrt(color));
                float3 away = (line - part.y) / width;
                float3 weight = exp(-0.5 * away * away);
                painted += color * weight;
                weights += weight;
            }
            return mix(painted / max(weights, 1e-4), painted, roomForLines(u));
        }

        // Light scattered in the glass around bright places. Measured in
        // television lines, so it is as wide at any resolution.
        static float3 halation(texture2d<float> image, float2 uv, constant Uniforms &u) {
            float2 step = 2.0 / (float2(u.outputSize.x / u.outputSize.y, 1) * u.lines);
            float3 sum = 0;
            for (int y = -1; y <= 1; y++) {
                for (int x = -1; x <= 1; x++) {
                    float weight = (x == 0 ? 0.5 : 0.25) * (y == 0 ? 0.5 : 0.25);
                    sum += weight * linearFromSRGB(image.sample(linearSampler, uv + float2(x, y) * step).rgb);
                }
            }
            return sum;
        }

        // A studio monitor: thin crisp lines behind unbroken vertical
        // stripes.
        fragment float4 apertureGrille_fragment(Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                                texture2d<float> image [[texture(0)]]) {
            float3 color = beams(image, in.uv, u, 0.42, 0.20, 0.32);
            color = 1.4 * color + 0.04 * halation(image, in.uv, u);
            float3 mask = 0.55;
            mask[uint(maskPixel(in.position.xy, u).x) % 3] = 1.9;
            return float4(pow(saturate(color * mask), 1 / 2.2), 1);
        }

        // A living room television: soft thick lines that glow, behind slots
        // staggered like bricks.
        fragment float4 slotMask_fragment(Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                          texture2d<float> image [[texture(0)]]) {
            float3 color = beams(image, in.uv, u, 0.62, 0.26, 0.38);
            color = 1.2 * color + 0.16 * halation(image, in.uv, u);
            uint2 dot = uint2(maskPixel(in.position.xy, u));
            float3 mask = 0.6;
            mask[dot.x % 3] = 1.8;
            bool isBridge = (dot.y + (dot.x / 3 % 2) * 2) % 4 == 0;
            color *= mask * (isBridge ? 0.65 : 1.1);
            return float4(pow(saturate(color), 1 / 2.2), 1);
        }
        """
}
