// Frog Ferry "Lagoon" theme — ported 1:1 from the reference
// `src/themes/lagoon.ts` (default Studio-Ghibli turquoise pond).
//
// Colours are authored in sRGB [0, 1] exactly like the CSS / three.js source;
// `srgb_v3` converts them to linear working space where the GPU needs it.

///|
pub struct PhaseLighting {
  bg : @tmath.Vec3
  fog : @tmath.Vec3
  sun_color : @tmath.Vec3
  sun_intensity : Float
  hemi_sky : @tmath.Vec3
  hemi_ground : @tmath.Vec3
  hemi_intensity : Float
}

///|
pub struct WaterTheme {
  shallow_day : @tmath.Vec3
  mid_day : @tmath.Vec3
  deep_day : @tmath.Vec3
  shallow_dusk : @tmath.Vec3
  mid_dusk : @tmath.Vec3
  deep_dusk : @tmath.Vec3
  mid_depth_range : (Float, Float)
  deep_depth_range : (Float, Float)
  shallow_alpha : Float
  deep_alpha : Float
  alpha_decay : Float
  shallow_clear_range : (Float, Float)
  shallow_clear_min : Float
  wave_glow_strength : Float
  fresnel_day : Float
  fresnel_dusk_add : Float
  sky_reflect_day : @tmath.Vec3
  sky_reflect_golden : @tmath.Vec3
  sky_reflect_twilight : @tmath.Vec3
  sky_reflect_blue_hour : @tmath.Vec3
  upper_sheen_golden : @tmath.Vec3
  upper_sheen_dusk : @tmath.Vec3
  upper_sheen_strength : Float
  upper_sheen_max_mix : Float
}

///|
pub struct CausticsTheme {
  scale1 : Float
  scale2 : Float
  warp_strength : Float
  micro_warp_amp : Float
  filament_width : Float
  soft_glow_strength : Float
  patch_min : Float
  deep_fade_rate : Float
  max_clamp : Float
  floor_strength : Float
  floor_shallow_tint : @tmath.Vec3
  floor_deep_tint : @tmath.Vec3
  day_intensity : Float
  dusk_intensity : Float
}

///|
pub struct FloorTheme {
  roughness : Float
  sand_light : @tmath.Vec3
  sand_base : @tmath.Vec3
  sand_wet : @tmath.Vec3
  sand_mid : @tmath.Vec3
  sand_deep : @tmath.Vec3
  wet_band_strength : Float
  mid_depth_range : (Float, Float)
  mid_blend : Float
  deep_depth_range : (Float, Float)
  deep_blend : Float
  grass_lush : @tmath.Vec3
  grass_sunny : @tmath.Vec3
  grass_deep : @tmath.Vec3
  rock_slope : @tmath.Vec3
  rock_slope_blend : Float
}

///|
pub struct BoatTheme {
  outer_wood : @tmath.Vec3
  inner_wood : @tmath.Vec3
  rim : @tmath.Vec3
  brass : @tmath.Vec3
  oar_shaft : @tmath.Vec3
  oar_stripe : @tmath.Vec3
  lantern_globe : @tmath.Vec3
  lantern_emissive : @tmath.Vec3
  lantern_light : @tmath.Vec3
  lantern_max_emissive : Float
  lantern_max_light : Float
  rower_tunic : @tmath.Vec3
  rower_vest : @tmath.Vec3
  rower_skin : @tmath.Vec3
  hat_band : @tmath.Vec3
}

///|
pub struct FoamTheme {
  color : @tmath.Vec3
  alpha_max : Float
  rock_foam_strength : Float
  hull_band_outer : Float
  hull_band_strength : Float
  bow_strength : Float
  boat_foam_max : Float
  pad_contact_color : @tmath.Vec3
  pad_contact_strength : Float
}

///|
pub struct WakeTheme {
  ripple_color : @tmath.Vec3
  ripple_alpha_scale : Float
  ring_strength : Float
  v_wake_strength : Float
}

