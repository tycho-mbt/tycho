#version 450
// Frog Ferry water surface — fragment stage.
// Port of the reference TSL water (`src/scene/Water.ts`, Lagoon flavour):
// 3-value depth absorption, ripple-heightfield normals & crest rings, sun
// glints, shore/rock/hull foam, analytic V-wake and a dry-hull cutout.

layout(location = 0) in vec3 vWorldPos;
layout(location = 1) in vec3 vNormal;
layout(location = 2) in float vWaveHeight;
layout(location = 0) out vec4 outColor;

layout(binding = 0) uniform FrameUBO {
    mat4 viewProj;
    mat4 lightVP0;
    mat4 lightVP1;
    vec4 camPos;
    vec4 params;
    vec4 cascade;
    vec4 fogColor;
    vec4 fogParams;
} frame;

layout(binding = 2) uniform UserUBO {
    vec4 uTime;
    vec4 uBoatXZ;
    vec4 uSunDir;
    vec4 uShallow;
    vec4 uMid;
    vec4 uDeep;
    vec4 uShallowK;
    vec4 uMidK;
    vec4 uDeepK;
    vec4 uSkyGlint;
    vec4 uFoam;
    vec4 uWake;
    vec4 uPadTint;
    vec4 uBoatTint;
    vec4 uPadContact;
    vec4 uDepth;
    vec4 uAlpha;
    vec4 uMisc;
    vec4 uSheen;
} user;

layout(binding = 3) uniform sampler2D uPondMap;
layout(binding = 4) uniform sampler2D uRipples;

const float WORLD_SIZE = 120.0;
const float RIPPLE_WORLD = 104.0;
const float SCALE = 1.52;
const float HALF_LEN = 1.76 * SCALE;
const float PI = 3.14159265;

float hash21(vec2 p) {
    p = fract(p * vec2(127.1, 311.7));
    p += dot(p, p + 34.23);
    return fract(p.x * p.y);
}

float vnoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + vec2(1.0, 0.0));
    float c = hash21(i + vec2(0.0, 1.0));
    float d = hash21(i + vec2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
    vec2 q = p;
    float v = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 4; i++) {
        v += vnoise(q) * amp;
        q = vec2(q.x * 0.8 - q.y * 0.6, q.x * 0.6 + q.y * 0.8) * 2.04;
        amp *= 0.5;
    }
    return v;
}

vec2 waveGradient(vec2 p, float t) {
    float e = 0.07;
    vec2 p1 = p * 0.58 + vec2(t * 0.26, t * 0.17);
    vec2 p2 = p * 1.15 + vec2(-t * 0.31, t * 0.23);
    float h0 = vnoise(p1) * 0.62 + vnoise(p2) * 0.38;
    float hx = vnoise(p1 + vec2(e, 0.0)) * 0.62 + vnoise(p2 + vec2(e * 1.9, 0.0)) * 0.38;
    float hz = vnoise(p1 + vec2(0.0, e)) * 0.62 + vnoise(p2 + vec2(0.0, e * 1.9)) * 0.38;
    return vec2(hx - h0, hz - h0) / e;
}

