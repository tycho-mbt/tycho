#!/usr/bin/env python3
"""HarfBuzz reference shaper.

Uses python uharfbuzz when available; otherwise calls libharfbuzz.so.0 through
ctypes. This is a development/CI reference only, never a runtime dependency.

Usage: hb-reference.py <font.ttf> <text> [size_px]
"""
import ctypes
import ctypes.util
import json
import sys


class HbGlyphInfo(ctypes.Structure):
    _fields_ = [
        ("codepoint", ctypes.c_uint32),
        ("mask", ctypes.c_uint32),
        ("cluster", ctypes.c_uint32),
        ("var1", ctypes.c_uint32),
        ("var2", ctypes.c_uint32),
    ]


class HbGlyphPosition(ctypes.Structure):
    _fields_ = [
        ("x_advance", ctypes.c_int32),
        ("y_advance", ctypes.c_int32),
        ("x_offset", ctypes.c_int32),
        ("y_offset", ctypes.c_int32),
        ("var", ctypes.c_int32),
    ]


class HbVariation(ctypes.Structure):
    _fields_ = [("tag", ctypes.c_uint32), ("value", ctypes.c_float)]


class HbFeature(ctypes.Structure):
    _fields_ = [
        ("tag", ctypes.c_uint32),
        ("value", ctypes.c_uint32),
        ("start", ctypes.c_uint),
        ("end", ctypes.c_uint),
    ]


def parse_features(spec):
    """Parse 'tag=value,tag=value' into an ordered dict (value defaults to 1)."""
    out = {}
    if not spec:
        return out
    for part in spec.split(","):
        if not part:
            continue
        if "=" in part:
            tag, val = part.split("=", 1)
            out[tag] = int(val)
        else:
            out[part] = 1
    return out


def shape_ctypes(font_path, text, size, wght=None, features=None):
    lib_name = ctypes.util.find_library("harfbuzz") or "libharfbuzz.so.0"
    hb = ctypes.CDLL(lib_name)
    hb.hb_blob_create_from_file.argtypes = [ctypes.c_char_p]
    hb.hb_blob_create_from_file.restype = ctypes.c_void_p
    hb.hb_face_create.argtypes = [ctypes.c_void_p, ctypes.c_uint]
    hb.hb_face_create.restype = ctypes.c_void_p
    hb.hb_font_create.argtypes = [ctypes.c_void_p]
    hb.hb_font_create.restype = ctypes.c_void_p
    hb.hb_font_set_scale.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
    hb.hb_font_set_variations.argtypes = [
        ctypes.c_void_p,
        ctypes.POINTER(HbVariation),
        ctypes.c_uint,
    ]
    hb.hb_buffer_create.restype = ctypes.c_void_p
    hb.hb_buffer_add_utf8.argtypes = [
        ctypes.c_void_p,
        ctypes.c_char_p,
        ctypes.c_int,
        ctypes.c_uint,
        ctypes.c_int,
    ]
    hb.hb_buffer_guess_segment_properties.argtypes = [ctypes.c_void_p]
    hb.hb_shape.argtypes = [
        ctypes.c_void_p,
        ctypes.c_void_p,
        ctypes.c_void_p,
        ctypes.c_uint,
    ]
    hb.hb_buffer_get_glyph_infos.argtypes = [
        ctypes.c_void_p,
        ctypes.POINTER(ctypes.c_uint),
    ]
    hb.hb_buffer_get_glyph_infos.restype = ctypes.POINTER(HbGlyphInfo)
    hb.hb_buffer_get_glyph_positions.argtypes = [
        ctypes.c_void_p,
        ctypes.POINTER(ctypes.c_uint),
    ]
    hb.hb_buffer_get_glyph_positions.restype = ctypes.POINTER(HbGlyphPosition)
    hb.hb_buffer_destroy.argtypes = [ctypes.c_void_p]
    hb.hb_font_destroy.argtypes = [ctypes.c_void_p]
    hb.hb_face_destroy.argtypes = [ctypes.c_void_p]
    hb.hb_blob_destroy.argtypes = [ctypes.c_void_p]

    blob = hb.hb_blob_create_from_file(font_path.encode())
    face = hb.hb_face_create(blob, 0)
    font = hb.hb_font_create(face)
    if wght is not None:
        var = HbVariation(int.from_bytes(b"wght", "big"), float(wght))
        hb.hb_font_set_variations(font, ctypes.byref(var), 1)
    scale = int(size * 64)
    hb.hb_font_set_scale(font, scale, scale)
    buf = hb.hb_buffer_create()
    data = text.encode("utf-8")
    hb.hb_buffer_add_utf8(buf, data, -1, 0, -1)
    hb.hb_buffer_guess_segment_properties(buf)
    feats = features or {}
    feat_arr = (HbFeature * len(feats))()
    for i, (tag, val) in enumerate(feats.items()):
        feat_arr[i].tag = int.from_bytes(tag.encode("ascii")[:4].ljust(4, b" "), "big")
        feat_arr[i].value = val
        feat_arr[i].start = 0
        feat_arr[i].end = 0xFFFFFFFF
    hb.hb_shape(font, buf, feat_arr, len(feats))
    n = ctypes.c_uint(0)
    infos = hb.hb_buffer_get_glyph_infos(buf, ctypes.byref(n))
    positions = hb.hb_buffer_get_glyph_positions(buf, ctypes.byref(n))
    total = n.value
    glyphs = []
    x = 0.0
    for i in range(total):
        info = infos[i]
        pos = positions[i]
        adv = pos.x_advance / 64.0
        glyphs.append(
            {
                "gid": int(info.codepoint),
                "cluster": int(info.cluster),
                "advance": adv,
                "x": x,
                "x_offset": pos.x_offset / 64.0,
                "y_offset": pos.y_offset / 64.0,
            }
        )
        x += adv
    hb.hb_buffer_destroy(buf)
    hb.hb_font_destroy(font)
    hb.hb_face_destroy(face)
    hb.hb_blob_destroy(blob)
    return glyphs