///|
pub struct Theme {
  water : WaterTheme
  caustics : CausticsTheme
  floor : FloorTheme
  boat : BoatTheme
  foam : FoamTheme
  wake : WakeTheme
  morning : PhaseLighting
  golden : PhaseLighting
  twilight : PhaseLighting
  blue_hour : PhaseLighting
  sun_start : @tmath.Vec3
  sun_end : @tmath.Vec3
  fog_near : Float
  fog_far : Float
  exposure : Float
  water_boat_tint : @tmath.Vec3
  water_boat_strength : Float
  water_pad_tint : @tmath.Vec3
  water_pad_strength : Float
  lily_stops : Array[@tmath.Vec3]
  lily_flower_pink : @tmath.Vec3
  lily_flower_white : @tmath.Vec3
  lily_flower_center : @tmath.Vec3
  home_pole : @tmath.Vec3
  home_flower_center : @tmath.Vec3
  home_emblem_bg : @tmath.Vec3
  frog_body : @tmath.Vec3
  frog_limb : @tmath.Vec3
  frog_belly : @tmath.Vec3
  frog_cheek : @tmath.Vec3
  frog_ribbon : @tmath.Vec3
  firefly_outer : @tmath.Vec3
  firefly_core : @tmath.Vec3
  firefly_count : Int
}

///|
pub fn hex3(hex : Int) -> @tmath.Vec3 {
  @tmath.Vec3::new(
    fi((hex >> 16) & 0xFF) / (255.0 : Float),
    fi((hex >> 8) & 0xFF) / (255.0 : Float),
    fi(hex & 0xFF) / (255.0 : Float),
  )
}

///|
pub fn srgb_v3(c : @tmath.Vec3) -> @tmath.Vec3 {
  @tmath.Vec3::new(
    @t3d.srgb_to_linear(c.x),
    @t3d.srgb_to_linear(c.y),
    @t3d.srgb_to_linear(c.z),
  )
}

///|
/// sRGB `Vec3` -> linear `Vec4` for `MaterialDesc`.
pub fn mat_rgba(c : @tmath.Vec3, a? : Float = (1.0 : Float)) -> @tmath.Vec4 {
  let l = srgb_v3(c)
  @tmath.Vec4::new(l.x, l.y, l.z, a)
}

///|
/// Linear `Vec3` -> `Vec4` for `MaterialDesc`.
pub fn lin_rgba(c : @tmath.Vec3, a? : Float = (1.0 : Float)) -> @tmath.Vec4 {
  @tmath.Vec4::new(c.x, c.y, c.z, a)
}

///|
pub fn scale3(v : @tmath.Vec3, s : Float) -> @tmath.Vec3 {
  @tmath.Vec3::new(v.x * s, v.y * s, v.z * s)
}

///|
pub fn lerp_v3(a : @tmath.Vec3, b : @tmath.Vec3, t : Float) -> @tmath.Vec3 {
  @tmath.Vec3::new(
    @tmath.lerp_f(a.x, b.x, t),
    @tmath.lerp_f(a.y, b.y, t),
    @tmath.lerp_f(a.z, b.z, t),
  )
}

///|
pub fn v3(r : Float, g : Float, b : Float) -> @tmath.Vec3 {
  @tmath.Vec3::new(r, g, b)
}

///|
/// Frog hat colours (reference `FROG_COLORS`): red / yellow / blue / purple.
pub fn frog_hat_colors() -> Array[@tmath.Vec3] {
  [v3((1.0 : Float), (0.42 : Float), (0.42 : Float)), v3((1.0 : Float), (0.82 : Float), (0.25 : Float)), v3((0.30 : Float), (0.62 : Float), (0.88 : Float)), v3((0.69 : Float), (0.49 : Float), (0.91 : Float))]
}