void main() {
    float t = user.uTime.x;
    float dusk = user.uTime.y;
    float boatSpeed = user.uTime.w;

    vec2 wp = vWorldPos.xz;
    vec2 pondUv = clamp(wp / WORLD_SIZE + 0.5, vec2(0.001), vec2(0.999));
    vec4 pond = texture(uPondMap, pondUv);
    float floorY = pond.r;
    float rockMask = pond.g;
    float padMask = pond.b;
    float depth = vWorldPos.y - floorY;

    // --- Dry-hull cutout (shared footprint with the boat) + shoreline clip ---
    vec2 toBoat = wp - user.uBoatXZ.xy;
    vec2 boatFwd = normalize(user.uBoatXZ.zw + vec2(1e-5, 0.0));
    vec2 boatRight = vec2(boatFwd.y, -boatFwd.x);
    float localZ = dot(toBoat, boatFwd);
    float localX = dot(toBoat, boatRight);

    float tBoat = clamp((HALF_LEN - localZ) / (HALF_LEN * 2.0), 0.0, 1.0);
    float bowProf = sin(pow(clamp(tBoat, 0.002, 0.998), 0.66) * PI);
    float sternFull = pow(tBoat, 2.0) * 0.44;
    float exactHalfBeam = max(0.03 * SCALE,
        bowProf * (0.80 * SCALE) + sternFull * SCALE * (1.0 - bowProf * 0.5));
    bool insideBoat = abs(localZ) < HALF_LEN - 0.07 * SCALE &&
                      abs(localX) < exactHalfBeam - 0.05 * SCALE;
    if (depth < -0.02 || insideBoat) {
        discard;
    }

    vec3 V = normalize(frame.camPos.xyz - vWorldPos);

    // --- Ripple heightfield gradient + crest curvature ---
    const float EPS = 1.0 / 256.0;
    const float EPS2 = 2.8 / 256.0;
    vec2 rUv = wp / RIPPLE_WORLD + 0.5;
    float inRipple = step(0.015, rUv.x) * step(rUv.x, 0.985) *
                     step(0.015, rUv.y) * step(rUv.y, 0.985);
    vec2 rC = clamp(rUv, vec2(0.001), vec2(0.999));
    float hC = texture(uRipples, rC).r;
    float hL = texture(uRipples, clamp(rUv + vec2(-EPS, 0.0), vec2(0.001), vec2(0.999))).r;
    float hR = texture(uRipples, clamp(rUv + vec2(EPS, 0.0), vec2(0.001), vec2(0.999))).r;
    float hD = texture(uRipples, clamp(rUv + vec2(0.0, -EPS), vec2(0.001), vec2(0.999))).r;
    float hU = texture(uRipples, clamp(rUv + vec2(0.0, EPS), vec2(0.001), vec2(0.999))).r;
    float hL2 = texture(uRipples, clamp(rUv + vec2(-EPS2, 0.0), vec2(0.001), vec2(0.999))).r;
    float hR2 = texture(uRipples, clamp(rUv + vec2(EPS2, 0.0), vec2(0.001), vec2(0.999))).r;
    float hD2 = texture(uRipples, clamp(rUv + vec2(0.0, -EPS2), vec2(0.001), vec2(0.999))).r;
    float hU2 = texture(uRipples, clamp(rUv + vec2(0.0, EPS2), vec2(0.001), vec2(0.999))).r;

    vec2 rGrad = inRipple * vec2(hR - hL, hU - hD) * 0.5;
    float rCrest = inRipple * (hC - (hL2 + hR2 + hD2 + hU2) * 0.25);

    vec2 gWave = waveGradient(wp, t);
    vec3 N = normalize(vec3(-gWave.x * 0.09 - rGrad.x * 3.6, 1.0,
                            -gWave.y * 0.09 - rGrad.y * 3.6));

    // --- 3-value depth absorption (day -> dusk blend) ---
    vec3 colShallow = mix(user.uShallow.rgb, user.uShallowK.rgb, dusk);
    vec3 colMid = mix(user.uMid.rgb, user.uMidK.rgb, dusk);
    vec3 colDeep = mix(user.uDeep.rgb, user.uDeepK.rgb, dusk);

    float tMid = smoothstep(user.uDepth.x, user.uDepth.y, depth);
    float tDeep = smoothstep(user.uDepth.z, user.uDepth.w, depth);
    vec3 waterColor = mix(colShallow, colMid, tMid);
    waterColor = mix(waterColor, colDeep, tDeep);

    float waveGlow = smoothstep(-0.02, 0.032, vWaveHeight) * user.uMisc.x;
    waterColor += colShallow * waveGlow * smoothstep(0.4, 2.2, depth);

    // --- Sun-projected pad & boat shadows on the water column ---
    vec3 sDir = normalize(user.uSunDir.xyz);
    float shadowRayT = max(depth, 0.0) * 0.68 / max(sDir.y, 0.36);
    vec2 padShadUv = clamp((wp + sDir.xz * shadowRayT) / WORLD_SIZE + 0.5, vec2(0.001), vec2(0.999));
    float colPadShadow = texture(uPondMap, padShadUv).b *
                         smoothstep(0.12, 0.55, depth) * (1.0 - padMask);

    vec2 boatShadHit = wp + sDir.xz * shadowRayT - user.uBoatXZ.xy;
    float bShadLx = dot(boatShadHit, boatRight);
    float bShadLz = dot(boatShadHit, boatFwd);
    float bSpread = 1.0 + max(depth, 0.0) * 0.20;
    vec2 bNormD = vec2(bShadLx / (bSpread * 1.18 * SCALE),
                       bShadLz / (bSpread * 2.10 * SCALE));
    float colBoatShadow = exp(-dot(bNormD, bNormD) * 1.22) *
                          smoothstep(0.10, 0.45, depth) *
                          exp(max(depth, 0.0) * -0.12);

    waterColor *= mix(vec3(1.0), user.uPadTint.rgb, colPadShadow * user.uPadTint.w);
    waterColor *= mix(vec3(1.0), user.uBoatTint.rgb, colBoatShadow * user.uBoatTint.w);

    // --- Depth-driven alpha with shallow clarity ---
    float shallowClear = smoothstep(0.45, 1.95, depth);
    float baseAlpha = mix(user.uAlpha.x, user.uAlpha.y,
                          1.0 - exp(max(depth, 0.0) * -user.uAlpha.z)) *
                      mix(user.uAlpha.w, 1.0, shallowClear);

    // --- Fresnel sky reflection + upper-pond sheen ---
    float ndotv = max(dot(N, V), 0.0);
    float fresnel = pow(1.0 - ndotv, 5.0);
    waterColor = mix(waterColor, user.uSkyGlint.rgb,
                     fresnel * (user.uMisc.y + dusk * user.uMisc.z));

    float upperGrad = smoothstep(0.80, 0.60, V.y);
    float rippleSheen = clamp(0.82 + gWave.y * 0.22 + rGrad.y * 2.2, 0.55, 1.25);
    float sheenAmt = upperGrad * rippleSheen * smoothstep(0.10, 0.72, dusk) * user.uMisc.w;
    waterColor = mix(waterColor, user.uSheen.rgb, clamp(sheenAmt, 0.0, user.uSheen.w));

    // --- Foam: shore, rocks, pad contact, hull band, bow moustache, V-wake ---
    float foamN1 = fbm(wp * 1.95 + vec2(t * 0.22, -t * 0.17));
    float foamN2 = vnoise(wp * 5.2 - vec2(t * 0.40, t * 0.29));
    float foamWarp = (foamN1 - 0.5) * 0.22 + (foamN2 - 0.5) * 0.09;

    float shoreWave = 0.5 + sin(depth * 15.0 - t * 2.1 + foamN1 * 4.2) * 0.5;
    float shorePrimary = smoothstep(0.20, 0.04, depth + foamWarp * 0.52) *
                         smoothstep(0.0, 0.035, depth);
    float shoreRipple = smoothstep(0.075, 0.02, abs(depth - 0.20 + foamWarp * 0.28)) *
                        smoothstep(0.35, 0.85, shoreWave) * 0.36;

    float rockEdge = rockMask + foamWarp * 0.36;
    float rockRing = smoothstep(0.54, 0.76, rockEdge) *
                     (1.0 - smoothstep(0.88, 0.98, rockMask));
    float rockBubble = smoothstep(0.32, 0.44, rockEdge) *
                       (1.0 - smoothstep(0.44, 0.56, rockEdge)) *
                       smoothstep(0.45, 0.80, foamN2);
    float rockFoam = clamp(rockRing * user.uFoam.w + rockBubble * 0.26, 0.0, 1.0);

    float padContact = smoothstep(0.06, 0.42, padMask) *
                       (1.0 - smoothstep(0.42, 0.72, padMask)) * 0.16;

    float dxHull = max(0.0, abs(localX) - exactHalfBeam);
    float dzHull = max(0.0, abs(localZ) - HALF_LEN);
    float hullEdge = length(vec2(dxHull, dzHull));
    float hullBandRaw = smoothstep(0.095 * SCALE, 0.015 * SCALE, hullEdge + foamWarp * 0.09);
    float hullBand = hullBandRaw *
                     smoothstep(-HALF_LEN - 0.02 * SCALE, -HALF_LEN + 0.34 * SCALE, localZ) *
                     clamp(0.32 + boatSpeed * 0.24, 0.32, 1.0);
    float bowFoam = smoothstep(0.75 * SCALE, 1.62 * SCALE, localZ) *
                    smoothstep(0.22 * SCALE, 0.02 * SCALE, hullEdge + foamWarp * 0.11) *
                    clamp(boatSpeed * 0.22, 0.06, 0.72);

    float bowMove = smoothstep(0.35, 2.3, boatSpeed);
    float bowAx = abs(localX);
    float moustSpan = 1.05 + bowMove * 0.75;
    float moustCurveZ = HALF_LEN + 0.12 - bowAx * 0.44 - bowAx * bowAx * 0.14;
    float moustWing = smoothstep(moustSpan, 0.08, bowAx);
    float moustNoise = vnoise(vec2(localX * 4.6, localZ * 4.6 - t * 5.2));
    float moustNoise2 = vnoise(vec2(localX * 9.2 + 3.1, localZ * 8.4 - t * 6.8));
    float moustFroth = moustNoise * 0.62 + moustNoise2 * 0.38;
    float moustThick = 0.115 + moustWing * 0.165 + moustFroth * 0.068;
    float moustBand = smoothstep(moustThick * 1.28, moustThick * 0.16,
                                 abs(localZ - moustCurveZ + foamWarp * 0.07));
    float moustArc = moustBand * moustWing *
                     smoothstep(0.10, 0.52, moustFroth + moustWing * 0.48);
    float stemCap = smoothstep(0.52, 0.05,
                               length(vec2(bowAx * 1.02, (localZ - HALF_LEN - 0.08) * 1.30))) * 0.98;
    float bowMoustache = clamp(max(moustArc, stemCap) * bowMove, 0.0, 1.0);

    float boatFoam = clamp(max(hullBand * user.uFoam.y + bowFoam * user.uFoam.z,
                               bowMoustache), 0.0, max(user.uFoam.w, 0.96));

    // Analytic Kelvin wake behind the stern (straight-line approximation of
    // the reference's recorded curved trail).
    float behind = -localZ - HALF_LEN;
    float wakeArms = 0.0;
    float centerTrail = 0.0;
    if (behind > 0.0) {
        float s = behind;
        float outerTarget = 0.50 * SCALE + s * 0.354;
        float innerTarget = 0.24 * SCALE + s * 0.195;
        float armFade = exp(-s * 0.145) * smoothstep(0.08, 0.85, s);
        float outerArm = smoothstep(0.095, 0.020, abs(abs(localX) - outerTarget));
        float innerArm = smoothstep(0.068, 0.015, abs(abs(localX) - innerTarget)) * 0.68;
        wakeArms = max(outerArm, innerArm) * armFade;

        float centerHalfW = 0.42 * SCALE + s * 0.095;
        float centerBand = smoothstep(centerHalfW, 0.04, abs(localX));
        float churnN1 = vnoise(vec2(localX * 3.2, s * 1.85 - t * 1.8));
        float churnN2 = vnoise(vec2(localX * 6.4 + 7.3, s * 3.4 + t * 1.1));
        float churnMask = smoothstep(0.28, 0.72, churnN1 * 0.62 + churnN2 * 0.38);
        centerTrail = smoothstep(0.40, 0.98, s) * exp(-s * 0.20) * centerBand * churnMask;
    }
    centerTrail *= smoothstep(0.25, 1.6, boatSpeed);
    wakeArms *= smoothstep(0.25, 1.6, boatSpeed);

    float rawFoam = max(max(shorePrimary * 0.68, shoreRipple),
                        max(rockFoam, max(boatFoam, centerTrail * 0.95)));
    float foamAmount = max(
        rawFoam * smoothstep(0.26, 0.58,
                             foamN1 * 0.62 + foamN2 * 0.46 + rawFoam * 0.44),
        bowMoustache * 0.96);

    // --- Ripple crest rings ---
    float slopeRatio = length(rGrad) / max(rCrest, 0.0008);
    float ringFade = smoothstep(0.005, 0.036, rCrest);
    float radialFade = smoothstep(14.5, 2.2, length(toBoat));
    float thinRing = ringFade * smoothstep(0.18, 0.02, slopeRatio) *
                     (0.35 + radialFade * 0.65);

    float vWakeAlpha = smoothstep(0.02, 0.55, length(rGrad)) * 0.22 +
                       max(wakeArms * 0.30, centerTrail * 0.10);
    float rippleAlpha = clamp(max(thinRing * user.uMisc.x * 8.0, vWakeAlpha), 0.0, 0.94);

    waterColor = mix(waterColor, user.uWake.rgb, rippleAlpha);
    waterColor = mix(waterColor, user.uFoam.rgb,
                     clamp(foamAmount * user.uFoam.a, 0.0, user.uFoam.a));
    waterColor = mix(waterColor, user.uPadContact.rgb, padContact * user.uPadContact.a);

    // --- Lagoon glints: clustered sparkling dashes + occasional crescents ---
    vec2 sunAz = normalize(vec2(user.uSunDir.x, user.uSunDir.z) + vec2(0.0001));
    vec2 sunPerp = vec2(-sunAz.y, sunAz.x);
    float uAcross = dot(wp, sunPerp);
    float uAlong = dot(wp, sunAz);

    float bandNoise1 = fbm(vec2(uAcross * 0.095, uAlong * 0.175) +
                           vec2(t * 0.045, -t * 0.065));
    float bandNoise2 = vnoise(vec2(uAcross * 0.19 - t * 0.03, uAlong * 0.27 + t * 0.05) + 9.2);
    float clusterMask = smoothstep(0.50, 0.72, bandNoise1 * 0.72 + bandNoise2 * 0.28);

    float bendA = sin(uAcross * 1.9 + uAlong * 1.1 + t * 2.1) * 0.42;
    float bendB = cos(uAcross * 2.4 - uAlong * 1.4 - t * 1.8) * 0.36;

    float ridgeA = 1.0 - abs(vnoise(vec2(uAcross * 1.75 + t * 0.42,
                                         uAlong * 7.4 - t * 1.15 + bendA)) * 2.0 - 1.0);
    float ridgeB = 1.0 - abs(vnoise(vec2(uAcross * 2.45 - t * 0.36 + 13.7,
                                         uAlong * 9.8 + t * 0.95 + bendB)) * 2.0 - 1.0);

    float twinkle1 = vnoise(vec2(uAcross * 3.1 + t * 2.35, uAlong * 4.4 - t * 2.85) + 5.1);
    float twinkle2 = vnoise(vec2(uAcross * 4.6 - t * 3.10, uAlong * 6.2 + t * 2.45) + 19.4);
    float fastFlicker = smoothstep(0.38, 0.86, twinkle1 * 0.6 + twinkle2 * 0.4);

    float dashLayer1 = smoothstep(0.90, 0.985, ridgeA * ridgeB * 1.18 + twinkle1 * 0.16) *
                       fastFlicker;
    float dashLayer2 = smoothstep(0.93, 0.995, ridgeB * twinkle2 * 1.15) *
                       smoothstep(0.35, 0.85, clusterMask);

    vec2 cGrid = vec2(uAcross * 1.15 + t * 0.16, uAlong * 2.35 - t * 0.32);
    vec2 cCell = floor(cGrid);
    vec2 cLocal = fract(cGrid) - 0.5;
    float cRand = hash21(cCell);
    float cPhase = hash21(cCell + vec2(17.3, 41.9));
    float arcY = cLocal.y - cLocal.x * cLocal.x * 0.85 + 0.06;
    float arcWidth = smoothstep(0.42, 0.10, abs(cLocal.x));
    float arcThick = smoothstep(0.13, 0.025, abs(arcY));
    float cTwinkle = smoothstep(0.52, 0.92, sin(t * 2.6 + cPhase * 6.283) * 0.5 + 0.5);
    float bigCrescent = arcWidth * arcThick * cTwinkle *
                        smoothstep(0.58, 0.88, cRand) *
                        smoothstep(0.42, 0.82, clusterMask) * 1.55;

    float rawGlint = clamp(dashLayer1 * 1.30 + dashLayer2 * 0.90 * clusterMask +
                           bigCrescent, 0.0, 1.65);
    float streakGlint = rawGlint * smoothstep(0.14, 0.45, depth) *
                        (1.0 - foamAmount * 0.85) * (1.0 - padMask * 0.95) *
                        user.uSkyGlint.w;

    waterColor += vec3(1.0, 0.97, 0.90) * streakGlint * 1.0;

    // --- Final alpha ---
    float alpha = max(baseAlpha, max(rippleAlpha * 0.95, padContact));
    alpha = mix(alpha, 0.88, clamp(foamAmount * user.uFoam.a, 0.0, 1.0));
    alpha = alpha + streakGlint * 0.88 + fresnel * 0.04;
    float edgeFeather = smoothstep(0.0, 0.14, depth);
    alpha = clamp(alpha, 0.0, 0.96) * edgeFeather;

    outColor = vec4(waterColor, alpha);
}