#!/usr/bin/env python3
"""Writes the icon's vector layers into AppIcon.icon/Assets.

Canvas is 1024 x 1024. The icon's own rounded shape is the dog card: photo
above y = SEAM, glass caption strip below (same 74:26 split as DoggoCardView).
"""
from pathlib import Path

OUT = Path(__file__).parent / "AppIcon.icon" / "Assets"
SEAM = 752
CREAM, INK, DARK, WHITE = "#FDEFDC", "#2B2013", "#E08E0B", "#FFFFFF"

HEAD = ("M512 150 C612 150 690 196 716 288 C730 338 722 392 716 436 "
        "C706 540 624 622 512 622 C400 622 318 540 308 436 "
        "C302 392 294 338 308 288 C334 196 412 150 512 150 Z")
EAR_L = ("M392 164 C330 134 246 156 204 226 C158 304 146 420 170 500 "
         "C184 548 232 562 266 526 C318 470 324 372 346 300 "
         "C360 252 384 214 408 192 C418 182 408 172 392 164 Z")
BODY = f"M412 560 C388 650 214 648 178 {SEAM} C214 856 388 854 412 944 H612 C636 854 810 856 846 {SEAM} C810 648 636 650 612 560 Z"
COLLAR = (f'<path d="M358 598 Q512 726 666 598" fill="none" stroke="{DARK}" '
          'stroke-width="72" stroke-linecap="round"/>')
NOSE = "M512 432 C552 432 584 446 584 474 C584 508 546 536 512 536 C478 536 440 508 440 474 C440 446 472 432 512 432 Z"


def path(d, fill, t=""):
    return f'<path d="{d}" fill="{fill}"{f" transform={chr(34)}{t}{chr(34)}" if t else ""}/>'


MIRROR_X = "matrix(-1 0 0 1 1024 0)"
FLIP_Y = f"matrix(1 0 0 -1 0 {2 * SEAM})"

# Scout's curious head tilt; the head is also slightly larger than the paths.
HEAD_T = "translate(526 610) rotate(-7) scale(1.1) translate(-512 -610)"


def g(t, body):
    return f'<g transform="{t}">{body}</g>'


head = path(HEAD, CREAM)
ears = path(EAR_L, INK) + path(EAR_L, INK, MIRROR_X)
face = path(NOSE, INK) + "".join(f'<circle cx="{x}" cy="372" r="35" fill="{INK}"/>' for x in (418, 606))

layers = {
    "body": path(BODY, CREAM),
    "collar": COLLAR,
    "head": g(HEAD_T, head),
    "ears": g(HEAD_T, ears),
    "face": g(HEAD_T, face),
    # The dog upside down under the glass, as in the grid cards' footer.
    "reflection": g(FLIP_Y, COLLAR + g(HEAD_T, head + ears)),
    # The dog's name on the card.
    "caption": f'<rect x="172" y="846" width="400" height="72" rx="36" fill="{INK}"/>',
}

OUT.mkdir(parents=True, exist_ok=True)
for name, body in layers.items():
    (OUT / f"{name}.svg").write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{body}</svg>\n')
# Wider than the canvas, so the glass rim only shows along the seam.
(OUT / "strip.svg").write_text(
    f'<svg xmlns="http://www.w3.org/2000/svg" width="1224" height="400" viewBox="0 0 1224 400"><rect width="1224" height="400" fill="{WHITE}"/></svg>\n')
