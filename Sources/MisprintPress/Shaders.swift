/// The GPU's half of the press. It's a string, because compiling a Metal file ahead of time takes Xcode,
/// and because a string can't go missing from the finished app. `Job` and `Plate` mirror Job.swift.
let shaders = """
#include <metal_stdlib>
using namespace metal;

/// Which texture this program is for. Each one gets its own, without the others in it.
constant uint style [[function_constant(0)]];
/// How many inks a photo is split into. Knowing it ahead of time makes that much faster.
constant int inks [[function_constant(1)]];

struct Plate {
    float4 ink;         // linear colour, hiding
    float2 offset;
    float2 shift;       // moves the pattern without moving the picture
    float angle;
    float strength;
    float cut;          // above this amount, a flat layer prints
    float unused;
};

struct Job {
    float4 paper;       // linear colour, grain
    float2 artOrigin, artSize, photoOrigin, photoSize;
    float clouds;
    float dotSize;      // of one speck, dot or square; the long side of the paper is 1
    float pixel;        // size of one pixel in the same unit
    float seed;
    uint count;
    uint title;         // 0 for none, 1 to 4 for the plate it belongs to, 5 for a colour of its own
    uint outline;       // the same for its outline
    uint hasBorder;
    uint words;         // 0 for none, 1 for a line, 2 for a card
    float4 place;       // of the words: left, top, width, height
    float4 first;       // colour, corners of the card
    float4 second;      // colour
    float4 titlePlace;  // the same for the title
    float4 titleColor;  // colour, and whether it's behind the subject
    float4 outlineColor;
    Plate plates[4];
};

// MARK: Splitting a photo into inks. The same steps as Separation.swift, which explains them.

constant float3 weight = float3(0.26, 0.62, 0.12);

static float3 toLinear(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }

/// Solves a symmetric system without pivoting, which is safe because the diagonal is damped.
static float4 solve(float4x4 m, float4 b) {
    for (int k = 0; k < inks - 1; k++)
        for (int r = k + 1; r < inks; r++) {
            float f = m[k][r] / m[k][k];
            for (int c = k; c < inks; c++) m[c][r] -= f * m[c][k];
            b[r] -= f * b[k];
        }
    for (int r = inks - 1; r >= 0; r--) {
        for (int c = r + 1; c < inks; c++) b[r] -= m[c][r] * b[c];
        b[r] /= m[r][r];
    }
    return b;
}

static float4 leastSquares(thread const float3 *steps, float3 target) {
    float4x4 m(1.0);
    float4 goal(0);
    float sum = 0;
    for (int r = 0; r < inks; r++) {
        goal[r] = dot(weight * steps[r], target);
        for (int c = 0; c < inks; c++) m[c][r] = dot(weight * steps[r], steps[c]);
        sum += m[r][r];
    }
    for (int i = 0; i < inks; i++) m[i][i] += max(sum * 1e-3, 1e-6);
    return solve(m, goal);
}

constexpr sampler masked(filter::linear, address::clamp_to_edge);

/// A pixel of the photo, or only of its subject.
static float4 original(texture2d<float, access::read> photo, texture2d<float> mask, uint2 at) {
    float4 stored = photo.read(at);
    return is_null_texture(mask) ? stored : stored * mask.sample(masked, (float2(at) + 0.5) / float2(photo.get_width(), photo.get_height()), level(0)).r;
}

/// Leaves the photo as it is. Where it's see-through, the colour has to be light before alpha counts, or soft edges get too dark.
kernel void keep(texture2d<float, access::read> photo [[texture(0)]], texture2d<float, access::write> copy [[texture(1)]], texture2d<float> mask [[texture(2)]], uint2 at [[thread_position_in_grid]]) {
    if (at.x >= photo.get_width() || at.y >= photo.get_height()) return;
    float4 stored = original(photo, mask, at);
    copy.write(stored.a > 0 ? float4(toLinear(min(stored.rgb / stored.a, 1.0)) * stored.a, stored.a) : 0, at);
}

kernel void split(texture2d<float, access::read> photo [[texture(0)]], texture2d<float, access::write> amountsOut [[texture(1)]], texture2d<float> mask [[texture(2)]],
                  constant Job &job [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    if (at.x >= photo.get_width() || at.y >= photo.get_height()) return;
    float4 stored = original(photo, mask, at);
    float3 paper = job.paper.rgb;
    // Where the photo is see-through, the paper shows.
    float3 target = stored.a > 0 ? mix(paper, toLinear(min(stored.rgb / stored.a, 1.0)), stored.a) : paper;

    float3 colors[4], steps[4], layers[4], passed[4];
    float hiding[4];
    for (int i = 0; i < inks; i++) {
        colors[i] = min(job.plates[i].ink.rgb, 1 - 0.0035);
        hiding[i] = job.plates[i].ink.a;
        steps[i] = mix(paper * colors[i], colors[i], hiding[i]) - paper;
    }
    float4 amounts = saturate(leastSquares(steps, target - paper));
    for (int pass = 0; pass < 4; pass++) {
        float3 result = paper;
        for (int i = 0; i < inks; i++) {
            layers[i] = mix(result * colors[i], colors[i], hiding[i]) - result;
            passed[i] = 1 - amounts[i] * (1 - (1 - hiding[i]) * colors[i]);
            result += amounts[i] * layers[i];
        }
        float3 scale = 1 / max(result, 0.004), above = scale;
        for (int i = inks - 1; i >= 0; i--) {
            steps[i] = layers[i] * above;
            above *= passed[i];
        }
        amounts = saturate(amounts + clamp(leastSquares(steps, (target - result) * scale), -0.6, 0.6));
    }
    for (int i = inks; i < 4; i++) amounts[i] = 0;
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

/// Clouds at two angles and sizes, so the squares they're made of can't be seen.
static float patches(float2 p) { return clouds(turned(p, 0.5)) * 0.55 + clouds(turned(p * 2.1, 1.7) + 9) * 0.45; }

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

constexpr sampler smoothly(filter::linear, mip_filter::linear, address::mirrored_repeat);
constexpr sampler tiled(filter::linear, address::repeat);

/// One of the smaller versions of a picture without any corners in it (a cubic B-spline in four looks).
static float4 rounded(texture2d<float> picture, sampler edge, float2 at, uint smaller) {
    smaller = min(smaller, picture.get_num_mip_levels() - 1);
    float2 size = float2(picture.get_width(smaller), picture.get_height(smaller)), q = at * size - 0.5, cell = floor(q), f = q - cell;
    float2 a = (1 - f) * (1 - f) * (1 - f) / 6, b = (4 - 6 * f * f + 3 * f * f * f) / 6, d = f * f * f / 6, c = 1 - a - b - d;
    float2 low = (cell - 0.5 + b / (a + b)) / size, high = (cell + 1.5 + d / (c + d)) / size, share = c + d;
    float l = float(smaller);
    return mix(mix(picture.sample(edge, low, level(l)), picture.sample(edge, float2(high.x, low.y), level(l)), share.x),
               mix(picture.sample(edge, float2(low.x, high.y), level(l)), picture.sample(edge, high, level(l)), share.x), share.y);
}

// MARK: Carving

/// How steep the picture is and which way. The angle counts twice, so both directions of an edge are the same and can be averaged.
kernel void lean(texture2d<float, access::write> slopes [[texture(0)]], texture2d<float> amounts [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
    float2 size = float2(slopes.get_width(), slopes.get_height()), p = (float2(at) + 0.5) / size, s = 1 / size;
    float l = max(log2(float(amounts.get_width()) / size.x), 0.0);
    float4 v[9];
    for (int k = 0; k < 9; k++) v[k] = amounts.sample(smoothly, p + s * float2(k % 3 - 1, k / 3 - 1), level(l));
    float4 x = (3 * (v[2] + v[8] - v[0] - v[6]) + 10 * (v[5] - v[3])) / 32, y = (3 * (v[6] + v[8] - v[0] - v[2]) + 10 * (v[7] - v[1])) / 32;
    float xx = dot(x, x), yy = dot(y, y);
    slopes.write(float4(xx - yy, 2 * dot(x, y), xx + yy, 1), at);
}

/// The way a tool goes at each place: along the nearest edges, and in calm sweeps where there are none.
kernel void settle(texture2d<float, access::write> flow [[texture(0)]], texture2d<float> slopes [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
    float2 p = (float2(at) + 0.5) / float2(flow.get_width(), flow.get_height());
    float3 sum = 0;
    for (uint l = 1; l < 6; l++) sum += rounded(slopes, smoothly, p, l).rgb;
    float calm = -0.5 + 1.1 * (clouds(p * 2.3 + 4) - 0.5);
    float2 way = 3e-4 * float2(cos(2 * calm), sin(2 * calm)) - sum.xy;
    flow.write(float4(way / max(length(way), 1e-9), 0, 0), at);
}

/// The specks without any kinks between them, twice, for two different blocks. Smearing would turn every kink into teeth.
kernel void soften(texture2d<float, access::write> soft [[texture(0)]], texture2d<float> specks [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
    float2 p = (float2(at) + 0.5) / float(soft.get_width());
    soft.write(float4(rounded(specks, tiled, p, 0).r, rounded(specks, tiled, p.yx + 0.37, 0).r, 0, 0), at);
}

/// Strokes that follow the flow: even specks, smeared along it. Red and green are two different blocks.
kernel void carve(texture2d<float, access::write> strokes [[texture(0)]], texture2d<float> flow [[texture(1)]], texture2d<float> soft [[texture(2)]],
                  constant Job &job [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
    float2 start = (float2(at) + 0.5) / float2(strokes.get_width(), strokes.get_height());
    float size = job.dotSize * 0.5;
    // A wide tool can't turn as sharply as a narrow one, so it follows a calmer version of the flow.
    float calm = log2(max(job.dotSize * 1.5 * job.photoSize.x / job.artSize.x * float(flow.get_width()), 1.0));
    float2 sum = 0;
    float total = 0;
    for (int side = -1; side < 2; side += 2) {
        float2 p = start, last = 0;
        for (int k = 0; k < 20; k++) {
            float2 twice = flow.sample(smoothly, job.photoOrigin + (p - job.artOrigin) / job.artSize * job.photoSize, level(calm)).rg;
            float c = twice.x / max(length(twice), 1e-5);
            float2 way = float2(sqrt(saturate((1 + c) / 2)), (twice.y < 0 ? -1 : 1) * sqrt(saturate((1 - c) / 2)));
            if (k == 0) way *= side; else if (dot(way, last) < 0) way = -way;
            last = way;
            if (k > 0 || side > 0) {
                float w = 0.5 + 0.5 * cos(float(k) / 20 * M_PI_F);
                float2 q = p / size / 64;
                sum += w * soft.sample(tiled, q, level(0)).rg;
                total += w;
            }
            p += way * size * 0.44;
        }
    }
    // Averages crowd around the middle. This spreads them, so a height of 0.3 leaves about 30 percent covered.
    strokes.write(float4(1 / (1 + exp((0.5 - sum / total) * 76.0)), 0, 0), at);
}

// MARK: Textures

struct Print {
    texture2d<float> amounts;
    texture2d<float> specks;
    texture2d<float> strokes;
    texture2d<float> letters;
    texture2d<float> mask;
    constant float *levels;     // the speck height that leaves a given share of the paper covered
    constant Job &job;
};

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

/// The same as amount, for large areas: soft, without corners, and without an end at the border.
static float broad(thread const Print &print, int i, float2 p, float area) {
    constant Job &job = print.job;
    float2 at = job.photoOrigin + (p - job.artOrigin) / job.artSize * job.photoSize;
    float l = log2(max(area * float(print.amounts.get_width()) * job.photoSize.x / job.artSize.x, 1.0));
    return mix(rounded(print.amounts, smoothly, at, uint(l))[i], rounded(print.amounts, smoothly, at, uint(l) + 1)[i], fract(l));
}

/// The same as broad in a quarter of the time. It has kinks, so nothing may print it directly.
static float around(thread const Print &print, int i, float2 p, float area) {
    constant Job &job = print.job;
    float2 at = job.photoOrigin + (p - job.artOrigin) / job.artSize * job.photoSize;
    return print.amounts.sample(smoothly, at, level(log2(max(area * float(print.amounts.get_width()) * job.photoSize.x / job.artSize.x, 1.0))))[i];
}

/// What someone who cuts a picture by hand would see: the shapes stand out more, and a dark picture isn't only dark.
static float exaggerated(thread const Print &print, int i, float2 p, float fine, float area, float strength, float cut, float exposure) {
    float d = saturate(fine + strength * (fine - broad(print, i, p, area)));
    float power = mix(1.0, log(0.5) / log(max(cut, 1 - cut)), exposure);
    return cut > 0.5 ? pow(d, power) : 1 - pow(1 - d, power);
}

/// Ask this last: how soft an edge is comes from its neighbours, and they have to have worked it out, too.
static bool isOutside(constant Job &job, float2 p) {
    float2 share = (p - job.artOrigin) / job.artSize;
    return job.hasBorder != 0 && (any(share < 0) || any(share > 1));
}

/// How much of a pixel is covered by lines that take up this share of the paper. It's exact, so thin lines stay thin in small pictures.
static float line(float at, float share, float pixel) {
    float2 ends = at + float2(-0.5, 0.5) * pixel, inked = floor(ends) * share + clamp(fract(ends) - 0.5 + share / 2, 0.0, share);
    return share < 0.004 ? 0 : saturate((inked.y - inked.x) / pixel);
}

static float lines(thread const Print &print, int i, float2 p) {
    constant Job &job = print.job;
    float2 q = turned(p, job.plates[i].angle);
    float d = amount(print, i, p, max(job.dotSize * 0.35, job.pixel), 0);
    // Light pulls the lines one way and dark the other, which makes them run over shapes.
    float at = (q.y + 0.035 * broad(print, i, p, 0.05)) / job.dotSize;
    return line(at, d, job.pixel / job.dotSize);
}

static float hatch(thread const Print &print, int i, float2 p) {
    constant Job &job = print.job;
    float d = amount(print, i, p, max(job.dotSize * 0.4, job.pixel), 0), open = 1, covered = 0;
    if (d < 0.004) return 0;
    // One layer of strokes after another until it's dark enough.
    const float ways[4] = { 0, 1.35, 0.62, 2.1 };
    for (int layer = 0; layer < 4; layer++) {
        float share = min(1 - (1 - d) / open, layer < 3 ? 0.34 : 1.0);
        if (share <= 0) break;
        open *= 1 - share;
        float2 q = turned(p, job.plates[i].angle + ways[layer]) / job.dotSize;
        // No hand draws straight.
        float2 own = float2(float(layer) * 31.7 + float(i) * 11.3, job.seed * 13);
        q.y += (clouds(q * float2(0.06, 0.16) + own) - 0.5) * 1.3;
        float row = floor(q.y), along = q.x / 15 + hash(float2(row, 1) + own) * 7, stroke = floor(along), end = abs(fract(along) - 0.5) * 2;
        float firm = hash(float2(row, stroke) + own);
        float wide = share * (1 + ((firm - 0.4) * 0.5 - smoothstep(0.72, 1.0, end) * 0.9) * (1 - share));
        float ink = line(q.y + (firm - 0.5) * 0.3, min(wide, 1.0), job.pixel / job.dotSize);
        covered = covered + ink - covered * ink;
    }
    return covered;
}

static float linocut(thread const Print &print, int i, float2 p) {
    constant Job &job = print.job;
    float d = exaggerated(print, i, p, amount(print, i, p, max(job.dotSize * 0.3, job.pixel), 0.1), 0.06, 0.8, job.plates[i].cut, 0.5);
    // Where nearly everything is cut away, a few ridges stay. Bare paper stays bare.
    if (d < 0.03) d = broad(print, i, p, 0.03) > 0.004 ? 0.06 * smoothstep(0.5, 0.7, patches(p * 9 + float(i) * 3.3)) : 0;
    float2 both = rounded(print.strokes, smoothly, p, 0).rg;
    float height = i % 2 == 0 ? both.r : both.g;
    if (i > 1) height = 1 - height;
    float soft = max(fwidth(height) * 0.7, 1e-4);
    return isOutside(job, p) ? 0 : smoothstep(-soft, soft, d - height);
}

static float screenprint(thread const Print &print, int i, float2 p) {
    constant Job &job = print.job;
    // Like the exposure of a photocopy, or a dark photo would be one flat shape.
    float cut = clamp(mix(job.plates[i].cut, broad(print, i, p, 0.3), 0.7), 0.1, 0.97);
    float d = exaggerated(print, i, p, broad(print, i, p, max(job.dotSize, job.pixel)), 0.1, 1, cut, 1), soft = max(fwidth(d) * 0.7, 1e-4);
    return isOutside(job, p) ? 0 : smoothstep(-soft, soft, d - 0.5);
}

static float photocopy(thread const Print &print, int i, float2 p) {
    constant Job &job = print.job;
    // The exposure follows what's around, or a dark photo would turn into one black shape.
    float cut = clamp(mix(job.plates[i].cut, around(print, i, p, 0.2), 0.8), 0.1, 0.97);
    // A copier sees edges better than areas: they get darker, and the middle of a solid washes out.
    float d = 0.5 + 2.2 * (exaggerated(print, i, p, amount(print, i, p, max(job.dotSize, job.pixel), 0), 0.04, 1.6, cut, 1) - 0.5), near = around(print, i, p, 0.03);
    d = saturate(d) * (1 - 0.3 * smoothstep(0.55, 1.0, near) * patches(p * 6 + float(i) * 5.1 + job.seed * 3));
    float column = p.x * 14 + job.seed * 0.37, own = hash(float2(floor(column), float(i) + job.seed));
    float streak = own > 0.4 ? 0 : 1 - smoothstep(0.0, 0.0011, abs(fract(column) - 0.1 - 2 * own) / 14);
    d -= 0.35 * streak * smoothstep(0.4, 0.8, clouds(float2(floor(column) * 3.7, p.y * 2 + job.seed)));
    float2 q = p / job.dotSize + job.plates[i].shift;
    // Toner clumps. It doesn't fall as evenly as grain.
    float height = 0.5 + 1.1 * (patches(q * 0.5) - 0.5), dust = hash(floor(q / 1.7) + job.seed);
    float soft = max(fwidth(height) * 0.6, 1e-4), covered = smoothstep(-soft, soft, d * 1.04 - 0.02 - height);
    return isOutside(job, p) ? 0 : max(covered, dust > 0.9965 ? 1.0 : 0.0);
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

/// How much of a place is covered by the letters of the title, and by them and their outline, as far as the subject doesn't stand in front of them.
static float2 written(thread const Print &print, float2 p) {
    constant Job &job = print.job;
    float2 at = (p - job.titlePlace.xy) / job.titlePlace.zw;
    if (job.title == 0 || any(at <= 0) || any(at >= 1)) return 0;
    float2 covered = print.letters.sample(smoothly, at, level(0)).rg;
    if (job.titleColor.a == 0 || covered.g == 0) return covered;
    float2 share = (p - job.artOrigin) / job.artSize;
    float texels = float(print.mask.get_width()) * job.photoSize.x / job.artSize.x;
    return covered * (1 - print.mask.sample(smoothly, job.photoOrigin + share * job.photoSize, level(log2(max(job.pixel * texels, 1.0)))).r);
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
        if (style == 3) {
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
                      texture2d<float> amounts [[texture(0)]], texture2d<float> specks [[texture(1)]], texture2d<float> words [[texture(2)]], texture2d<float> strokes [[texture(3)]],
                      texture2d<float> letters [[texture(4)]], texture2d<float> mask [[texture(5)]]) {
    Print print = { amounts, specks, strokes, letters, mask, levels, job };
    float2 p = in.position.xy * job.pixel;
    // Fibres are finer than a pixel in a small picture, and there they'd only be noise.
    float fibres = (clouds(p * 1100) - 0.5) * job.paper.a * saturate(1.6 - job.pixel * 1100);
    float3 color = job.paper.rgb * (1 + fibres + (clouds(p * 21) - 0.5) * job.clouds);
    if (style == 3) {
        float4 photo = plain(print, p, job.pixel);
        color = mix(color, photo.rgb, photo.a);
        float2 letters = written(print, p);
        color = mix(mix(color, job.outlineColor.rgb, letters.g), job.titleColor.rgb, letters.r);
    }
    for (int i = 0; i < int(job.count) && style != 3; i++) {
        constant Plate &plate = job.plates[i];
        float2 q = p - plate.offset;
        float covered = 0;
        switch (style) {
        case 0: covered = grain(print, i, q); break;
        case 1: covered = dots(print, i, q); break;
        case 2: covered = dither(print, i, q); break;
        case 4: covered = lines(print, i, q); break;
        case 5: covered = hatch(print, i, q); break;
        case 6: covered = linocut(print, i, q); break;
        case 7: covered = screenprint(print, i, q); break;
        case 8: covered = photocopy(print, i, q); break;
        default: covered = amount(print, i, q, job.pixel, 0);
        }
        // The title is part of its own plate and a hole in the others.
        float2 letters = written(print, q);
        covered = mix(mix(covered, int(job.outline) == i + 1 ? 1.0 : 0.0, letters.g), int(job.title) == i + 1 ? 1.0 : 0.0, letters.r);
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
