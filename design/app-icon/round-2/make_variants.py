#!/usr/bin/env python3
"""Human + dog explorations. Writes variants/<name>.icon, sharing the dog,
strip and settings of the base icon (make_layers.py)."""
import copy, json, shutil
from pathlib import Path
import make_layers as base
from make_layers import CREAM, INK, DARK, BODY, COLLAR, FLIP_Y, g, path, head, ears, face

ROOT = Path(__file__).parent
SKIN, SKIN_DARK = "#CF7D08", "srgb:0.55000,0.37500,0.16000,1.00000"


def tilt(x, y, r, s):
    return f"translate({x} {y}) rotate({r}) scale({s}) translate(-512 -610)"


# 1. An arm reaching in from the top right, palm resting on the crown.
pat = path("M1100 -40 L850 56 C760 88 650 78 548 106 C462 130 394 168 368 214 C348 252 388 282 426 256 "
           "C466 230 506 224 542 236 C572 246 580 260 574 278 L570 290 C560 322 612 338 632 302 "
           "C650 266 668 238 704 230 C760 220 810 220 860 200 L1100 112 Z", SKIN)

# 2. An open palm under the chin, thumb on the cheek.
chin = path("M1100 672 C980 676 906 660 862 628 C850 580 826 536 786 508 C752 488 716 512 730 552 "
            "C744 590 744 618 722 634 C670 660 600 670 524 660 C456 652 404 628 372 594 "
            "C338 562 292 592 312 636 C346 702 438 744 540 752 H1100 Z", SKIN)

# 3. A person behind the dog, leaning in with an arm around it.
person = path("M876 236 C876 296 848 344 806 368 C808 396 824 408 856 420 C966 460 1016 580 1016 752 H420 "
              "C420 560 520 440 640 416 C664 410 676 396 674 372 C620 350 584 300 584 236 "
              "C584 154 650 92 730 92 C810 92 876 154 876 236 Z", SKIN)
hug = path("M1016 752 C1016 668 980 616 926 616 C876 618 862 664 800 672 C716 680 620 650 520 644 "
           "C462 642 430 660 430 690 C430 718 460 730 510 732 C610 736 700 744 760 752 Z", SKIN)

VARIANTS = {
    "1-pat": dict(t=tilt(500, 670, -7, 1.04), front=[("hand", pat)]),
    "2-chin": dict(t=tilt(512, 612, -7, 1.06), front=[("hand", chin)], collar=False),
    "3-hug": dict(t=tilt(410, 650, 7, 0.98), dx=-90, behind=[("person", person)], front=[("hand", hug)]),
}

for name, v in VARIANTS.items():
    dx = f"translate({v.get('dx', 0)} 0)"
    front, behind = v.get("front", []), v.get("behind", [])
    dog = [("face", g(v["t"], face)), ("ears", g(v["t"], ears)), ("head", g(v["t"], head))]
    body = [("collar", g(dx, COLLAR))] * v.get("collar", True) + [("body", g(dx, path(BODY, CREAM)))]
    stack = front + dog + body + behind  # front to back
    art = "".join(b for n, b in reversed(stack) if n not in ("body", "face"))
    reflection = (f'<clipPath id="strip"><rect y="{base.SEAM}" width="1024" height="{1024 - base.SEAM}"/></clipPath>'
                  f'<g clip-path="url(#strip)">{g(FLIP_Y, art)}</g>')
    art = dict(stack, reflection=reflection, caption=base.layers["caption"])

    out = ROOT / "variants" / f"{name}.icon"
    shutil.rmtree(out, ignore_errors=True)
    (out / "Assets").mkdir(parents=True)
    for n, b in art.items():
        (out / "Assets" / f"{n}.svg").write_text(
            f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{b}</svg>\n')
    shutil.copy(base.OUT / "strip.svg", out / "Assets")

    doc = json.loads((ROOT / "AppIcon.icon/icon.json").read_text())
    old = {l["name"]: l for grp in doc["groups"] for l in grp["layers"]}

    def layer(n):
        l = copy.deepcopy(old.get(n.capitalize(), {"glass": n != "body", "image-name": f"{n}.svg", "name": n.capitalize()}))
        if n in ("hand", "hands", "person"):
            l["fill-specializations"] = [{"appearance": "dark", "value": {"solid": SKIN_DARK}},
                                         {"appearance": "tinted", "value": {"solid": "srgb:0.36000,0.36000,0.36000,1.00000"}}]
        return l
    doc["groups"][2]["layers"] = [layer(n) for n, _ in front + dog]
    doc["groups"][3]["layers"] = [layer(n) for n, _ in [("reflection", "")] + body + behind]
    (out / "icon.json").write_text(json.dumps(doc, indent=2))
