// Frog Ferry HUD / title / end-card, drawn with tycho_2d on top of the 3D
// frame (same composition as examples/general/3d-hud).

///|
fn text(
  canvas : @g2d.Canvas,
  face : @g2d.FontFace,
  s : String,
  x : Float,
  y : Float,
  size : Float,
  color : @g2d.Color,
  bold? : Bool = false,
  align? : @g2d.TextAlign = @g2d.TextAlign::Left,
  width? : Float = (400.0 : Float),
) -> Unit {
  let p = @g2d.ParagraphBuilder::new(
    style=@g2d.ParagraphStyle::new(align=align),
  )
    .add_text(
      s,
      style=@g2d.TextStyle::new(
        font=face,
        font_size=size,
        color=color,
        bold=bold,
      ),
    )
    .build()
  p.layout(width)
  canvas.draw_paragraph(p, @g2d.Point::new(x, y))
}

///|
/// Prefer the platform's smooth Latin UI face (repo convention: examples/fonts)
/// and fall back to the builtin bitmap face when no system font is readable.
fn ui_face() -> @g2d.FontFace {
  match @g2d.FontFace::from_ttf_bytes(@fonts.latin()) {
    Some(f) => f
    None => @g2d.FontFace::builtin()
  }
}

///|
fn panel(
  canvas : @g2d.Canvas,
  x : Float,
  y : Float,
  w : Float,
  h : Float,
  r : Float,
) -> Unit {
  let rr = @g2d.RRect::uniform(@g2d.Rect::new(x, y, w, h), r)
  canvas.draw_rrect(rr, @g2d.Paint::fill(@g2d.Color::from_rgba8(255, 250, 238, a=225)))
  canvas.draw_rrect(rr, @g2d.Paint::stroke(@g2d.Color::from_rgba8(122, 92, 60, a=200), (2.0 : Float)))
}

///|
fn frog_swatch(c : @tmath.Vec3) -> @g2d.Color {
  @g2d.Color::from_rgba8(
    (c.x * (255.0 : Float)).to_int(),
    (c.y * (255.0 : Float)).to_int(),
    (c.z * (255.0 : Float)).to_int(),
    a=255,
  )
}