def shape_uharfbuzz(font_path, text, size, wght=None, features=None):
    import uharfbuzz as hb

    blob = hb.Blob.from_file_path(font_path)
    face = hb.Face(blob)
    font = hb.Font(face)
    if wght is not None:
        font.set_variations({"wght": float(wght)})
    font.scale = (size * 64, size * 64)
    buf = hb.Buffer()
    buf.add_str(text)
    buf.guess_segment_properties()
    hb.shape(font, buf, features or {})
    glyphs = []
    x = 0.0
    for info, pos in zip(buf.glyph_infos, buf.glyph_positions):
        adv = pos.x_advance / 64.0
        glyphs.append(
            {
                "gid": info.codepoint,
                "cluster": info.cluster,
                "advance": adv,
                "x": x,
                "x_offset": pos.x_offset / 64.0,
                "y_offset": pos.y_offset / 64.0,
            }
        )
        x += adv
    return glyphs


def main():
    if len(sys.argv) < 3:
        print("usage: hb-reference.py <font.ttf> <text> [size_px]", file=sys.stderr)
        sys.exit(2)
    font_path = sys.argv[1]
    text = sys.argv[2]
    size = float(sys.argv[3]) if len(sys.argv) >= 4 else 48.0
    wght = float(sys.argv[4]) if len(sys.argv) >= 5 and sys.argv[4] else None
    features = parse_features(sys.argv[5]) if len(sys.argv) >= 6 else {}
    try:
        glyphs = shape_uharfbuzz(font_path, text, size, wght, features)
        backend = "uharfbuzz"
    except Exception:
        glyphs = shape_ctypes(font_path, text, size, wght, features)
        backend = "ctypes"
    print(
        json.dumps(
            {
                "backend": backend,
                "font": font_path,
                "text": text,
                "wght": wght,
                "size": size,
                "glyphs": glyphs,
            },
            ensure_ascii=False,
            separators=(",", ":"),
        )
    )


if __name__ == "__main__":
    main()
