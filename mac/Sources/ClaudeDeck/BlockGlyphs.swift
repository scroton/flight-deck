// mac/Sources/ClaudeDeck/BlockGlyphs.swift — BLOCK ELEMENTS (U+2580-259F) drawn as shapes, never as the font's glyphs
// (audit package M03; the row was missing from windows/PARITY.md's list and is added to both).
// The cell is split on whole pixels and each block fills its part of the cell EDGE TO EDGE in the cell's colour (dim
// included); a shade is that colour at 25 / 50 / 75 % over the cell's background; neighbours join with no seam. Claude
// Code's "[bar] 77% context" is the reason (2026-11-19): a font's full block and its shades came out as similar
// light-grey hatching.
// HOW: the renderer marks such a cell with `BlockGlyphs.instanceFlag` and puts the code point in the instance's `pad`;
// the fragment shader (`msl` below, spliced into TerminalRenderer.shaderSource) computes the coverage per pixel.
// `parts` is the same geometry as plain rectangles: the reference the shader is written against, and what the test
// driver's `dump block` prints.
// Windows counterpart: drawBlock / drawBox in windows/src/termview.hpp (the numbers are its numbers).
// UNBUILT, UNTESTED (written on Windows; no Swift toolchain, no Metal).
import Foundation

enum BlockGlyphs {
  static let instanceFlag: UInt32 = 128

  static func isBlock(_ ch: UInt32) -> Bool { ch >= 0x2580 && ch <= 0x259F }

  /// one filled box of the cell, pixels from its top-left corner, [x0, x1) x [y0, y1); `alpha` = how much of the foreground over the background
  struct Part: Equatable { var x0: Int, y0: Int, x1: Int, y1: Int; var alpha: Float }

  /// The shapes of one block element in a cell of w x h whole pixels. Empty for anything that is not one.
  static func parts(_ ch: UInt32, w: Int, h: Int) -> [Part] {
    guard isBlock(ch), w > 0, h > 0 else { return [] }
    func rnd(_ v: Float) -> Int { Int(v.rounded()) }                       // half away from zero, as std::round and MSL round
    func eighth(_ size: Int, _ k: Int) -> Int { rnd(Float(size * k) / 8) }
    let xm = rnd(Float(w) / 2), ym = rnd(Float(h) / 2)
    var out: [Part] = []
    func box(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ alpha: Float = 1) { if c > a && d > b { out.append(Part(x0: a, y0: b, x1: c, y1: d, alpha: alpha)) } }
    switch ch {
    case 0x2580: box(0, 0, w, ym)                                                       // ▀ upper half
    case 0x2581...0x2588: box(0, h - eighth(h, Int(ch - 0x2580)), w, h)                 // ▁..█ lower eighths
    case 0x2589...0x258F: box(0, 0, eighth(w, Int(0x2590 - ch)), h)                     // ▉..▏ left eighths
    case 0x2590: box(xm, 0, w, h)                                                       // ▐ right half
    case 0x2591...0x2593: box(0, 0, w, h, 0.25 * Float(ch - 0x2590))                    // ░ ▒ ▓
    case 0x2594: box(0, 0, w, eighth(h, 1))                                             // ▔ upper eighth
    case 0x2595: box(w - eighth(w, 1), 0, w, h)                                         // ▕ right eighth
    default:                                                                            // ▖▗▘▙▚▛▜▝▞▟: bits 1 upper-left, 2 upper-right, 4 lower-left, 8 lower-right
      let q = quadrants[Int(ch - 0x2596)]
      if q & 1 != 0 { box(0, 0, xm, ym) }
      if q & 2 != 0 { box(xm, 0, w, ym) }
      if q & 4 != 0 { box(0, ym, xm, h) }
      if q & 8 != 0 { box(xm, ym, w, h) }
    }
    return out
  }
  static let quadrants: [UInt8] = [4, 8, 1, 1 | 4 | 8, 1 | 8, 1 | 2 | 4, 1 | 2 | 8, 2, 2 | 4, 2 | 4 | 8]

  /// Metal Shading Language: the coverage (0...1) of the foreground at pixel `p` (from the cell's top-left, at a pixel's
  /// centre: x + 0.5) of a cell of `s` pixels. Spliced into the shader before `cell_vertex`; the fragment mixes bg -> fg by it.
  static let msl = """
  static bool in_box(float2 p, float a, float b, float c, float d) { return p.x >= a && p.x < c && p.y >= b && p.y < d; }
  static float block_cover(uint ch, float2 p, float2 s) {
    float xm = round(s.x * 0.5), ym = round(s.y * 0.5);
    if (ch == 0x2580u) return in_box(p, 0.0, 0.0, s.x, ym) ? 1.0 : 0.0;
    if (ch >= 0x2581u && ch <= 0x2588u) return in_box(p, 0.0, s.y - round(s.y * float(ch - 0x2580u) / 8.0), s.x, s.y) ? 1.0 : 0.0;
    if (ch >= 0x2589u && ch <= 0x258Fu) return in_box(p, 0.0, 0.0, round(s.x * float(0x2590u - ch) / 8.0), s.y) ? 1.0 : 0.0;
    if (ch == 0x2590u) return in_box(p, xm, 0.0, s.x, s.y) ? 1.0 : 0.0;
    if (ch >= 0x2591u && ch <= 0x2593u) return 0.25 * float(ch - 0x2590u);
    if (ch == 0x2594u) return in_box(p, 0.0, 0.0, s.x, round(s.y / 8.0)) ? 1.0 : 0.0;
    if (ch == 0x2595u) return in_box(p, s.x - round(s.x / 8.0), 0.0, s.x, s.y) ? 1.0 : 0.0;
    uint q = 0u;
    switch (ch - 0x2596u) { case 0u: q = 4u; break; case 1u: q = 8u; break; case 2u: q = 1u; break; case 3u: q = 13u; break; case 4u: q = 9u; break;
                            case 5u: q = 7u; break; case 6u: q = 11u; break; case 7u: q = 2u; break; case 8u: q = 6u; break; default: q = 14u; break; }
    if ((q & 1u) != 0u && in_box(p, 0.0, 0.0, xm, ym)) return 1.0;
    if ((q & 2u) != 0u && in_box(p, xm, 0.0, s.x, ym)) return 1.0;
    if ((q & 4u) != 0u && in_box(p, 0.0, ym, xm, s.y)) return 1.0;
    if ((q & 8u) != 0u && in_box(p, xm, ym, s.x, s.y)) return 1.0;
    return 0.0;
  }
  """
}