///|
pub fn build_hud(
  game : Game,
  theme : Theme,
  width : Float,
  height : Float,
) -> @g2d.DisplayList {
  let canvas = @g2d.Canvas::new()
  let face = ui_face()
  let ink = @g2d.Color::from_rgba8(74, 52, 32, a=255)
  let soft = @g2d.Color::from_rgba8(122, 92, 60, a=255)

  if game.state == GameState::Playing || game.state == GameState::Ended {
    // Score panel (top-left).
    panel(canvas, (16.0 : Float), (16.0 : Float), (210.0 : Float), (92.0 : Float), (14.0 : Float))
    text(canvas, face,"SCORE", (32.0 : Float), (26.0 : Float), (13.0 : Float), soft, bold=true)
    text(canvas, face,"\{game.score}", (32.0 : Float), (42.0 : Float), (34.0 : Float), ink, bold=true)
    text(
      canvas,
      face,
      "ferried \{game.frogs_ferried}  /  best chain \{game.best_chain}",
      (32.0 : Float),
      (82.0 : Float),
      (12.0 : Float),
      soft,
    )

    // Day / zen progress bar (top-center).
    let bar_w = (240.0 : Float)
    let bx = width * (0.5 : Float) - bar_w * (0.5 : Float)
    panel(canvas, bx - (12.0 : Float), (16.0 : Float), bar_w + (24.0 : Float), (44.0 : Float), (12.0 : Float))
    let label = if game.mode == GameMode::Day { "DAYLIGHT" } else { "ZEN POND" }
    text(
      canvas,
      face,
      label,
      bx,
      (22.0 : Float),
      (11.0 : Float),
      soft,
      bold=true,
      align=@g2d.TextAlign::Center,
      width=bar_w,
    )
    canvas.draw_rrect(
      @g2d.RRect::uniform(@g2d.Rect::new(bx, (40.0 : Float), bar_w, (10.0 : Float)), (5.0 : Float)),
      @g2d.Paint::fill(@g2d.Color::from_rgba8(214, 196, 168, a=255)),
    )
    let frac = if game.mode == GameMode::Day { game.day_progress } else { (1.0 : Float) }
    canvas.draw_rrect(
      @g2d.RRect::uniform(@g2d.Rect::new(bx, (40.0 : Float), bar_w * frac, (10.0 : Float)), (5.0 : Float)),
      @g2d.Paint::fill(@g2d.Color::from_rgba8(255, 176, 84, a=255)),
    )

    // Frog tower colour bar (top-right), bottom frog at the bottom.
    let colors = game.manager.stack.color_stack()
    let n = colors.length()
    if n > 0 {
      let cell = (22.0 : Float)
      let gap = (4.0 : Float)
      let total_h = fi(n) * (cell + gap)
      let tx = width - (60.0 : Float)
      let ty = (20.0 : Float)
      panel(canvas, tx - (10.0 : Float), ty - (6.0 : Float), cell + (20.0 : Float), total_h + (12.0 : Float), (10.0 : Float))
      for i = 0; i < n; i = i + 1 {
        let c = frog_hat_color(theme, colors[i])
        let yy = ty + total_h - fi(i + 1) * (cell + gap)
        canvas.draw_rrect(
          @g2d.RRect::uniform(@g2d.Rect::new(tx, yy, cell, cell), (6.0 : Float)),
          @g2d.Paint::fill(frog_swatch(c)),
        )
      }
    }

    // Toast (bottom-center).
    if game.toast_timer > (0.0 : Float) && game.toast != "" {
      let alpha = (@tmath.min_f((1.0 : Float), game.toast_timer / (0.4 : Float)) * (235.0 : Float)).to_int()
      let tw = (320.0 : Float)
      let tx = width * (0.5 : Float) - tw * (0.5 : Float)
      let ty = height - (84.0 : Float)
      let rr = @g2d.RRect::uniform(@g2d.Rect::new(tx, ty, tw, (44.0 : Float)), (22.0 : Float))
      canvas.draw_rrect(
        rr,
        @g2d.Paint::fill(
          @g2d.Color::from_rgba8(
            (game.toast_r * (255.0 : Float)).to_int(),
            (game.toast_g * (255.0 : Float)).to_int(),
            (game.toast_b * (255.0 : Float)).to_int(),
            a=alpha,
          ),
        ),
      )
      text(
        canvas,
        face,
        game.toast,
        tx,
        ty + (12.0 : Float),
        (16.0 : Float),
        @g2d.Color::from_rgba8(255, 255, 255, a=alpha),
        bold=true,
        align=@g2d.TextAlign::Center,
        width=tw,
      )
    }
  }

  if game.state == GameState::Title {
    canvas.draw_rect(
      @g2d.Rect::new((0.0 : Float), (0.0 : Float), width, height),
      @g2d.Paint::fill(@g2d.Color::from_rgba8(20, 40, 44, a=120)),
    )
    let cw = (460.0 : Float)
    let cx = width * (0.5 : Float) - cw * (0.5 : Float)
    let cy = height * (0.5 : Float) - (130.0 : Float)
    panel(canvas, cx, cy, cw, (260.0 : Float), (22.0 : Float))
    text(
      canvas,
      face,
      "FROG FERRY",
      cx,
      cy + (34.0 : Float),
      (44.0 : Float),
      ink,
      bold=true,
      align=@g2d.TextAlign::Center,
      width=cw,
    )
    text(
      canvas,
      face,
      "Row the pond. Stack the frogs. Ferry them home.",
      cx,
      cy + (96.0 : Float),
      (15.0 : Float),
      soft,
      align=@g2d.TextAlign::Center,
      width=cw,
    )
    text(
      canvas,
      face,
      "WASD / arrows to row / wheel to zoom",
      cx,
      cy + (132.0 : Float),
      (13.0 : Float),
      soft,
      align=@g2d.TextAlign::Center,
      width=cw,
    )
    text(
      canvas,
      face,
      "Match each frog's hat to its home flower.",
      cx,
      cy + (156.0 : Float),
      (13.0 : Float),
      soft,
      align=@g2d.TextAlign::Center,
      width=cw,
    )
    text(
      canvas,
      face,
      "Press SPACE or click to set off",
      cx,
      cy + (200.0 : Float),
      (17.0 : Float),
      @g2d.Color::from_rgba8(224, 85, 58, a=255),
      bold=true,
      align=@g2d.TextAlign::Center,
      width=cw,
    )
  }

  if game.state == GameState::Ended {
    canvas.draw_rect(
      @g2d.Rect::new((0.0 : Float), (0.0 : Float), width, height),
      @g2d.Paint::fill(@g2d.Color::from_rgba8(20, 40, 44, a=140)),
    )
    let cw = (420.0 : Float)
    let cx = width * (0.5 : Float) - cw * (0.5 : Float)
    let cy = height * (0.5 : Float) - (150.0 : Float)
    panel(canvas, cx, cy, cw, (300.0 : Float), (22.0 : Float))
    text(
      canvas,
      face,
      "SUNSET ON THE POND",
      cx,
      cy + (30.0 : Float),
      (28.0 : Float),
      ink,
      bold=true,
      align=@g2d.TextAlign::Center,
      width=cw,
    )
    text(
      canvas,
      face,
      "\{game.score}",
      cx,
      cy + (70.0 : Float),
      (52.0 : Float),
      @g2d.Color::from_rgba8(224, 85, 58, a=255),
      bold=true,
      align=@g2d.TextAlign::Center,
      width=cw,
    )
    text(
      canvas,
      face,
      "points",
      cx,
      cy + (128.0 : Float),
      (14.0 : Float),
      soft,
      align=@g2d.TextAlign::Center,
      width=cw,
    )
    text(
      canvas,
      face,
      "ferried \{game.frogs_ferried}   /   tallest tower \{game.tallest_stack}",
      cx,
      cy + (168.0 : Float),
      (15.0 : Float),
      ink,
      align=@g2d.TextAlign::Center,
      width=cw,
    )
    text(
      canvas,
      face,
      "best chain \{game.best_chain}   /   best score \{game.best_score}",
      cx,
      cy + (194.0 : Float),
      (15.0 : Float),
      ink,
      align=@g2d.TextAlign::Center,
      width=cw,
    )
    text(
      canvas,
      face,
      "Press SPACE or click to row again",
      cx,
      cy + (244.0 : Float),
      (16.0 : Float),
      @g2d.Color::from_rgba8(224, 85, 58, a=255),
      bold=true,
      align=@g2d.TextAlign::Center,
      width=cw,
    )
  }

  canvas.finish()
}