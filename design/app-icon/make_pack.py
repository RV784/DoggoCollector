#!/usr/bin/env python3
"""One human, many dogs. Writes variants/<name>.icon, sharing the strip and
settings of the base icon (make_layers.py)."""
import json, shutil
from pathlib import Path
import make_layers as base
from make_layers import CREAM, INK, HEAD, EAR_L, BODY, FLIP_Y, MIRROR_X, g, path

ROOT = Path(__file__).parent
SKY, SKIN, HAIR = "#B7E1EA", "#C9782E", "#6B3A0C"
TAN, TAN_DARK, COCOA = "#C98B52", "#9C6330", "#4A3222"


def line(d, w, c):
    return f'<path d="{d}" fill="none" stroke="{c}" stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round"/>'


def at(x, y, r, s):
    """Place a dog's head: (x, y) is its chin."""
    return f"translate({x} {y}) rotate({r}) scale({s}) translate(-512 -610)"


def both(b):
    return b + g(MIRROR_X, b)


NOSE = path("M512 402 C552 402 576 414 576 436 C576 464 540 484 512 484 C484 484 448 464 448 436 C448 414 472 402 512 402 Z", INK)
SMILE = line("M512 484 V508 C506 542 452 548 430 518 M512 508 C518 542 572 548 594 518", 21, INK)
MUZZLE = f'<ellipse cx="512" cy="500" rx="134" ry="112" fill="{CREAM}"/>'


def eyes(c):
    return line("M376 372 Q412 338 448 372", 24, c) + line("M576 372 Q612 338 648 372", 24, c)


FLOPPY = both(g("rotate(5 392 180)", path(EAR_L, INK)))
UPRIGHT = (path("M318 350 C292 244 280 140 298 82 C308 54 334 52 358 72 C414 116 462 156 492 200 Z", TAN)
           + path("M340 262 C326 200 320 150 326 116 C364 146 396 174 420 204 Z", TAN_DARK))
FOLDED = (path("M706 350 C730 262 734 196 716 146 C668 134 580 150 532 200 Z", TAN)
          + path("M584 158 C640 118 706 112 738 142 C778 180 800 238 792 274 C786 298 762 300 742 284 C700 248 650 200 584 158 Z", TAN_DARK))
POINTY = UPRIGHT + FOLDED
SMALL = both(g("rotate(16 392 180)", g("translate(120 58) scale(0.72)", path(EAR_L, INK))))

# coat -> (body colour, ears drawn in front of the head?, ears, head, face)
DOGS = {
    "cream": (CREAM, True, FLOPPY, path(HEAD, CREAM), eyes(INK) + SMILE + NOSE),
    "indie": (TAN, False, POINTY, path(HEAD, TAN), MUZZLE + eyes(INK) + SMILE + NOSE),
    "cocoa": (COCOA, True, SMALL, path(HEAD, COCOA), MUZZLE + eyes(CREAM) + SMILE + NOSE),
}


def dog(coat, x, y, r, s, bx=None, bs=None):
    """Returns (front-to-back head layers, body layer)."""
    colour, ears_front, ears, head, face = DOGS[coat]
    t, bs = at(x, y, r, s), bs or s
    ear = (f"{coat}-ears", g(t, ears), coat != "indie" and "ears")
    skull = (f"{coat}-head", g(t, head), coat == "cocoa" and "cocoa")
    layers = [(f"{coat}-face", g(t, face), None)] + ([ear, skull] if ears_front else [skull, ear])
    body = (f"{coat}-body", g(f"translate({bx or x} {base.SEAM}) scale({bs}) translate(-512 -{base.SEAM})", path(BODY, colour)),
            coat == "cocoa" and "cocoa")
    return layers, body


def mitt(x, y, r=0, s=1.0, flip=False):
    b = path("M-40 -37 C10 -44 70 -48 118 -42 C152 -38 170 -20 170 2 C170 28 150 44 116 45 C66 47 10 44 -40 38 Z", SKIN)
    return g(f"translate({x} {y}) rotate({r}) scale({-s if flip else s} {s})", b)


def person(x, y, s=1.0, shoulders=400):
    """Head (hair + face) centred on x, and a torso down to the glass."""
    hair = path("M392 262 C366 110 440 36 544 36 C652 36 712 116 688 262 C680 286 664 288 656 266 C650 236 634 210 606 190 "
                "C560 226 490 240 432 232 C424 242 422 254 420 268 C414 288 398 284 392 262 Z", HAIR)
    skull = f'<ellipse cx="540" cy="216" rx="128" ry="150" fill="{SKIN}"/>'
    t = f"translate({x} {y}) scale({s}) translate(-540 -36)"
    top, w = y + 300 * s, shoulders
    torso = path(f"M{x - w} 752 C{x - w} {top + 130} {x - w * .55} {top + 20} {x - 60} {top} H{x + 60} "
                 f"C{x + w * .55} {top + 20} {x + w} {top + 130} {x + w} 752 Z", SKY)
    return [("hair", g(t, hair), None), ("skull", g(t, skull), "skull"), ("torso", torso, "torso")]