///|
pub fn lagoon_theme() -> Theme {
  {
    water: {
      shallow_day: v3((0.52 : Float), (0.91 : Float), (0.85 : Float)),
      mid_day: v3((0.17 : Float), (0.74 : Float), (0.71 : Float)),
      deep_day: v3((0.032 : Float), (0.33 : Float), (0.365 : Float)),
      shallow_dusk: v3((0.28 : Float), (0.72 : Float), (0.73 : Float)),
      mid_dusk: v3((0.10 : Float), (0.51 : Float), (0.57 : Float)),
      deep_dusk: v3((0.032 : Float), (0.27 : Float), (0.34 : Float)),
      mid_depth_range: ((0.58 : Float), (1.85 : Float)),
      deep_depth_range: ((1.58 : Float), (3.35 : Float)),
      shallow_alpha: (0.09 : Float),
      deep_alpha: (0.84 : Float),
      alpha_decay: (0.50 : Float),
      shallow_clear_range: ((0.45 : Float), (1.95 : Float)),
      shallow_clear_min: (0.56 : Float),
      wave_glow_strength: (0.045 : Float),
      fresnel_day: (0.03 : Float),
      fresnel_dusk_add: (0.10 : Float),
      sky_reflect_day: hex3(0x4FD8CF),
      sky_reflect_golden: hex3(0xFFC484),
      sky_reflect_twilight: hex3(0xFFA89E),
      sky_reflect_blue_hour: hex3(0x9EA2E4),
      upper_sheen_golden: v3((1.0 : Float), (0.80 : Float), (0.58 : Float)),
      upper_sheen_dusk: v3((1.0 : Float), (0.68 : Float), (0.68 : Float)),
      upper_sheen_strength: (0.30 : Float),
      upper_sheen_max_mix: (0.36 : Float),
    },
    caustics: {
      scale1: (0.42 : Float),
      scale2: (0.53 : Float),
      warp_strength: (1.35 : Float),
      micro_warp_amp: (0.16 : Float),
      filament_width: (0.095 : Float),
      soft_glow_strength: (0.35 : Float),
      patch_min: (0.12 : Float),
      deep_fade_rate: (0.62 : Float),
      max_clamp: (1.2 : Float),
      floor_strength: (0.32 : Float),
      floor_shallow_tint: v3((0.98 : Float), (1.0 : Float), (0.95 : Float)),
      floor_deep_tint: v3((0.50 : Float), (1.0 : Float), (0.95 : Float)),
      day_intensity: (0.65 : Float),
      dusk_intensity: (0.30 : Float),
    },
    floor: {
      roughness: (0.92 : Float),
      sand_light: v3((0.97 : Float), (0.90 : Float), (0.69 : Float)),
      sand_base: v3((0.91 : Float), (0.81 : Float), (0.56 : Float)),
      sand_wet: v3((0.70 : Float), (0.59 : Float), (0.39 : Float)),
      sand_mid: v3((0.32 : Float), (0.66 : Float), (0.58 : Float)),
      sand_deep: v3((0.055 : Float), (0.33 : Float), (0.36 : Float)),
      wet_band_strength: (0.30 : Float),
      mid_depth_range: (-(0.95 : Float), -(2.05 : Float)),
      mid_blend: (0.48 : Float),
      deep_depth_range: (-(1.85 : Float), -(3.45 : Float)),
      deep_blend: (0.84 : Float),
      grass_lush: v3((0.38 : Float), (0.66 : Float), (0.26 : Float)),
      grass_sunny: v3((0.52 : Float), (0.76 : Float), (0.30 : Float)),
      grass_deep: v3((0.26 : Float), (0.50 : Float), (0.21 : Float)),
      rock_slope: v3((0.50 : Float), (0.53 : Float), (0.48 : Float)),
      rock_slope_blend: (0.50 : Float),
    },
    boat: {
      outer_wood: hex3(0xD8944A),
      inner_wood: hex3(0xB56E2D),
      rim: hex3(0xE84D30),
      brass: hex3(0xE6B84C),
      oar_shaft: hex3(0xD29756),
      oar_stripe: hex3(0xE0553A),
      lantern_globe: hex3(0xFFE4A0),
      lantern_emissive: hex3(0xFFA834),
      lantern_light: hex3(0xFFB44C),
      lantern_max_emissive: (3.8 : Float),
      lantern_max_light: (11.5 : Float),
      rower_tunic: hex3(0xF4ECE0),
      rower_vest: hex3(0x3B6E8C),
      rower_skin: hex3(0xF2C29B),
      hat_band: hex3(0xE0553A),
    },
    foam: {
      color: v3((0.97 : Float), (0.995 : Float), (1.0 : Float)),
      alpha_max: (0.86 : Float),
      rock_foam_strength: (0.76 : Float),
      hull_band_outer: (0.095 : Float),
      hull_band_strength: (0.48 : Float),
      bow_strength: (0.60 : Float),
      boat_foam_max: (0.74 : Float),
      pad_contact_color: v3((0.88 : Float), (0.99 : Float), (0.97 : Float)),
      pad_contact_strength: (0.16 : Float),
    },
    wake: {
      ripple_color: v3((0.96 : Float), (1.0 : Float), (1.0 : Float)),
      ripple_alpha_scale: (0.54 : Float),
      ring_strength: (0.92 : Float),
      v_wake_strength: (0.85 : Float),
    },
    morning: {
      bg: hex3(0x6ADBD4),
      fog: hex3(0x5CD2CB),
      sun_color: hex3(0xFFF5DC),
      sun_intensity: (3.10 : Float),
      hemi_sky: hex3(0xB8F4FF),
      hemi_ground: hex3(0xC8A866),
      hemi_intensity: (0.66 : Float),
    },
    golden: {
      bg: hex3(0xF5B482),
      fog: hex3(0xE6A87C),
      sun_color: hex3(0xFFBE6B),
      sun_intensity: (2.95 : Float),
      hemi_sky: hex3(0xFFDDB5),
      hemi_ground: hex3(0xC4986A),
      hemi_intensity: (0.86 : Float),
    },
    twilight: {
      bg: hex3(0xCC88AB),
      fog: hex3(0xBE82A4),
      sun_color: hex3(0xFFA27E),
      sun_intensity: (2.15 : Float),
      hemi_sky: hex3(0xF0CDE0),
      hemi_ground: hex3(0x86B0BE),
      hemi_intensity: (1.24 : Float),
    },
    blue_hour: {
      bg: hex3(0x6B70A8),
      fog: hex3(0x62689E),
      sun_color: hex3(0xF29CBE),
      sun_intensity: (1.55 : Float),
      hemi_sky: hex3(0xB8C6F6),
      hemi_ground: hex3(0x748AA8),
      hemi_intensity: (1.12 : Float),
    },
    sun_start: v3((16.0 : Float), (42.0 : Float), -(26.0 : Float)),
    sun_end: v3(-(26.0 : Float), (16.0 : Float), -(32.0 : Float)),
    fog_near: (125.0 : Float),
    fog_far: (260.0 : Float),
    exposure: (0.96 : Float),
    water_boat_tint: v3((0.18 : Float), (0.40 : Float), (0.46 : Float)),
    water_boat_strength: (0.82 : Float),
    water_pad_tint: v3((0.30 : Float), (0.56 : Float), (0.62 : Float)),
    water_pad_strength: (0.74 : Float),
    lily_stops: [
      hex3(0x96C268),
      hex3(0x7AB550),
      hex3(0x629F44),
      hex3(0x538E3C),
      hex3(0x3E732F),
    ],
    lily_flower_pink: hex3(0xFF9BB5),
    lily_flower_white: hex3(0xFFF1F5),
    lily_flower_center: hex3(0xFFD74C),
    home_pole: hex3(0xB87C42),
    home_flower_center: hex3(0xFFE266),
    home_emblem_bg: hex3(0xFFF8EC),
    frog_body: hex3(0x6CC24A),
    frog_limb: hex3(0x4EA334),
    frog_belly: hex3(0xDAF5A4),
    frog_cheek: hex3(0xFFA6A6),
    frog_ribbon: hex3(0xFFF8EC),
    firefly_outer: v3((1.15 : Float), (0.92 : Float), (0.28 : Float)),
    firefly_core: v3((1.85 : Float), (1.75 : Float), (0.95 : Float)),
    firefly_count: 135,
  }
}