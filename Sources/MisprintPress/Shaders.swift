/// The GPU's half of the press. It's a string, because compiling a Metal file ahead of time takes Xcode,
/// and because a string can't go missing from the finished app. `Job` and `Plate` mirror Job.swift.
let shaders = """
#include <metal_stdlib>
using namespace metal;

struct Plate {
    float4 ink;         // linear colour, hiding
    float2 offset;
    float2 shift;       // moves the pattern without moving the picture
    float angle;
    float strength;
    float2 unused;
};

struct Job {
    float4 paper;       // linear colour, grain
    float2 artOrigin, artSize, photoOrigin, photoSize;
    float clouds;
    float dotSize;      // of one speck, dot or square; the long side of the paper is 1
    float pixel;        // size of one pixel in the same unit
    float seed;
    uint count, pattern, hasBorder;
    uint words;         // 0 for none, 1 for a line, 2 for a card
    float4 place;       // of the words: left, top, width, height
    float4 first;       // colour, corners of the card
    float4 second;      // colour
    Plate plates[4];
};

// MARK: Splitting a photo into inks. The same steps as Separation.swift, which explains them.

constant float3 weight = float3(0.26, 0.62, 0.12);

static float3 toLinear(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }

/// Solves a symmetric system without pivoting, which is safe because the diagonal is damped.
static float4 solve(float4x4 m, float4 b) {
    for (int k = 0; k < 3; k++)
        for (int r = k + 1; r < 4; r++) {
            float f = m[k][r] / m[k][k];
            for (int c = k; c < 4; c++) m[c][r] -= f * m[c][k];
            b[r] -= f * b[k];
        }
    for (int r = 3; r >= 0; r--) {
        for (int c = r + 1; c < 4; c++) b[r] -= m[c][r] * b[c];
        b[r] /= m[r][r];
    }
    return b;
}

static float4 leastSquares(thread const float3 *steps, float3 target, int count) {
    float4x4 m(1.0);
    float4 goal(0);
    float sum = 0;
    for (int r = 0; r < count; r++) {
        goal[r] = dot(weight * steps[r], target);
        for (int c = 0; c < count; c++) m[c][r] = dot(weight * steps[r], steps[c]);
        sum += m[r][r];
    }
    for (int i = 0; i < count; i++) m[i][i] += max(sum * 1e-3, 1e-6);
    return solve(m, goal);
}

/// Leaves the photo as it is. Where it's see-through, the colour has to be light before alpha counts, or soft edges get too dark.
kernel void keep(texture2d<float, access::read> photo [[texture(0)]], texture2d<float, access::write> copy [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
    if (at.x >= photo.get_width() || at.y >= photo.get_height()) return;
    float4 stored = photo.read(at);
    copy.write(stored.a > 0 ? float4(toLinear(min(stored.rgb / stored.a, 1.0)) * stored.a, stored.a) : 0, at);
}

kernel void split(texture2d<float, access::read> photo [[texture(0)]], texture2d<float, access::write> amountsOut [[texture(1)]],
                  constant Job &job [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    if (at.x >= photo.get_width() || at.y >= photo.get_height()) return;
    float4 stored = photo.read(at);
    float3 paper = job.paper.rgb;
    // Where the photo is see-through, the paper shows.
    float3 target = stored.a > 0 ? mix(paper, toLinear(min(stored.rgb / stored.a, 1.0)), stored.a) : paper;
    int count = int(job.count);

    float3 colors[4], steps[4], layers[4], passed[4];
    float hiding[4];
    for (int i = 0; i < count; i++) {
        colors[i] = min(job.plates[i].ink.rgb, 1 - 0.0035);
        hiding[i] = job.plates[i].ink.a;
        steps[i] = mix(paper * colors[i], colors[i], hiding[i]) - paper;
    }
    float4 amounts = saturate(leastSquares(steps, target - paper, count));
    for (int pass = 0; pass < 4; pass++) {
        float3 result = paper;
        for (int i = 0; i < count; i++) {
            layers[i] = mix(result * colors[i], colors[i], hiding[i]) - result;
            passed[i] = 1 - amounts[i] * (1 - (1 - hiding[i]) * colors[i]);
            result += amounts[i] * layers[i];
        }
        float3 scale = 1 / max(result, 0.004), above = scale;
        for (int i = count - 1; i >= 0; i--) {
            steps[i] = layers[i] * above;
            above *= passed[i];
        }
        amounts = saturate(amounts + clamp(leastSquares(steps, (target - result) * scale, count), -0.6, 0.6));
    }
    for (int i = count; i < 4; i++) amounts[i] = 0;
    amountsOut.write(amounts, at);
}

// MARK: Printing

struct Corner { float4 position [[position]]; };

vertex Corner sheet(uint id [[vertex_id]]) {
    return { float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1) };
}

static float hash(float2 p) {
    p = fract(p * float2(127.1, 311.7));
    p += dot(p, p + 34.56);
    return fract(p.x * p.y);
}

static float clouds(float2 p) {
    float2 i = floor(p), f = p - i;
    f = f * f * (3 - 2 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
}

static float2 turned(float2 p, float angle) {
    float s = sin(angle), c = cos(angle);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

/// The order in which the squares of an 8 by 8 block turn dark.
static float order(int2 cell) {
    int2 c = cell & 7;
    int value = 0;
    for (int k = 0; k < 3; k++) {
        int x = (c.x >> k) & 1, y = (c.y >> k) & 1;
        value = value * 4 + (((x ^ y) << 1) | y);
    }
    return (float(value) + 0.5) / 64;
}

struct Print {
    texture2d<float> amounts;
    texture2d<float> specks;
    constant float *levels;     // the speck height that leaves a given share of the paper covered
    constant Job &job;
};

constexpr sampler smoothly(filter::linear, mip_filter::linear, address::mirrored_repeat);
constexpr sampler tiled(filter::linear, address::repeat);

/// How much of ink i belongs at p, averaged over an area of the given size.
static float amount(thread const Print &print, int i, float2 p, float area, float unevenness) {
    constant Job &job = print.job;
    float2 share = (p - job.artOrigin) / job.artSize;
    if (job.hasBorder != 0 && (any(share < 0) || any(share > 1))) return 0;
    float texels = float(print.amounts.get_width()) * job.photoSize.x / job.artSize.x;
    float value = print.amounts.sample(smoothly, job.photoOrigin + share * job.photoSize, level(log2(max(area * texels, 1.0))))[i];
    // A drum never inks quite evenly.
    float uneven = clouds(p * 90 + float(i) * 17.3 + job.seed * 5) * 0.6 + clouds(p * 23 + float(i) * 7.1 + job.seed * 3) * 0.4;
    return saturate(value * (1 + (uneven - 0.5) * unevenness));
}

static float grain(thread const Print &print, int i, float2 p) {
    constant Job &job = print.job;
    float2 q = turned(p, job.plates[i].angle) / job.dotSize + job.plates[i].shift;
    float d = amount(print, i, p, max(job.dotSize * 0.7, job.pixel), 0.24);
    // Smooth hills between the 64 by 64 heights, so specks get round outlines and not square ones.
    float2 cell = floor(q - 0.5), f = q - 0.5 - cell;
    f = f * f * (3 - 2 * f);
    float height = print.specks.sample(tiled, (cell + 0.5 + f) / 64).r;
    float at = d * 255;
    int low = min(int(at), 254);
    float line = mix(print.levels[low], print.levels[low + 1], at - float(low));
    float soft = max(fwidth(height) * 0.6, 1e-4);
    float covered = d < 0.004 ? 0 : d > 0.996 ? 1 : smoothstep(-soft, soft, line - height);
    return mix(covered, d, smoothstep(0.7, 1.6, job.pixel / job.dotSize));
}

static float dots(thread const Print &print, int i, float2 p) {
    constant Job &job = print.job;
    float d = amount(print, i, p, max(job.dotSize * 0.2, job.pixel), 0.24);
    if (d < 0.004) return 0;
    float2 q = turned(p, job.plates[i].angle) / job.dotSize + job.plates[i].shift;
    float soft = 0.75 * job.pixel / job.dotSize;
    float dark = sqrt(d / M_PI_F), light = sqrt((1 - d) / M_PI_F);
    float dot = 1 - smoothstep(dark - soft, dark + soft, length(fract(q) - 0.5));
    // Past the middle the dots melt together, and what's left are round holes.
    float hole = smoothstep(light - soft, light + soft, length(fract(q + 0.5) - 0.5));
    float covered = mix(dot, hole, smoothstep(0.42, 0.62, d));
    return mix(covered, d, smoothstep(0.35, 0.8, job.pixel / job.dotSize));
}

static float dither(thread const Print &print, int i, float2 p) {
    constant Job &job = print.job;
    float2 q = p / job.dotSize - 0.5, cell = floor(q);
    // Blends neighbours only within one pixel of an edge, so squares stay sharp but never uneven.
    float2 f = saturate((q - cell - 0.5) * job.dotSize / job.pixel + 0.5);
    float value[4];
    for (int k = 0; k < 4; k++) {
        float2 square = cell + float2(k & 1, k >> 1);
        // Squares show every flaw, so the ink is even here, and nearly solid becomes solid.
        float d = amount(print, i, (square + 0.5) * job.dotSize, max(job.dotSize, job.pixel), 0);
        value[k] = d < 0.03 ? 0 : d > 0.97 ? 1 : step(order(int2(square + job.plates[i].shift)), d);
    }
    float covered = mix(mix(value[0], value[1], f.x), mix(value[2], value[3], f.x), f.y);
    return mix(covered, amount(print, i, p, job.pixel, 0), smoothstep(0.7, 1.6, job.pixel / job.dotSize));
}

/// The photo as it is. Alpha says where there is one.
static float4 plain(thread const Print &print, float2 p, float area) {
    constant Job &job = print.job;
    float2 share = (p - job.artOrigin) / job.artSize;
    if (job.hasBorder != 0 && (any(share < 0) || any(share > 1))) return 0;
    float texels = float(print.amounts.get_width()) * job.photoSize.x / job.artSize.x;
    // A little sharper than the smaller versions alone would be.
    float4 stored = print.amounts.sample(smoothly, job.photoOrigin + share * job.photoSize, level(max(log2(max(area * texels, 1.0)) - 0.4, 0.0)));
    return stored.a > 0 ? float4(min(stored.rgb / stored.a, 1.0), stored.a) : 0;
}

/// What's behind a card, as through frosted glass. It's never so bright that the words on it can't be read.
static float3 frosted(thread const Print &print, float2 p) {
    constant Job &job = print.job;
    float reach = max(job.first.a * 1.6, job.pixel);
    float3 sum = 0;
    for (int tap = 0; tap < 12; tap++) {
        float angle = float(tap) * 2.39996;
        float2 q = p + reach * sqrt((float(tap) + 0.5) / 12) * float2(cos(angle), sin(angle));
        float3 color = job.paper.rgb;
        if (job.pattern == 3) {
            float4 photo = plain(print, q, reach);
            color = mix(color, photo.rgb, photo.a);
        } else {
            for (int i = 0; i < int(job.count); i++) {
                constant Plate &plate = job.plates[i];
                color = mix(color, mix(color * plate.ink.rgb, plate.ink.rgb, plate.ink.a), amount(print, i, q - plate.offset, reach, 0) * plate.strength);
            }
        }
        sum += color;
    }
    // Lifted a little, so there's a card on black, too.
    float3 color = sum / 12 * 0.62 + 0.014;
    return color * min(1.0, 0.10 / dot(color, float3(0.2126, 0.7152, 0.0722)));
}

fragment float4 press(Corner in [[stage_in]], constant Job &job [[buffer(0)]], constant float *levels [[buffer(1)]],
                      texture2d<float> amounts [[texture(0)]], texture2d<float> specks [[texture(1)]], texture2d<float> words [[texture(2)]]) {
    Print print = { amounts, specks, levels, job };
    float2 p = in.position.xy * job.pixel;
    // Fibres are finer than a pixel in a small picture, and there they'd only be noise.
    float fibres = (clouds(p * 1100) - 0.5) * job.paper.a * saturate(1.6 - job.pixel * 1100);
    float3 color = job.paper.rgb * (1 + fibres + (clouds(p * 21) - 0.5) * job.clouds);
    if (job.pattern == 3) {
        float4 photo = plain(print, p, job.pixel);
        color = mix(color, photo.rgb, photo.a);
    }
    for (int i = 0; i < int(job.count) && job.pattern != 3; i++) {
        constant Plate &plate = job.plates[i];
        float2 q = p - plate.offset;
        float covered = job.pattern == 0 ? grain(print, i, q) : job.pattern == 1 ? dots(print, i, q) : dither(print, i, q);
        color = mix(color, mix(color * plate.ink.rgb, plate.ink.rgb, plate.ink.a), covered * plate.strength);
    }
    float2 at = p - job.place.xy, size = job.place.zw;
    if (job.words != 0 && all(at >= 0) && all(at < size)) {
        if (job.words == 2) {
            float corner = job.first.a;
            float2 d = abs(at - size / 2) - size / 2 + corner;
            float outside = length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - corner;
            color = mix(color, frosted(print, p), saturate(0.5 - outside / job.pixel));
        }
        float2 covered = words.sample(smoothly, at / size, level(0)).rg;
        color = mix(mix(color, job.first.rgb, covered.r), job.second.rgb, covered.g);
    }
    return float4(color, 1);
}
"""
