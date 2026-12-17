"""Zeichnet die Symbol-Entwürfe für die App „Cockpit“ (1024 × 1024, ohne Transparenz)."""
import math
import sys
import cairocffi as cairo

INK = (0x1B / 255, 0x2A / 255, 0x41 / 255)
GREEN = (0x2E / 255, 0x7D / 255, 0x5B / 255)
GREEN_LIGHT = (0x9F / 255, 0xD8 / 255, 0xBB / 255)
CREAM = (0xF5 / 255, 0xF3 / 255, 0xEE / 255)
S = 1024


def surface():
    surf = cairo.ImageSurface(cairo.FORMAT_RGB24, S, S)
    return surf, cairo.Context(surf)


def rrect(c, x, y, w, h, r):
    c.new_sub_path()
    c.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    c.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    c.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    c.arc(x + r, y + r, r, math.pi, 1.5 * math.pi)
    c.close_path()


def gauge(path):
    """A: Rundinstrument – Bogen mit Skala, grüne Nadel."""
    surf, c = surface()
    c.set_source_rgb(*INK); c.paint()
    cx, cy, r = 512, 600, 330
    c.set_line_cap(cairo.LINE_CAP_ROUND)
    # Bogen
    c.set_source_rgb(*CREAM); c.set_line_width(56)
    c.arc(cx, cy, r, math.radians(200), math.radians(340)); c.stroke()
    # Skalenstriche
    c.set_line_width(26)
    for deg in (215, 245, 270, 295, 325):
        a = math.radians(deg)
        c.move_to(cx + math.cos(a) * (r - 95), cy + math.sin(a) * (r - 95))
        c.line_to(cx + math.cos(a) * (r - 140), cy + math.sin(a) * (r - 140))
        c.stroke()
    # Nadel
    a = math.radians(305)
    c.set_source_rgb(*GREEN_LIGHT); c.set_line_width(48)
    c.move_to(cx, cy); c.line_to(cx + math.cos(a) * (r - 60), cy + math.sin(a) * (r - 60)); c.stroke()
    c.arc(cx, cy, 62, 0, 2 * math.pi); c.fill()
    surf.write_to_png(path)


def tiles(path):
    """B: Vier Kacheln – die Bereiche des Cockpits, eine davon grün mit Haken."""
    surf, c = surface()
    c.set_source_rgb(*INK); c.paint()
    size, gap, r = 270, 56, 64
    x0 = (S - 2 * size - gap) / 2
    for i in range(4):
        x = x0 + (i % 2) * (size + gap)
        y = x0 + (i // 2) * (size + gap)
        rrect(c, x, y, size, size, r)
        c.set_source_rgb(*(GREEN if i == 0 else CREAM)); c.fill()
    # Haken in der grünen Kachel
    c.set_source_rgb(*CREAM); c.set_line_width(40)
    c.set_line_cap(cairo.LINE_CAP_ROUND); c.set_line_join(cairo.LINE_JOIN_ROUND)
    x, y = x0, x0
    c.move_to(x + 72, y + 142); c.line_to(x + 118, y + 190); c.line_to(x + 200, y + 92); c.stroke()
    surf.write_to_png(path)


def sunrise(path):
    """C: Tagesbogen – Sonne über dem Horizont, darunter zwei Zeilen wie eine Liste."""
    surf, c = surface()
    c.set_source_rgb(*CREAM); c.paint()
    c.set_line_cap(cairo.LINE_CAP_ROUND)
    cx, cy = 512, 520
    # Strahlen
    c.set_source_rgb(*GREEN); c.set_line_width(40)
    for deg in (200, 235, 270, 305, 340):
        a = math.radians(deg)
        c.move_to(cx + math.cos(a) * 225, cy + math.sin(a) * 225)
        c.line_to(cx + math.cos(a) * 300, cy + math.sin(a) * 300)
        c.stroke()
    # Halbe Sonne
    c.move_to(cx - 165, cy); c.arc(cx, cy, 165, math.pi, 2 * math.pi); c.close_path(); c.fill()
    # Horizont und Zeilen
    c.set_source_rgb(*INK); c.set_line_width(48)
    c.move_to(200, cy + 24); c.line_to(824, cy + 24); c.stroke()
    c.set_line_width(40)
    c.move_to(300, cy + 140); c.line_to(724, cy + 140); c.stroke()
    c.move_to(380, cy + 240); c.line_to(644, cy + 240); c.stroke()
    surf.write_to_png(path)


def hexrgb(h):
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))


def liste_gelingt(path):
    """E: „Liste, die gelingt“ – Sonne vor dem Blatt (Daniel, 17.12.2026). App-Symbol seit Build 21.
    Vorlage 100 × 100 aus der Roadmap, hier mal 10,24. Ecken rundet iOS selbst, keine Transparenz."""
    surf, c = surface()
    k = S / 100
    c.scale(k, k)
    c.set_source_rgb(*hexrgb("FFF3D6")); c.paint()
    # Blatt mit Rand
    rrect(c, 18, 22, 54, 62, 9)
    c.set_source_rgb(*hexrgb("FFFFFF")); c.fill_preserve()
    c.set_source_rgb(*hexrgb("E6DAB8")); c.set_line_width(2); c.stroke()
    # Zwei Zeilen
    c.set_line_cap(cairo.LINE_CAP_ROUND)
    c.set_source_rgb(*hexrgb("C9BFA6")); c.set_line_width(5)
    c.move_to(28, 36); c.line_to(58, 36); c.stroke()
    c.move_to(28, 48); c.line_to(50, 48); c.stroke()
    # Sonne vor dem Blatt
    c.set_source_rgb(*hexrgb("F7C766"))
    c.arc(76, 31, 12, 0, 2 * math.pi); c.fill()
    # Haken
    c.set_line_join(cairo.LINE_JOIN_ROUND)
    c.set_source_rgb(*GREEN); c.set_line_width(10)
    c.move_to(26, 64); c.line_to(40, 77); c.line_to(82, 36); c.stroke()
    surf.write_to_png(path)


if __name__ == "__main__":
    out = sys.argv[1]
    liste_gelingt(f"{out}/E-Liste-gelingt.png")
    gauge(f"{out}/A-Instrument.png")
    tiles(f"{out}/B-Kacheln.png")
    sunrise(f"{out}/C-Tagesbogen.png")