def side_hug(second_pup=False):
    """The chosen side hug, plus one or two small dogs in front."""
    main, main_body = dog("cream", 494, 612, 8, 0.90, bx=486)
    pup, pup_body = dog("indie", 206, 742, -8, 0.60, bx=206, bs=0.62)
    hair = path("M598 290 C574 140 650 66 758 70 C872 74 932 160 910 280 C904 312 886 320 878 292 C868 246 850 214 816 194 "
                "C760 222 690 226 632 214 C622 240 622 262 620 292 C614 316 602 312 598 290 Z", HAIR)
    skull = f'<ellipse cx="742" cy="262" rx="130" ry="150" fill="{SKIN}"/>'
    torso = path("M520 752 C520 560 620 420 790 410 C950 410 1050 540 1060 752 Z", SKY)
    sleeve = path("M1070 752 C1080 640 1020 560 950 574 C890 590 880 650 820 656 C780 660 740 654 702 640 L680 744 C740 752 800 752 830 752 Z", SKY)
    behind = [("hair", g("translate(62 -26)", hair), None), ("skull", g("translate(62 -26)", skull), "skull"), ("torso", torso, "torso")]
    if second_pup:
        extra, extra_body = dog("cocoa", 822, 744, 6, 0.52)
        # Its body goes in front of the sleeve, so it joins the front group.
        pup = extra + [extra_body] + pup
    return pup + [("sleeve", sleeve, "sleeve"), ("hand", mitt(694, 692, flip=True), "hand")] + main, [pup_body, main_body] + behind


def pack():
    """Three dogs, the cream one leading, person behind them all."""
    a, a_body = dog("cream", 512, 728, -5, 0.72, bx=512)
    b, b_body = dog("indie", 206, 596, -6, 0.62, bx=190, bs=0.8)
    c, c_body = dog("cocoa", 812, 594, 5, 0.58, bx=832, bs=0.8)
    hands = mitt(40, 700, 6, 0.84) + mitt(984, 700, -6, 0.84, flip=True)
    return a + [("hands", hands, "hand")] + b + c, [a_body, b_body, c_body] + person(512, 44, 0.92, 450)


VARIANTS = {"1-hug-and-pup": side_hug(), "2-hug-and-two-pups": side_hug(True), "3-pack-of-three": pack()}

# role -> (dark fill, tinted grey); a layer without a role keeps its own colours.
ROLES = {"ears": ("0.87843,0.55686,0.04314", .55), "cocoa": ("0.47,0.33,0.22", .42), "torso": ("0.36,0.49,0.52", .30),
         "sleeve": ("0.43,0.58,0.61", .38), "skull": (None, .45), "hand": (None, .50)}


def write(name, front, behind):
    art = "".join(b for n, b, _ in reversed(front + behind) if not n.endswith(("cream-body", "indie-body", "face")))
    clip = (f'<clipPath id="strip"><rect y="{base.SEAM}" width="1024" height="{1024 - base.SEAM}"/></clipPath>'
            f'<g clip-path="url(#strip)">{g(FLIP_Y, art)}</g>')
    out = ROOT / "variants" / f"{name}.icon"
    shutil.rmtree(out, ignore_errors=True)
    (out / "Assets").mkdir(parents=True)
    lower = [("reflection", clip, None)] + behind
    for n, b, _ in front + lower + [("caption", base.layers["caption"], None)]:
        (out / "Assets" / f"{n}.svg").write_text(
            f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{b}</svg>\n')
    shutil.copy(base.OUT / "strip.svg", out / "Assets")

    def layer(n, _, role, glass_body=False):
        l = {"glass": glass_body or not n.endswith(("face", "body", "reflection")), "image-name": f"{n}.svg", "name": n.replace("-", " ").capitalize()}
        if role:
            dark, grey = ROLES[role]
            l["fill-specializations"] = [{"appearance": "dark", "value": {"solid": f"srgb:{dark},1.00000"}}] * bool(dark) \
                + [{"appearance": "tinted", "value": {"solid": f"srgb:{grey},{grey},{grey},1.00000"}}]
        return l
    doc = json.loads((ROOT / "AppIcon.icon/icon.json").read_text())
    doc["groups"][2].update(name="Dogs and hands", layers=[layer(*x, glass_body=x[0].endswith("body")) for x in front])
    doc["groups"][3].update(name="Bodies and person", layers=[layer(*x) for x in lower])
    (out / "icon.json").write_text(json.dumps(doc, indent=2))


for name, (front, behind) in VARIANTS.items():
    write(name, front, behind)
