#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Mèo khinh đời - desktop pet overlay cho Linux (Python 3 + GTK3 + cairo).

  python3 cat_linux.py                 chạy thật
  python3 cat_linux.py --demo          hành vi và thoại chạy nhanh
  python3 cat_linux.py --png out.png   vẽ các tư thế ra ảnh rồi thoát
  python3 cat_linux.py --install-autostart

Cần X11 / XWayland (script tự đặt GDK_BACKEND=x11).
Thoại: mèo không nói linh tinh. ~15 phút một lần nó gửi (giờ + tiêu đề cửa sổ đang focus) lên
server (địa chỉ + token nhập ở hộp thoại lần đầu chạy) (xem server/cat_server.py) để GPT sinh một câu. Không đặt biến = mèo câm.
"""
import os

os.environ["GDK_BACKEND"] = "x11"          # overlay click-through cần X11/XWayland

import argparse
import collections
import datetime
import json
import math
import random
import subprocess
import sys
import threading
import time
import urllib.request

import cairo
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("Pango", "1.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import Gdk, GLib, Gtk, Pango, PangoCairo  # noqa: E402

try:
    gi.require_version("GdkX11", "3.0")
    from gi.repository import GdkX11  # noqa: E402,F401
except (ValueError, ImportError):
    GdkX11 = None
try:
    gi.require_version("Wnck", "3.0")
    from gi.repository import Wnck  # noqa: E402
except (ValueError, ImportError):
    Wnck = None

TAU = math.tau
DEBUG = bool(os.environ.get("CAT_DEBUG"))

# ----------------------------------------------------------------------------
# Hằng số
# ----------------------------------------------------------------------------
WIN_W, WIN_H = 320, 240          # cửa sổ nhỏ: mèo + bong bóng
FEET_PAD = 6                     # chân mèo cách đáy cửa sổ bao nhiêu px
CAT_HALF_W = 56                  # hitbox mèo (vuốt ve / kéo thả): vùng duy nhất không xuyên
CAT_TOP = WIN_H - 118
BUB_BOTTOM = WIN_H - 124         # đáy bong bóng (đuôi bong bóng chỉ xuống đầu mèo)
BUB_TEXT_W = 230
MARGIN = 60                      # mèo không đi sát mép hơn thế

# ----------------------------------------------------------------------------
# Bảng màu lông
# ----------------------------------------------------------------------------


def rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4))


def _pal(**kw):
    out = {}
    for k, v in kw.items():
        out[k] = rgb(v) if isinstance(v, str) and v.startswith("#") else v
    return out


ORANGE_P, BLACK_P = "#f0953a", "#34302f"
PALETTES = {
    "cam": _pal(name="Cam", fur="#f6a850", shade="#dc8630", belly="#ffe6c4", line="#6e3b18",
                inner="#ff9fb2", leg="#f6a850", tail="#f6a850", stripe="#dc8630", eye="#8fc43c",
                iris=None, patches=None),
    "den": _pal(name="Đen", fur="#3a3a44", shade="#2a2a32", belly="#50505c", line="#15151a",
                inner="#d98aa0", leg="#3a3a44", tail="#3a3a44", stripe=None, eye="#ffc928",
                iris=None, patches=None),
    "xam": _pal(name="Xám", fur="#a3acb6", shade="#818a95", belly="#dde3e8", line="#40474f",
                inner="#f2a6b6", leg="#a3acb6", tail="#a3acb6", stripe="#818a95", eye="#5fb4e0",
                iris=None, patches=None),
    "tam": _pal(name="Tam thể", fur="#fbf6ee", shade="#e5dccf", belly="#fffaf3", line="#5c3d24",
                inner="#ffa5b5", leg="#fbf6ee", tail=ORANGE_P, stripe=None, eye="#d9a020",
                iris=None,
                patches={
                    "body": [(rgb(ORANGE_P), .25, .30, .30), (rgb(BLACK_P), .80, .25, .26),
                             (rgb(ORANGE_P), .60, .95, .22)],
                    "head": [(rgb(BLACK_P), .08, .12, .34), (rgb(ORANGE_P), .95, .20, .30)],
                }),
}
COAT_ORDER = ["cam", "den", "xam", "tam"]

# ----------------------------------------------------------------------------
# Mèo không có câu thoại nào viết sẵn: mọi lời nói đến từ server (xem ask_server).
# ----------------------------------------------------------------------------
WEEKDAYS = ["thứ Hai", "thứ Ba", "thứ Tư", "thứ Năm", "thứ Sáu", "thứ Bảy", "Chủ nhật"]

# ----------------------------------------------------------------------------
# Vẽ mèo bằng cairo (thuần cairo, không cần cửa sổ)
# ----------------------------------------------------------------------------


def col(cr, c, a=1.0):
    cr.set_source_rgba(c[0], c[1], c[2], a)


def ell(cr, x, y, rx, ry):
    cr.save()
    cr.translate(x, y)
    cr.scale(rx, ry)
    cr.new_sub_path()
    cr.arc(0, 0, 1, 0, TAU)
    cr.restore()


def poly(cr, pts):
    cr.move_to(*pts[0])
    for p in pts[1:]:
        cr.line_to(*p)
    cr.close_path()


def shape(cr, pal, build, kind=None, fill=None, lw=2.4):
    """Tô lông (mảng màu tam thể + đổ bóng) rồi viền. build(cr) dựng path."""
    build(cr)
    col(cr, fill or pal["fur"])
    cr.fill()
    if kind and fill is None:
        build(cr)
        x1, y1, x2, y2 = cr.path_extents()
        cr.save()
        cr.clip()
        w, h = x2 - x1, y2 - y1
        for c, fx, fy, fr in (pal["patches"] or {}).get(kind, []):
            col(cr, c)
            ell(cr, x1 + fx * w, y1 + fy * h, fr * w, fr * h)
            cr.fill()
        # bóng: sáng ở trên, tối dần xuống dưới -> có khối, bớt phẳng
        g = cairo.LinearGradient(0, y1, 0, y2)
        g.add_color_stop_rgba(0, 1, 1, 1, 0.20)
        g.add_color_stop_rgba(0.45, 1, 1, 1, 0.0)
        g.add_color_stop_rgba(1, *pal["shade"], 0.55)
        cr.set_source(g)
        cr.rectangle(x1, y1, w, h)
        cr.fill()
        cr.restore()
    build(cr)
    col(cr, pal["line"])
    cr.set_line_width(lw)
    cr.set_line_join(cairo.LINE_JOIN_ROUND)
    cr.stroke()


def tube(cr, pal, build, w, fill):
    """Đuôi / chân: nét dày bo tròn có viền."""
    cr.set_line_cap(cairo.LINE_CAP_ROUND)
    for c, ww in ((pal["line"], w + 4.6), (fill, w)):
        build(cr)
        col(cr, c)
        cr.set_line_width(ww)
        cr.stroke()


def heart(cr, x, y, s):
    cr.move_to(x, y + s)
    cr.curve_to(x - 1.3 * s, y - 0.1 * s, x - 0.6 * s, y - 0.95 * s, x, y - 0.35 * s)
    cr.curve_to(x + 0.6 * s, y - 0.95 * s, x + 1.3 * s, y - 0.1 * s, x, y + s)
    cr.close_path()


def eye(cr, pal, ex, ey, side, kind, look):
    """side: -1 mắt trái, +1 mắt phải. kind: normal(láo)|closed|happy|yawn|shock|grumpy."""
    lx, ly = look
    line = pal["line"]
    cr.set_line_cap(cairo.LINE_CAP_ROUND)
    if kind == "closed":
        cr.new_path()
        cr.arc(ex, ey - 2, 4.6, 0.2 * math.pi, 0.8 * math.pi)
        col(cr, line)
        cr.set_line_width(2.2)
        cr.stroke()
        return
    if kind == "happy":
        cr.new_path()
        cr.arc(ex, ey + 3, 4.8, math.pi * 1.1, math.pi * 1.9)
        col(cr, line)
        cr.set_line_width(2.4)
        cr.stroke()
        return
    if kind == "yawn":
        cr.new_path()
        cr.move_to(ex + side * 3.5, ey - 3.5)
        cr.line_to(ex - side * 3, ey)
        cr.line_to(ex + side * 3.5, ey + 3.5)
        col(cr, line)
        cr.set_line_width(2.2)
        cr.set_line_join(cairo.LINE_JOIN_ROUND)
        cr.stroke()
        return
    big = kind == "shock"
    rx, ry = (7.6, 8.8) if big else (7.0, 8.0)
    ox, oy = lx * 1.6, ly * 1.3
    cx, cy = ex + ox, ey + oy
    # tròng trắng mờ + mống mắt màu + con ngươi khe dọc
    ell(cr, ex, ey, rx + 1.2, ry + 1.2)
    col(cr, (0.97, 0.96, 0.9))
    cr.fill()
    ell(cr, cx, cy, rx, ry)
    gr = cairo.RadialGradient(cx, cy - ry * .5, 0.5, cx, cy, ry)
    gr.add_color_stop_rgb(0, *[min(1, c + 0.25) for c in pal["eye"]])
    gr.add_color_stop_rgb(1, *[c * 0.72 for c in pal["eye"]])
    cr.set_source(gr)
    cr.fill()
    ell(cr, cx, cy + 0.6, 4.6 if not big else 3.0, ry - 1.6)   # ngươi tròn bự -> mắt ướt, hiền
    cr.set_source_rgb(0.07, 0.06, 0.08)
    cr.fill()
    ell(cr, ex, ey, rx + 1.2, ry + 1.2)
    col(cr, line)
    cr.set_line_width(1.2)
    cr.stroke()
    col(cr, (1, 1, 1), 1.0)
    ell(cr, cx - 2.4, cy - 3.2, 2.9, 2.9)       # điểm sáng lớn
    cr.fill()
    ell(cr, cx + 2.6, cy + 3.0, 1.5, 1.5)       # điểm sáng nhỏ
    cr.fill()


def face(cr, pal, cx, cy, mood, look=(0, 0), spread=11.0, openness=0.0, tongue=False, profile=False):
    """Mặt: mắt, mõm, mũi, miệng nhếch, râu. mood điều khiển kiểu mắt lẫn kiểu miệng."""
    eyekind = {"normal": "normal", "blink": "closed", "sleep": "closed", "happy": "happy",
               "yawn": "yawn", "shock": "shock", "grumpy": "grumpy", "lick": "closed"}[mood]
    if mood in ("happy", "lick", "normal", "blink"):  # má hồng
        for s in (-1, 1):
            if profile and s < 0:
                continue                                    # nhìn ngang: má xa bị đầu che
            ell(cr, cx + s * (spread + (-3.5 if profile else 6)), cy + 8, 5.6 if profile else 6.2, 3.6)
            col(cr, (1, 0.42, 0.55), 0.5)
            cr.fill()
    for s in (-1, 1):
        eye(cr, pal, cx + s * spread, cy, s, eyekind, look)
    # mõm: hai múi râu sáng màu
    for s in (-1, 1):
        ell(cr, cx + s * 4.8, cy + 12, 6.2, 4.6)
        col(cr, pal["belly"], 0.95)
        cr.fill()
        col(cr, pal["line"], 0.35)
        for dx, dy in ((2.5, 11), (5.5, 12.5), (3.5, 14.2)):
            ell(cr, cx + s * dx * 1.2, cy + dy, 0.6, 0.6)
            cr.fill()
    # râu
    col(cr, pal["line"], 0.4)
    cr.set_line_width(0.9)
    for s in ((1,) if profile else (-1, 1)):
        for k in (-1, 1):
            cr.move_to(cx + s * (spread + 7), cy + 10 + k * 2)
            cr.line_to(cx + s * (spread + (14 if profile else 19)), cy + 8 + k * 5)
            cr.stroke()
    # mũi
    poly(cr, [(cx - 3.4, cy + 7), (cx + 3.4, cy + 7), (cx, cy + 10.6)])
    col(cr, pal["inner"])
    cr.fill_preserve()
    col(cr, pal["line"])
    cr.set_line_width(1.1)
    cr.set_line_join(cairo.LINE_JOIN_ROUND)
    cr.stroke()
    # miệng
    col(cr, pal["line"])
    cr.set_line_width(1.7)
    cr.set_line_cap(cairo.LINE_CAP_ROUND)
    if mood == "yawn" and openness > 0.05:
        ell(cr, cx, cy + 15, 6.5, 2 + 8.5 * openness)
        cr.set_source_rgb(0.48, 0.13, 0.19)
        cr.fill()
        ell(cr, cx, cy + 15 + 5.5 * openness, 4.2, 2.6 * openness + 0.1)
        col(cr, (1, 0.56, 0.64))
        cr.fill()
    elif mood == "shock":
        ell(cr, cx, cy + 14.5, 2.6, 3.2)
        col(cr, (0.48, 0.13, 0.19))
        cr.fill()
    elif mood == "grumpy":
        cr.move_to(cx - 5, cy + 15.5)
        cr.line_to(cx + 4, cy + 15.5)
        cr.stroke()
    else:
        cr.move_to(cx, cy + 10.6)
        cr.line_to(cx, cy + 12.4)
        cr.stroke()
        for sd in (-1, 1):                              # miệng chữ w bé xíu
            cr.new_path()
            cr.arc(cx + sd * 2.8, cy + 12.2, 2.8, 0.08 * math.pi, 0.92 * math.pi)
            cr.stroke()
        if tongue:
            ell(cr, cx + 2, cy + 17, 2.6, 3.2)
            col(cr, (1, 0.56, 0.64))
            cr.fill()


def cheek_tufts(cr, pal, hx, hy, rx, ry):
    """Túm lông hai bên má (vẽ trước đầu để đầu che phần gốc)."""
    for s in (-1, 1):
        def build(c, s=s):
            poly(c, [(hx + s * (rx - 6), hy + ry * .15), (hx + s * (rx + 2.5), hy + ry * .38),
                     (hx + s * (rx - 1), hy + ry * .52), (hx + s * (rx + 3), hy + ry * .70),
                     (hx + s * (rx - 5), hy + ry * .78), (hx + s * (rx - 12), hy + ry * .5)])
        shape(cr, pal, build, fill=pal["fur"], lw=2.0)


def ears(cr, pal, hx, hy, sx=1.0, tilt=0.0):
    """Hai tai tam giác bo tròn gắn vào đầu có tâm (hx, hy)."""
    for s in (-1, 1):
        def outer(c, s=s):
            c.move_to(hx + s * 27 * sx, hy - 2)
            c.curve_to(hx + s * 31 * sx, hy - 14, hx + s * 30 * sx, hy - 28 + tilt * s,
                       hx + s * 23 * sx, hy - 29 + tilt * s)
            c.curve_to(hx + s * 16 * sx, hy - 30 + tilt * s, hx + s * 9 * sx, hy - 22, hx + s * 4 * sx, hy - 16)
            c.close_path()
        shape(cr, pal, outer, lw=2.4)
        cr.move_to(hx + s * 23 * sx, hy - 8)
        cr.curve_to(hx + s * 26 * sx, hy - 15, hx + s * 25 * sx, hy - 23 + tilt * s,
                    hx + s * 21 * sx, hy - 24 + tilt * s)
        cr.curve_to(hx + s * 17 * sx, hy - 25 + tilt * s, hx + s * 12 * sx, hy - 20, hx + s * 9 * sx, hy - 15)
        cr.close_path()
        col(cr, pal["inner"])
        cr.fill()


def forehead_stripes(cr, pal, hx, hy):
    if not pal["stripe"]:
        return
    col(cr, pal["stripe"])
    cr.set_line_width(2.4)
    cr.set_line_cap(cairo.LINE_CAP_ROUND)
    for dx in (-6, 0, 6):
        cr.move_to(hx + dx, hy - 21)
        cr.line_to(hx + dx * 0.8, hy - 13 - (3 if dx == 0 else 0))
        cr.stroke()


HEAD_K = 1.2      # đầu to hơn thân -> dáng chibi


def head_begin(cr, cx, cy, chin=20.0, k=HEAD_K):
    """Phóng to cụm đầu quanh cằm (cx, cy+chin) để đầu nở lên trên/ngang, cằm giữ nguyên."""
    cr.save()
    cr.translate(cx, cy + chin)
    cr.scale(k, k)
    cr.translate(-cx, -(cy + chin))


def draw_side(cr, pal, t, pose, look):
    """Mèo nhìn ngang (đi / giật mình / nhảy). Mặt quay về +x."""
    walking = pose == "walk"
    startle = pose == "startle"
    ph = t * 9.0
    bob = abs(math.sin(ph)) * 3.4 if walking else 0.0        # nhún nhảy tung tăng
    step2 = math.sin(ph * 2) if walking else 0.0
    sway = math.sin(t * (6.0 if walking else 3.2)) * (13 if walking else 9)   # đuôi ngoe nguẩy
    by = -44 if startle else -35 - bob
    hy = -62 if startle else -54 - bob

    def leg_target(hip_x, off):
        if walking:
            return hip_x + math.sin(ph + off) * 10, -4 - max(0.0, math.cos(ph + off)) * 7
        if startle:
            return hip_x + (3 if off < 2 else -3), -4
        if pose == "jump":
            return (hip_x + 15, -16) if hip_x > 0 else (hip_x - 15, -12)
        return hip_x, -4

    legs = [(-22, 0.0, False), (-11, math.pi, True), (8, math.pi, True), (19, 0.0, False)]

    def draw_leg(hx, off, far):
        px, py = leg_target(hx, off)
        hip_y = by + 10
        fill = pal["shade"] if far and pal["name"] != "Tam thể" else pal["leg"]
        tube(cr, pal, lambda c: (c.move_to(hx, hip_y), c.line_to(px, py)), 11, fill)
        ell(cr, px + 1.5, py, 7.2, 5.4)
        col(cr, pal["belly"] if pal["name"] != "Đen" else pal["fur"])
        cr.fill_preserve()
        col(cr, pal["line"])
        cr.set_line_width(1.8)
        cr.stroke()

    # đuôi (phía sau)
    def tail_path(c):
        if startle:                                   # xù lông, dựng đứng
            c.move_to(-36, by)
            c.curve_to(-52, by - 14, -44, by - 40, -40, by - 54)
        else:
            c.move_to(-36, by + 2)
            c.curve_to(-58, by + 2, -62, by - 32 + sway * .4, -46 + sway * .3, by - 44 + sway)
    tube(cr, pal, tail_path, 13 if startle else 8.5, pal["tail"])

    for hx, off, far in legs:                         # chân xa
        if far:
            draw_leg(hx, off, far)

    def body(c):
        ell(c, -6, by, 30 if startle else 31 + step2 * 1.2, 27 if startle else 21 - step2 * 1.2)
    shape(cr, pal, body, "body")
    if pal["stripe"]:                                 # sọc lưng
        col(cr, pal["stripe"])
        cr.set_line_width(3)
        cr.set_line_cap(cairo.LINE_CAP_ROUND)
        for dx in (-22, -10, 2):
            cr.move_to(dx, by - 20)
            cr.line_to(dx + 2, by - 11)
            cr.stroke()
    if startle:                                       # lông dựng
        col(cr, pal["line"])
        cr.set_line_width(1.8)
        for dx in range(-28, 14, 9):
            cr.move_to(dx, by - 25)
            cr.line_to(dx + 3, by - 33)
            cr.line_to(dx + 6, by - 25)
        cr.stroke()

    for hx, off, far in legs:                         # chân gần
        if not far:
            draw_leg(hx, off, far)

    hx = 30
    if walking:
        hy += math.sin(ph * 2 + 1.2) * 1.4                # đầu gật gù nhẹ ngược nhịp thân
    head_begin(cr, hx, hy, 17)
    if walking:
        cr.translate(hx - 8, hy + 17)
        cr.rotate(math.sin(ph + 0.6) * 0.075)             # nghiêng đầu theo bước chân
        cr.translate(-(hx - 8), -(hy + 17))
    ears(cr, pal, hx, hy, 0.9, tilt=(math.sin(ph * 2 + 2.0) * 2.5 if walking else 0))   # tai phập phồng
    shape(cr, pal, lambda c: ell(c, hx, hy, 25, 20.5), "head")
    forehead_stripes(cr, pal, hx + 2, hy)
    mood = "shock" if startle else "normal"
    if walking:                                       # lúc đi: chớp mắt, thỉnh thoảng cười híp mắt ^ ^
        mood = "happy" if (t % 7.0) < 1.3 else ("blink" if (t % 3.7) < 0.13 else "normal")
    face(cr, pal, hx + 8, hy - 2.5, mood, look, spread=8.5, profile=True)
    cr.restore()


def draw_sit(cr, pal, t, pose, look, prog):
    """Mèo ngồi nhìn thẳng: ngồi / liếm chân / ngáp / vẫy đuôi / vui."""
    wag = pose == "wag"
    sw = math.sin(t * (9 if wag else 2.0)) * (15 if wag else 4)
    bob = math.sin(t * 2.2) * 0.8
    hy = -65 + bob

    def tail_path(c):
        c.move_to(20, -7)
        c.curve_to(54, -2, 66, -26, 52 + sw * .5, -48 - abs(sw) * .3 + sw * .2)
    tube(cr, pal, tail_path, 9, pal["tail"])

    for s in (-1, 1):                                 # đùi sau
        shape(cr, pal, lambda c, s=s: ell(c, s * 21, -15, 15, 14), "body")
    shape(cr, pal, lambda c: ell(c, 0, -32 + bob * .5, 25, 28), "body")
    ell(cr, 0, -26, 13.5, 19)
    col(cr, pal["belly"])
    cr.fill()
    for s in (-1, 1):                                 # hai chân trước
        if pose == "lick" and s == 1:
            continue
        tube(cr, pal, lambda c, s=s: (c.move_to(s * 9, -30), c.line_to(s * 9, -8)), 9.5, pal["leg"])
        ell(cr, s * 9, -6.5, 8, 6)
        col(cr, pal["belly"] if pal["name"] != "Đen" else pal["fur"])
        cr.fill_preserve()
        col(cr, pal["line"])
        cr.set_line_width(1.8)
        cr.stroke()

    head_begin(cr, 0, hy, 21)
    ears(cr, pal, 0, hy, 1.05, tilt=2 if pose == "yawn" else 0)
    cheek_tufts(cr, pal, 0, hy, 28, 23)
    shape(cr, pal, lambda c: ell(c, 0, hy, 28, 23), "head")
    forehead_stripes(cr, pal, 0, hy)
    blink = (t % 4.3) < 0.14
    mood = {"sit": "blink" if blink else "normal", "wag": "blink" if blink else "normal",
            "lick": "lick", "yawn": "yawn", "happy": "happy"}.get(pose, "normal")
    op = math.sin(min(1.0, prog) * math.pi) if pose == "yawn" else 0.0
    face(cr, pal, 0, hy + 1, mood, look, spread=11.5, openness=op, tongue=(pose == "lick"))
    cr.restore()
    if pose == "lick":                                # chân giơ lên miệng
        py = hy + 16 + math.sin(t * 7) * 3
        tube(cr, pal, lambda c: (c.move_to(15, -30), c.line_to(9, py + 2)), 9.5, pal["leg"])
        ell(cr, 8, py, 7.5, 7)
        col(cr, pal["belly"] if pal["name"] != "Đen" else pal["fur"])
        cr.fill_preserve()
        col(cr, pal["line"])
        cr.set_line_width(1.8)
        cr.stroke()


def draw_sleep(cr, pal, t, pose, look):
    """Cuộn tròn ngủ."""
    br = math.sin(t * 1.6) * 1.3
    shape(cr, pal, lambda c: ell(c, 0, -20, 45, 20 + br), "body")
    if pal["stripe"]:
        col(cr, pal["stripe"])
        cr.set_line_width(3)
        cr.set_line_cap(cairo.LINE_CAP_ROUND)
        for dx in (-22, -10, 2, 14):
            cr.move_to(dx, -38 - br)
            cr.line_to(dx + 2, -30 - br)
            cr.stroke()

    def tail_path(c):
        c.move_to(-42, -14)
        c.curve_to(-30, 4, 28, 4, 48, -12)
    tube(cr, pal, tail_path, 9, pal["tail"])
    hx, hy = 24, -25 + br * .3
    cr.save()
    cr.translate(hx, hy)
    cr.rotate(0.15)
    cr.scale(1.15, 1.15)
    ears(cr, pal, 0, 0, 0.95)
    shape(cr, pal, lambda c: ell(c, 0, 0, 22, 18), "head")
    forehead_stripes(cr, pal, 0, 0)
    face(cr, pal, 0, 1, "sleep", spread=9.5)
    cr.restore()


def draw_hang(cr, pal, t, pose, look):
    """Bị xách gáy (carry) hoặc đang rơi (fall)."""
    fall = pose == "fall"
    sw = math.sin(t * 5) * (3 if fall else 6)
    cr.save()
    cr.translate(0, -82)
    cr.rotate(sw * 0.012)
    cr.translate(0, 82)
    tube(cr, pal, lambda c: (c.move_to(0, -26), c.curve_to(14 + sw, -14, 22 - sw, -8, 14 + sw, -1)),
         8, pal["tail"]) if not fall else tube(
        cr, pal, lambda c: (c.move_to(0, -30), c.curve_to(16, -44, 22, -60, 14, -74)), 8, pal["tail"])
    for s in (-1, 1):                                 # chân dưới
        if fall:
            tgt = (s * 26, -52 + s * 4)
        else:
            tgt = (s * 11 + sw * .5, -6)
        tube(cr, pal, lambda c, s=s, tgt=tgt: (c.move_to(s * 11, -30), c.line_to(*tgt)), 9, pal["leg"])
        ell(cr, tgt[0], tgt[1], 6, 5)
        col(cr, pal["belly"] if pal["name"] != "Đen" else pal["fur"])
        cr.fill_preserve()
        col(cr, pal["line"])
        cr.set_line_width(1.8)
        cr.stroke()
    shape(cr, pal, lambda c: ell(c, 0, -42, 20, 29), "body")
    ell(cr, 0, -38, 11, 18)
    col(cr, pal["belly"])
    cr.fill()
    hy = -76
    head_begin(cr, 0, hy, 21)
    ears(cr, pal, 0, hy, 1.0)
    cheek_tufts(cr, pal, 0, hy, 27, 22)
    shape(cr, pal, lambda c: ell(c, 0, hy, 27, 22), "head")
    forehead_stripes(cr, pal, 0, hy)
    face(cr, pal, 0, hy + 1, "shock" if fall else "normal", look, spread=11.5)
    cr.restore()
    cr.restore()


def draw_overlays(cr, pose, t, prog):
    """Ký hiệu nổi: Zzz, !, tim (vẽ không bị lật theo hướng mèo)."""
    cr.select_font_face("Sans", cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD)
    if pose == "sleep":
        for i in range(3):
            u = (t * 0.5 + i / 3.0) % 1.0
            cr.set_font_size(10 + 7 * u)
            col(cr, (0.35, 0.4, 0.6), 1.0 - u)
            cr.move_to(34 + u * 22, -52 - u * 34)
            cr.show_text("Z")
    elif pose == "startle":
        cr.set_font_size(26)
        col(cr, (0.85, 0.15, 0.15))
        cr.move_to(36, -92)
        cr.show_text("!")
    elif pose == "happy":
        for i in range(3):
            u = (t * 0.6 + i / 3.0) % 1.0
            heart(cr, -26 + i * 26 + math.sin(t * 3 + i) * 4, -96 - u * 34, 5 + 2 * (1 - u))
            col(cr, (1, 0.35, 0.5), 1.0 - u * u)
            cr.fill()


def draw_cat(cr, pose, t, pal, facing=1, look=(0.0, 0.0), prog=0.0):
    """Vẽ mèo với gốc toạ độ (0,0) = giữa hai chân, y âm là hướng lên."""
    if pose not in ("carry", "fall", "jump"):
        ell(cr, 0, -1, 40 if pose != "sleep" else 48, 5)
        cr.set_source_rgba(0, 0, 0, 0.16)
        cr.fill()
    cr.save()
    cr.scale(facing, 1)
    lk = (look[0] * facing, look[1])
    if pose in ("walk", "startle", "jump"):
        draw_side(cr, pal, t, pose, lk)
    elif pose == "sleep":
        draw_sleep(cr, pal, t, pose, lk)
    elif pose in ("carry", "fall"):
        draw_hang(cr, pal, t, pose, lk)
    else:
        draw_sit(cr, pal, t, pose, lk, prog)
    cr.restore()
    draw_overlays(cr, pose, t, prog)


def draw_bubble(cr, text, rect, tail_x):
    """Bong bóng chat: rect = (x, y, w, h) trong toạ độ cửa sổ, đuôi trỏ xuống tail_x."""
    x, y, w, h = rect
    r = 16
    cr.new_path()
    cr.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    cr.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    cr.line_to(tail_x + 8, y + h)
    cr.line_to(tail_x, y + h + 9)
    cr.line_to(tail_x - 6, y + h)
    cr.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    cr.arc(x + r, y + r, r, math.pi, 1.5 * math.pi)
    cr.close_path()
    cr.set_source_rgba(1, 0.985, 0.97, 0.97)
    cr.fill_preserve()
    cr.set_source_rgba(0.93, 0.55, 0.62, 1)
    cr.set_line_width(2.0)
    cr.stroke()
    layout = PangoCairo.create_layout(cr)
    layout.set_font_description(Pango.FontDescription("Sans 11"))
    layout.set_width(BUB_TEXT_W * Pango.SCALE)
    layout.set_wrap(Pango.WrapMode.WORD_CHAR)
    layout.set_text(text, -1)
    cr.move_to(x + 11, y + 8)
    cr.set_source_rgb(0.15, 0.13, 0.15)
    PangoCairo.show_layout(cr, layout)


def measure_text(text):
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, 1, 1)
    layout = PangoCairo.create_layout(cairo.Context(surf))
    layout.set_font_description(Pango.FontDescription("Sans 11"))
    layout.set_width(BUB_TEXT_W * Pango.SCALE)
    layout.set_wrap(Pango.WrapMode.WORD_CHAR)
    layout.set_text(text, -1)
    return layout.get_pixel_size()


def render_png(path):
    """Ảnh liệt kê các tư thế x các màu lông (kiểm tra bằng mắt, không cần X)."""
    poses = [("walk", 0.5), ("sit", 0.3), ("lick", 0.4), ("yawn", 0.0), ("wag", 0.2),
             ("sleep", 0.6), ("startle", 0.0), ("carry", 0.8), ("fall", 0.3), ("jump", 0.0),
             ("happy", 0.5)]
    cw, ch = 150, 140
    W, H = cw * len(poses), ch * len(COAT_ORDER) + 110
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, W, H)
    cr = cairo.Context(surf)
    cr.set_source_rgb(0.86, 0.9, 0.95)
    cr.paint()
    for row, key in enumerate(COAT_ORDER):
        for i, (pose, tt) in enumerate(poses):
            cr.save()
            cr.translate(i * cw + cw / 2, row * ch + ch - 18)
            draw_cat(cr, pose, tt * 3 + 0.37, PALETTES[key], 1, (0.3, 0.1), prog=0.5)
            cr.restore()
            if row == 0:
                cr.select_font_face("Sans")
                cr.set_font_size(12)
                cr.set_source_rgb(0.2, 0.2, 0.25)
                cr.move_to(i * cw + 8, 14)
                cr.show_text(pose)
    # bong bóng mẫu
    draw_bubble(cr, "Lại code à. Tao đói. Mày thì kệ.", (20, H - 100, 270, 48), 80)
    draw_bubble(cr, "Sao chưa về?", (330, H - 100, 130, 36), 380)
    surf.write_to_png(path)
    print("đã ghi", path)


# ----------------------------------------------------------------------------
# Thông tin cửa sổ khác (để nhảy lên mép trên) + tiêu đề cửa sổ cho server thoại
# ----------------------------------------------------------------------------
def list_windows(own_xid=None):
    """-> [{'id','x','y','w','h','title'}] cho cửa sổ thường đang hiện. Không lấy được thì []."""
    out = []
    if Wnck is not None:
        try:
            scr = Wnck.Screen.get_default()
            scr.force_update()
            ws = scr.get_active_workspace()
            for w in scr.get_windows_stacked():
                if w.get_window_type() != Wnck.WindowType.NORMAL or w.is_minimized():
                    continue
                if w.get_pid() == os.getpid() or w.get_xid() == own_xid:
                    continue
                if ws is not None and not w.is_on_workspace(ws):
                    continue
                x, y, ww, hh = w.get_geometry()
                out.append(dict(id=w.get_xid(), x=x, y=y, w=ww, h=hh, title=w.get_name()))
            return out
        except Exception as e:  # noqa: BLE001
            if DEBUG:
                print("wnck lỗi:", e, file=sys.stderr)
    return _list_windows_xdotool(own_xid)


def _run(cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=2).stdout
    except Exception:  # noqa: BLE001
        return ""


def _list_windows_xdotool(own_xid):
    out = []
    ids = _run(["xdotool", "search", "--onlyvisible", "--name", ""]).split()[:40]
    for i in ids:
        if own_xid is not None and int(i) == own_xid:
            continue
        g = {}
        for ln in _run(["xdotool", "getwindowgeometry", "--shell", i]).splitlines():
            if "=" in ln:
                k, v = ln.split("=", 1)
                g[k] = v
        try:
            w, h = int(g["WIDTH"]), int(g["HEIGHT"])
            if w < 200 or h < 100:
                continue
            out.append(dict(id=int(i), x=int(g["X"]), y=int(g["Y"]), w=w, h=h,
                            title=_run(["xdotool", "getwindowname", i]).strip()))
        except (KeyError, ValueError):
            continue
    return out


def active_title(own_xid=None):
    if Wnck is not None:
        try:
            scr = Wnck.Screen.get_default()
            scr.force_update()
            w = scr.get_active_window()
            if w is not None and w.get_pid() != os.getpid():
                return w.get_name()
            return None
        except Exception:  # noqa: BLE001
            pass
    t = _run(["xdotool", "getactivewindow", "getwindowname"]).strip()
    return t or None


# ----------------------------------------------------------------------------
# Server thoại: ~15 phút một lần gửi (giờ + tiêu đề cửa sổ đang focus) lên server, nhận 1 câu về.
# Server giữ API key; client không có key. Xem server/cat_server.py.
# ----------------------------------------------------------------------------
def normalize_url(url):
    """'localhost:8787' -> 'http://localhost:8787/line' (người dùng không cần nhớ http:// và /line)."""
    url = (url or "").strip()
    if not url:
        return url
    if "://" not in url:
        url = "http://" + url
    if url.split("://", 1)[1].find("/") < 0:
        url += "/line"
    return url


CONFIG_PATH = os.path.expanduser("~/.config/desktop-cat/config.json")


def load_config():
    try:
        with open(CONFIG_PATH, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def save_config(url, token):
    os.makedirs(os.path.dirname(CONFIG_PATH), exist_ok=True)
    with open(CONFIG_PATH, "w", encoding="utf-8") as f:
        json.dump({"url": url, "token": token}, f)
    os.chmod(CONFIG_PATH, 0o600)                      # token nằm trong file này: chỉ chủ file đọc được


def explain_error(e):
    code = getattr(e, "code", None)
    if code == 401:
        return "Sai token."
    if code == 429:
        return "Server báo gọi quá dày, thử lại sau 1 phút."
    if code in (502, 500):
        return "Server chạy nhưng không gọi được model (kiểm tra API key ở phía server)."
    if code:
        return "Server trả lỗi %s." % code
    return "Không kết nối được server (đã chạy server chưa? địa chỉ đúng chưa?)."


def ask_server(url, token, title, now, event="periodic"):
    url = normalize_url(url)
    body = json.dumps({"weekday": WEEKDAYS[now.weekday()], "time": now.strftime("%H:%M"),
                       "window_title": (title or "")[:200], "event": event}).encode()
    headers = {"content-type": "application/json", "User-Agent": "desktop-cat/1.0"}
    if token:
        headers["authorization"] = "Bearer " + token
    req = urllib.request.Request(url, data=body, method="POST", headers=headers)
    with urllib.request.urlopen(req, timeout=20) as r:
        data = json.load(r)
    text = str(data.get("line", "")).strip().strip("\"'“”").replace("\n", " ")
    if not text or len(text.split()) > 16 or len(text) > 120:
        return None
    return text


# ----------------------------------------------------------------------------
# Ứng dụng: cửa sổ overlay + máy trạng thái
# ----------------------------------------------------------------------------
def settings_dialog(url, token):
    """Hộp thoại nhập địa chỉ + token. -> (url, token, câu_thử|None) hoặc None nếu bỏ qua."""
    dlg = Gtk.Dialog(title="Mèo khinh đời - kết nối server")
    dlg.set_keep_above(True)
    dlg.set_position(Gtk.WindowPosition.CENTER)
    dlg.set_border_width(10)
    box = dlg.get_content_area()
    box.set_spacing(6)
    intro = Gtk.Label(label="Nhập thông tin server thoại để mèo biết nói.\nBỏ qua thì mèo sẽ im lặng.")
    intro.set_xalign(0)
    box.pack_start(intro, False, False, 0)
    box.pack_start(Gtk.Label(label="Địa chỉ server:", xalign=0), False, False, 0)
    dlg.url_entry = Gtk.Entry(text=url or "http://127.0.0.1:8787/line")
    dlg.url_entry.set_activates_default(True)
    box.pack_start(dlg.url_entry, False, False, 0)
    box.pack_start(Gtk.Label(label="Token:", xalign=0), False, False, 0)
    dlg.tok_entry = Gtk.Entry(text=token or "")
    dlg.tok_entry.set_visibility(False)
    dlg.tok_entry.set_activates_default(True)
    box.pack_start(dlg.tok_entry, False, False, 0)
    show = Gtk.CheckButton(label="Hiện token")
    show.connect("toggled", lambda b: dlg.tok_entry.set_visibility(b.get_active()))
    box.pack_start(show, False, False, 0)
    dlg.status = Gtk.Label(label="", xalign=0)
    dlg.status.set_line_wrap(True)
    box.pack_start(dlg.status, False, False, 0)
    dlg.add_button("Bỏ qua", 0)
    dlg.add_button("Lưu không kiểm tra", 2)
    dlg.add_button("Lưu", 1)
    dlg.set_default_response(1)
    dlg.show_all()
    result = None
    while True:
        r = dlg.run()
        if r not in (1, 2):
            break
        u, t = normalize_url(dlg.url_entry.get_text()), dlg.tok_entry.get_text().strip()
        if not u or not t:
            dlg.status.set_text("Cần nhập cả địa chỉ và token.")
            continue
        if r == 2:
            result = (u, t, None)
            break
        dlg.status.set_text("Đang kiểm tra kết nối...")
        while Gtk.events_pending():
            Gtk.main_iteration()
        try:
            result = (u, t, ask_server(u, t, "kết nối thử", datetime.datetime.now(), "greeting"))
            break
        except Exception as e:  # noqa: BLE001
            dlg.status.set_text("Thất bại: " + explain_error(e))
    dlg.destroy()
    return result


(S_WALK, S_SIT, S_SLEEP, S_CHASE, S_STARTLE, S_CARRY, S_FALL, S_JUMP, S_HAPPY) = (
    "walk", "sit", "sleep", "chase", "startle", "carry", "fall", "jump", "happy")


class CatApp:
    def __init__(self, demo=False):
        self.K = 4.0 if demo else 1.0                 # hệ số tăng tốc cho --demo
        cfg = load_config()                           # cấu hình do người dùng nhập ở hộp thoại (hoặc biến môi trường)
        if os.environ.get("CAT_SERVER_URL"):          # biến môi trường chỉ có tác dụng khi đặt CẢ url
            self.server_url, self.server_token = os.environ["CAT_SERVER_URL"], os.environ.get("CAT_SERVER_TOKEN")
        else:                                         # còn lại dùng cấu hình nhập ở hộp thoại (không lẫn token trong env)
            self.server_url, self.server_token = cfg.get("url"), cfg.get("token")
        self.greeted = False                          # đã chào sau khi mở chưa
        self.need_setup = not os.environ.get("CAT_SERVER_URL") and not (cfg.get("url") and cfg.get("token"))
        self.coat = "cam"
        self.muted = False
        self.clock = 0.0                              # đồng hồ hoạt hoạ
        self.last = time.monotonic()
        # --- vị trí: (x, y) = giữa hai chân, toạ độ màn hình
        self.x, self.y = 400.0, 400.0
        self.vy = 0.0
        self.dir = 1
        self.speed = 55.0
        self.state, self.t_state, self.dur = S_SIT, 0.0, 2.0
        self.sit_pose = "sit"
        self.surface = None                           # cửa sổ đang đứng trên (dict) hoặc None
        self.perch_until = 0.0
        self.surfaces = []
        self.last_surf_poll = 0.0
        self.jump = None
        self.no_land = None
        self.hop = 0.0
        self.pokes = collections.deque(maxlen=4)
        self.pet_hits = collections.deque(maxlen=30)
        # --- chuột / ngủ
        self.ptr = (0, 0)
        self.last_ptr = None
        self.last_move = time.monotonic()
        self.idle_sleep = 60.0 / self.K
        self.sleep_lock = 0.0
        # --- thoại
        self.bubble = None                            # (text, until)
        self.bubble_rect = None
        self.recent = collections.deque(maxlen=10)
        self.ai_line = None
        self.ai_busy = False
        self.next_ai = time.monotonic() + 3                 # gọi server ngay khi mở (sau 3 giây), rồi ~15 phút/lần
        # --- cửa sổ
        self.win_pos = None
        self.press = None
        self.interval = 40
        self.src = None
        self.build_window()
        self.x = self.screen_w() * 0.4
        self.y = self.floor_y()
        self.enter(S_SIT, 1.5)
        if self.need_setup:                           # chưa có token: hỏi ngay khi mở
            GLib.idle_add(self.open_settings)

    # ------------------------------------------------------------ tiện ích
    def rand(self, a, b):
        return random.uniform(a, b) / self.K

    def log(self, *a):
        if DEBUG:
            print("[cat]", *a, file=sys.stderr, flush=True)

    def monitor_area(self):
        disp = Gdk.Display.get_default()
        mon = disp.get_monitor_at_point(int(self.x), int(self.y - 20))
        return mon.get_workarea()

    def screen_w(self):
        return self.monitor_area().width

    def floor_y(self):
        wa = self.monitor_area()
        return float(wa.y + wa.height)

    def bounds(self):
        """(trái, phải) mà mèo được đi: cả mặt đất lẫn trên mép cửa sổ."""
        wa = self.monitor_area()
        lo, hi = wa.x + MARGIN, wa.x + wa.width - MARGIN
        if self.surface:
            lo = max(lo, self.surface["x"] + 30)
            hi = min(hi, self.surface["x"] + self.surface["w"] - 30)
            if hi < lo:
                hi = lo
        return lo, hi

    def own_xid(self):
        gw = self.win.get_window()
        try:
            return gw.get_xid() if gw is not None else None
        except Exception:  # noqa: BLE001
            return None

    # ------------------------------------------------------------ cửa sổ overlay
    def build_window(self):
        w = Gtk.Window(type=Gtk.WindowType.TOPLEVEL)
        self.win = w
        w.set_title("cat")
        w.set_decorated(False)
        w.set_app_paintable(True)
        w.set_skip_taskbar_hint(True)               # không hiện trên taskbar / alt-tab
        w.set_skip_pager_hint(True)
        w.set_keep_above(True)
        w.set_accept_focus(False)                   # không cướp focus
        w.set_focus_on_map(False)
        w.set_type_hint(Gdk.WindowTypeHint.DOCK)
        w.set_resizable(False)
        w.set_default_size(WIN_W, WIN_H)
        w.stick()
        scr = w.get_screen()
        vis = scr.get_rgba_visual()
        self.composited = bool(vis) and scr.is_composited()
        if vis:
            w.set_visual(vis)
        w.add_events(Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.BUTTON_RELEASE_MASK |
                     Gdk.EventMask.POINTER_MOTION_MASK)
        w.connect("draw", self.on_draw)
        w.connect("realize", lambda *_: self.update_input_shape(force=True))
        w.connect("button-press-event", self.on_press)
        w.connect("button-release-event", self.on_release)
        w.connect("motion-notify-event", self.on_motion)
        w.connect("destroy", lambda *_: Gtk.main_quit())
        self.build_menu()

    # --- click-through -----------------------------------------------------
    # Cả cửa sổ xuyên chuột, trừ hitbox mèo (+ bong bóng khi đang hiện).
    # input_shape_combine_region: vùng nằm ngoài region sẽ không nhận sự kiện
    # chuột, X server chuyển thẳng xuống cửa sổ bên dưới.
    def input_rects(self):
        rects = [(WIN_W // 2 - CAT_HALF_W, CAT_TOP, CAT_HALF_W * 2, WIN_H - CAT_TOP)]
        if self.bubble_rect:
            bx, by, bw, bh = self.bubble_rect
            rects.append((bx, by, bw, bh + 10))
        return rects

    def update_input_shape(self, force=False):
        gw = self.win.get_window()
        if gw is None:
            return
        rects = self.input_rects()
        key = tuple(rects)
        if not force and key == getattr(self, "_shape_key", None):
            return
        self._shape_key = key
        region = cairo.Region()
        for x, y, w, h in rects:
            region.union(cairo.RectangleInt(int(x), int(y), int(w), int(h)))
        gw.input_shape_combine_region(region, 0, 0)

    # --- vẽ ----------------------------------------------------------------
    def on_draw(self, widget, cr):
        if self.composited:
            self.paint(cr)
        else:
            # Không có compositor: vẽ ra bề mặt phụ rồi dùng alpha làm hình dạng cửa sổ.
            surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, WIN_W, WIN_H)
            c2 = cairo.Context(surf)
            self.paint(c2)
            self._shape_n = getattr(self, "_shape_n", 0) + 1
            gw = widget.get_window()
            if gw is not None and self._shape_n % 3 == 1:   # hình dạng chỉ cập nhật thưa
                gw.shape_combine_region(Gdk.cairo_region_create_from_surface(surf), 0, 0)
            cr.set_operator(cairo.OPERATOR_SOURCE)
            cr.set_source_surface(surf, 0, 0)
            cr.paint()
        return False

    def paint(self, cr):
        cr.set_operator(cairo.OPERATOR_SOURCE)
        cr.set_source_rgba(0, 0, 0, 0)
        cr.paint()
        cr.set_operator(cairo.OPERATOR_OVER)
        pose = self.pose()
        look = self.look_vec()
        prog = min(1.0, self.t_state / max(self.dur or 2.4, 0.01)) if pose == "yawn" else 0.0
        cr.save()
        cr.translate(WIN_W / 2, WIN_H - FEET_PAD - self.hop)
        draw_cat(cr, pose, self.clock, PALETTES[self.coat], self.dir, look, prog)
        cr.restore()
        if self.bubble_rect and self.bubble:
            bx, by, bw, bh = self.bubble_rect
            tail = min(max(WIN_W / 2, bx + 16), bx + bw - 16)
            draw_bubble(cr, self.bubble[0], self.bubble_rect, tail)

    def pose(self):
        s = self.state
        if s == S_WALK or s == S_CHASE:
            return "walk"
        if s == S_SIT:
            return self.sit_pose
        if s == S_HAPPY:
            return "happy"
        return {S_SLEEP: "sleep", S_STARTLE: "startle", S_CARRY: "carry",
                S_FALL: "fall", S_JUMP: "jump"}[s]

    def look_vec(self):
        px, py = self.ptr
        dx = (px - self.x) / 300.0
        dy = (py - (self.y - 60)) / 300.0
        return max(-1, min(1, dx)), max(-1, min(1, dy))

    # ------------------------------------------------------------ thoại
    def say(self, text, secs=None):
        if self.muted:
            return
        self.recent.append(text)
        secs = secs or min(8.0, max(3.0, 2.2 + len(text) * 0.07)) / (self.K ** 0.5)
        self.bubble = (text, time.monotonic() + secs)
        self.layout_bubble(text)
        self.log("say:", text)

    def layout_bubble(self, text=None):
        """Tính chỗ đặt bong bóng, kẹp trong màn hình rồi cập nhật vùng nhận chuột."""
        if text is None:
            text = self.bubble[0]
        tw, th = measure_text(text)
        bw, bh = tw + 22, th + 16
        wa = self.monitor_area()
        win_x = self.x - WIN_W / 2
        bx = WIN_W / 2 - bw / 2
        bx = max(bx, wa.x - win_x + 4)
        bx = min(bx, wa.x + wa.width - win_x - bw - 4)
        bx = max(0, min(bx, WIN_W - bw))
        self.bubble_rect = (bx, BUB_BOTTOM - bh, bw, bh)
        self.update_input_shape()

    def hide_bubble(self):
        self.bubble = None
        self.bubble_rect = None
        self.update_input_shape()

    def maybe_speak(self, now):
        """Không còn thoại ngẫu nhiên. Mèo chỉ nói (a) khi bị tương tác, (b) câu server gửi về."""
        if self.bubble and now > self.bubble[1]:
            self.hide_bubble()
        # ~15 phút một lần: gửi (giờ + tiêu đề cửa sổ đang focus) lên server, chờ câu thoại
        if self.server_url and not self.ai_busy and now >= self.next_ai:
            self.next_ai = now + self.rand(14 * 60, 16 * 60)
            self.ai_busy = True
            title = active_title(self.own_xid())      # lấy ở luồng chính (Wnck không thread-safe)
            event = "periodic" if self.greeted else "greeting"   # lần gọi đầu sau khi mở = lời chào
            self.greeted = True
            threading.Thread(target=self.ai_worker, args=(title, event), daemon=True).start()
        # có câu mới mà mèo đang rảnh thì nói (đang ngủ/bị bế thì giữ lại đến khi hết)
        if (self.ai_line and not self.muted and not self.bubble and
                self.state not in (S_SLEEP, S_CARRY, S_FALL, S_JUMP, S_STARTLE)):
            line, self.ai_line = self.ai_line, None
            self.say(line, 9.0 / (self.K ** 0.5))

    def ai_worker(self, title, event):
        try:
            line = ask_server(self.server_url, self.server_token, title, datetime.datetime.now(), event)
            self.log("server OK ->", line)
        except Exception as e:  # noqa: BLE001  lỗi mạng/server -> im lặng
            self.log("server lỗi:", type(e).__name__)
            line = None
        GLib.idle_add(self.ai_done, line)

    def ai_done(self, line):
        self.ai_busy = False
        if line:
            self.ai_line = line
        return False

    # ------------------------------------------------------------ máy trạng thái
    # Mỗi trạng thái có thời lượng (dur); hết giờ -> pick_next() chọn trạng thái kế.
    #   walk/sit/chase : trên mặt đất hoặc mép cửa sổ (self.surface)
    #   sleep          : chuột im lâu; thức khi chuột động đậy (đồng hồ hoạt hoạ dừng)
    #   startle        : bị chọc -> nhảy giật mình rồi chạy đi
    #   carry          : đang bị kéo; thả ra -> fall (rơi, đáp xuống mặt đất / mép cửa sổ)
    #   jump           : nhảy parabol lên mép cửa sổ
    def enter(self, st, dur=None):
        self.state, self.t_state, self.dur = st, 0.0, dur
        if st != S_STARTLE:
            self.hop = 0.0
        self.log("state ->", st, "(%s)" % (dur if dur is None else round(dur, 1)))

    def enter_walk(self, dur=None, speed=None):
        if random.random() < 0.5 or self.x < self.bounds()[0] + 20:
            self.dir = 1
        else:
            self.dir = -1
        if self.x > self.bounds()[1] - 20:
            self.dir = -1
        self.speed = speed or random.uniform(40, 70)
        self.enter(S_WALK, dur or self.rand(4, 10))

    def enter_sit(self, kind=None, dur=None):
        kind = kind or random.choices(["sit", "lick", "yawn", "wag"], [3, 3, 2, 2])[0]
        self.sit_pose = kind
        base = {"sit": (3, 7), "lick": (3, 6), "yawn": (2.4, 2.8), "wag": (2.5, 5)}[kind]
        self.enter(S_SIT, dur or self.rand(*base))

    def pick_next(self, now):
        opts, wts = [("walk", 40), ("sit", 32)], []
        grounded = self.surface is None
        if self.pointer_valid() and abs(self.ptr[0] - self.x) > 160:
            opts.append(("chase", 12))
        if grounded and now - self.last_surf_poll > 3:
            self.refresh_surfaces(now)
        cand = self.perch_candidates()
        if grounded and cand:
            opts.append(("perch", 9))
        wts = [w for _, w in opts]
        choice = random.choices([o for o, _ in opts], wts)[0]
        if choice == "walk":
            self.enter_walk()
        elif choice == "sit":
            self.enter_sit()
        elif choice == "chase":
            self.enter(S_CHASE, self.rand(4, 8))
            self.speed = 150
        elif choice == "perch":
            self.start_jump(random.choice(cand))

    def pointer_valid(self):
        return self.last_ptr is not None

    def update(self, dt, now):
        self.t_state += dt
        s = self.state
        if s == S_CARRY:
            return
        # chuột im lâu -> ngủ ; trạng thái đang ngủ thì xét thức dậy
        idle = now - self.last_move
        if s == S_SLEEP:
            if now > self.sleep_lock and now - self.last_move < 0.6:
                self.wake()
            return
        if s in (S_WALK, S_SIT) and idle > self.idle_sleep and self.surface is None:
            self.enter(S_SLEEP)
            return

        lo, hi = self.bounds()
        if s == S_WALK:
            self.x += self.dir * self.speed * dt
            if self.x < lo or self.x > hi:
                self.x = max(lo, min(hi, self.x))
                self.dir = -self.dir
            if self.t_state > self.dur:
                self.pick_next(now)
        elif s == S_SIT or s == S_HAPPY:
            if self.t_state > self.dur:
                self.pick_next(now)
        elif s == S_CHASE:
            dx = self.ptr[0] - self.x
            if abs(dx) > 28:
                self.dir = 1 if dx > 0 else -1
                self.x = max(lo, min(hi, self.x + self.dir * self.speed * dt))
            if abs(dx) <= 28 or self.t_state > self.dur:
                # đuổi kịp hoặc hết hứng -> bỏ đi
                self.enter_walk(self.rand(3, 6), 60)
                self.dir = -1 if dx > 0 else 1
        elif s == S_STARTLE:
            u = self.t_state
            self.hop = max(0.0, math.sin(math.pi * min(u / 0.45, 1.0))) * 24
            if u > 0.9:
                self.enter_walk(self.rand(1.5, 3), 150)       # chạy trốn một đoạn
                self.dir = -1 if self.ptr[0] > self.x else 1
        elif s == S_FALL:
            self.fall_step(dt)
        elif s == S_JUMP:
            self.jump_step(dt)

        # đứng trên cửa sổ: theo dõi cửa sổ, hết hứng thì nhảy xuống
        if self.surface and s in (S_WALK, S_SIT, S_CHASE, S_HAPPY):
            self.follow_surface(now)

    def wake(self):
        self.log("wake")
        self.enter_sit("yawn")

    # --- cửa sổ khác --------------------------------------------------------
    def refresh_surfaces(self, now):
        self.last_surf_poll = now
        try:
            self.surfaces = list_windows(self.own_xid())
        except Exception:  # noqa: BLE001
            self.surfaces = []

    def perch_candidates(self):
        wa = self.monitor_area()
        floor = wa.y + wa.height
        out = []
        for w in self.surfaces:
            if w["w"] < 200:
                continue
            top = w["y"]
            if top < wa.y + 130 or top > floor - 70 or floor - top > 650:
                continue
            if w["x"] + w["w"] < wa.x + 150 or w["x"] > wa.x + wa.width - 150:
                continue
            out.append(w)
        return out

    def start_jump(self, w):
        wa = self.monitor_area()
        lo = max(w["x"] + 40, wa.x + MARGIN)
        hi = min(w["x"] + w["w"] - 40, wa.x + wa.width - MARGIN)
        if hi <= lo:
            return self.enter_sit()
        tx = random.uniform(lo, hi)
        ty = float(w["y"])
        dist = math.hypot(tx - self.x, ty - self.y)
        self.jump = dict(x0=self.x, y0=self.y, x1=tx, y1=ty, T=0.45 + dist / 1500.0, w=w)
        self.dir = 1 if tx > self.x else -1
        self.enter(S_JUMP)

    def jump_step(self, dt):
        j = self.jump
        u = min(1.0, self.t_state / j["T"])
        self.x = j["x0"] + (j["x1"] - j["x0"]) * u
        self.y = j["y0"] + (j["y1"] - j["y0"]) * u - math.sin(math.pi * u) * 70
        if u >= 1.0:
            self.surface = dict(j["w"])
            self.perch_until = time.monotonic() + self.rand(8, 20)
            self.y = float(j["y1"])
            self.enter_sit("sit", self.rand(2, 4))

    def follow_surface(self, now):
        if now - self.last_surf_poll < 0.5:
            return
        self.refresh_surfaces(now)
        cur = next((w for w in self.surfaces if w["id"] == self.surface["id"]), None)
        if cur is None or not (cur["x"] <= self.x <= cur["x"] + cur["w"]):
            return self.drop_off()
        self.surface = dict(cur)
        self.y = float(cur["y"])
        if now > self.perch_until:
            self.drop_off()

    def drop_off(self):
        self.no_land = self.surface["id"]            # nhảy xuống thì không đáp lại chính cửa sổ đó
        self.surface = None
        self.vy = 0.0
        self.enter(S_FALL)

    def fall_step(self, dt):
        old = self.y
        self.vy += 1900 * dt
        self.y += self.vy * dt
        floor = self.floor_y()
        for w in self.surfaces:                      # đáp xuống mép cửa sổ nếu rơi ngang qua
            if w["id"] != self.no_land and w["w"] > 120 and old <= w["y"] + 1 <= self.y and w["x"] + 10 <= self.x <= w["x"] + w["w"] - 10:
                if w["y"] < floor - 40:
                    self.surface = dict(w)
                    self.y = float(w["y"])
                    self.perch_until = time.monotonic() + self.rand(8, 20)
                    self.land()
                    return
        if self.y >= floor:
            self.y = floor
            self.surface = None
            self.land()

    def land(self):
        self.vy = 0.0
        self.no_land = None
        lo, hi = self.bounds()
        self.x = max(lo, min(hi, self.x))
        self.enter_sit("sit", self.rand(1.5, 3))

    # ------------------------------------------------------------ chuột / sự kiện UI
    def poll_pointer(self, now):
        seat = Gdk.Display.get_default().get_default_seat()
        _, px, py = seat.get_pointer().get_position()
        if self.last_ptr is None or math.hypot(px - self.last_ptr[0], py - self.last_ptr[1]) > 3:
            self.last_move = now
        self.last_ptr = (px, py)
        self.ptr = (px, py)

    def on_press(self, w, ev):
        if ev.button == 3:
            self.menu.popup_at_pointer(ev)
            return True
        if ev.button == 1:
            # bấm vào bong bóng thì tắt bong bóng
            if self.bubble_rect:
                bx, by, bw, bh = self.bubble_rect
                if bx <= ev.x <= bx + bw and by <= ev.y <= by + bh + 10 and ev.y < CAT_TOP:
                    self.hide_bubble()
                    return True
            self.press = dict(rx=ev.x_root, ry=ev.y_root, cx=self.x, cy=self.y, moved=False)
        return True

    def on_motion(self, w, ev):
        if self.press and (ev.state & Gdk.ModifierType.BUTTON1_MASK):
            p = self.press
            if not p["moved"] and math.hypot(ev.x_root - p["rx"], ev.y_root - p["ry"]) > 6:
                p["moved"] = True
                self.surface = None
                self.no_land = None
                self.enter(S_CARRY)
            if p["moved"]:
                self.x = p["cx"] + ev.x_root - p["rx"]
                self.y = p["cy"] + ev.y_root - p["ry"]
                self.dir = 1 if ev.x_root >= p["rx"] else -1
                self.sync_window()
            return True
        # vuốt ve: rê chuột liên tục qua mèo
        now = time.monotonic()
        self.pet_hits.append(now)
        if (len(self.pet_hits) >= 25 and now - self.pet_hits[0] < 2.5 and
                self.state in (S_SIT, S_WALK, S_SLEEP)):
            self.pet_hits.clear()
            self.enter(S_HAPPY, 3.5 / (self.K ** 0.5))
        return True

    def on_release(self, w, ev):
        p, self.press = self.press, None
        if ev.button != 1 or p is None:
            return True
        if p["moved"]:                               # thả ra -> rơi
            self.refresh_surfaces(time.monotonic())
            self.vy = 0.0
            self.enter(S_FALL)
        else:                                        # click -> chọc
            self.poke()
        return True

    def poke(self):
        now = time.monotonic()
        self.pokes.append(now)
        self.wake_lock()
        self.enter(S_STARTLE, 0.9)

    def wake_lock(self):
        self.last_move = time.monotonic()

    # ------------------------------------------------------------ menu chuột phải
    def build_menu(self):
        m = Gtk.Menu()
        self.menu = m

        def item(label, cb, parent=m):
            it = Gtk.MenuItem(label=label)
            it.connect("activate", lambda *_: cb())
            parent.append(it)
            return it
        item("Cho ăn", self.menu_feed)
        item("Cho ngủ", self.menu_sleep)
        self.mute_item = item("Im đi", self.menu_mute)
        item("Cài đặt server...", self.open_settings)
        sub = Gtk.Menu()
        for key in COAT_ORDER:
            item(PALETTES[key]["name"], lambda k=key: self.set_coat(k), sub)
        top = Gtk.MenuItem(label="Đổi màu lông")
        top.set_submenu(sub)
        m.append(top)
        m.append(Gtk.SeparatorMenuItem())
        item("Thoát", Gtk.main_quit)
        m.show_all()

    def menu_feed(self):
        self.surface = None if self.state == S_FALL else self.surface
        self.enter(S_HAPPY, 4.0 / (self.K ** 0.5))
        self.last_move = time.monotonic()

    def menu_sleep(self):
        if self.surface:
            return
        self.enter(S_SLEEP)
        self.sleep_lock = time.monotonic() + 15.0 / self.K   # bỏ qua chuột một lúc

    def open_settings(self):
        """Hộp thoại nhập server/token (lúc mở lần đầu, hoặc từ menu). Thành công thì mèo nói luôn câu thử."""
        res = settings_dialog(self.server_url, self.server_token)
        if res:
            self.server_url, self.server_token, line = res
            save_config(self.server_url, self.server_token)
            now = time.monotonic()
            self.next_ai = now + self.rand(14 * 60, 16 * 60)
            if line:
                self.greeted = True                   # câu thử trong hộp thoại chính là lời chào
                self.ai_line = line                   # kết nối được: mèo nói câu server vừa trả luôn
        return False

    def menu_mute(self):
        self.muted = not self.muted
        self.mute_item.set_label("Nói đi" if self.muted else "Im đi")
        if self.muted:
            self.hide_bubble()

    def set_coat(self, key):
        self.coat = key

    # ------------------------------------------------------------ vòng lặp
    def sync_window(self):
        nx, ny = int(self.x - WIN_W / 2), int(self.y - WIN_H + FEET_PAD)
        if self.win_pos != (nx, ny):
            self.win_pos = (nx, ny)
            self.win.move(nx, ny)

    def tick(self):
        now = time.monotonic()
        dt = min(now - self.last, 0.1)
        self.last = now
        sleeping = self.state == S_SLEEP
        if not sleeping:
            self.clock += dt
        else:
            self.clock += dt * 0.0 + 0.0                 # đồng hồ dừng; Zzz đổi theo nhịp 2 fps bên dưới
            self.clock = now % 1000
        self.poll_pointer(now)
        self.update(dt, now)
        self.maybe_speak(now)
        if self.bubble:
            self.layout_bubble()
        self.sync_window()
        self.win.queue_draw()
        # ngủ: tạm dừng animation (2 fps); ngồi: 15 fps; di chuyển: 25 fps
        want = 500 if self.state == S_SLEEP else 66 if self.state in (S_SIT, S_HAPPY) else 40
        if want != self.interval:
            self.interval = want
            self.src = GLib.timeout_add(want, self.tick)
            return False
        return True

    def run(self):
        self.win.show_all()
        self.update_input_shape(force=True)
        self.src = GLib.timeout_add(self.interval, self.tick)
        Gtk.main()


# ----------------------------------------------------------------------------
# CLI
# ----------------------------------------------------------------------------
def install_autostart():
    d = os.path.expanduser("~/.config/autostart")
    os.makedirs(d, exist_ok=True)
    path = os.path.join(d, "cat.desktop")
    me = os.path.abspath(__file__)
    with open(path, "w", encoding="utf-8") as f:
        f.write("[Desktop Entry]\nType=Application\nName=Mèo khinh đời\n"
                "Exec=env GDK_BACKEND=x11 python3 \"%s\"\nX-GNOME-Autostart-enabled=true\n"
                "Terminal=false\n" % me)
    print("đã ghi", path)


def main():
    ap = argparse.ArgumentParser(description="Mèo khinh đời - desktop pet")
    ap.add_argument("--demo", action="store_true", help="hành vi và thoại chạy nhanh")
    ap.add_argument("--png", metavar="out.png", help="vẽ các tư thế ra ảnh rồi thoát")
    ap.add_argument("--install-autostart", action="store_true")
    ap.add_argument("--ping", action="store_true", help="gửi thử 1 request tới server đã cấu hình, in kết quả rồi thoát")
    a = ap.parse_args()
    if a.png:
        return render_png(a.png)
    if a.install_autostart:
        return install_autostart()
    if a.ping:
        cfg = load_config()
        url = os.environ.get("CAT_SERVER_URL") or cfg.get("url")
        tok = os.environ.get("CAT_SERVER_TOKEN") if os.environ.get("CAT_SERVER_URL") else cfg.get("token")
        if not url:
            sys.exit("Chưa cấu hình server (mở mèo lên và nhập ở hộp thoại).")
        try:
            line = ask_server(url, tok, "ping test", datetime.datetime.now())
        except Exception as e:  # noqa: BLE001
            sys.exit("THẤT BẠI: %s: %s" % (type(e).__name__, e))
        print("THÀNH CÔNG, server trả về:", line)
        return
    if Gdk.Display.get_default() is None:
        sys.exit("Không mở được màn hình X11 (cần DISPLAY / XWayland).")
    CatApp(demo=a.demo).run()


if __name__ == "__main__":
    main()
