#!/usr/bin/env python3
"""Round 4: a content dog being hugged, in three expressions. Writes variants/<name>.icon, sharing the
strip and settings of the base icon (make_layers.py)."""
import copy, json, shutil
from pathlib import Path
import make_layers as base
from make_layers import CREAM, INK, HEAD, EAR_L, BODY, FLIP_Y, MIRROR_X, g, path

ROOT = Path(__file__).parent
PINK = "#F2777B"          # DoggoColor.heartPink
SKY = "#B7E1EA"           # DoggoColor.sky
SKIN, HAIR, TONAL = "#C9782E", "#6B3A0C", "#CF7D08"


def line(d, w, c):
    return f'<path d="{d}" fill="none" stroke="{c}" stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round"/>'


def tilt(x, y, r, s):
    return f"translate({x} {y}) rotate({r}) scale({s}) translate(-512 -610)"


# --- Happy dog, in the base icon's head coordinates ---
ear = g("rotate(5 392 180)", path(EAR_L, INK))
ears = ear + g(MIRROR_X, ear)
head = path(HEAD, CREAM)
nose = path("M512 402 C552 402 576 414 576 436 C576 464 540 484 512 484 C484 484 448 464 448 436 C448 414 472 402 512 402 Z", INK)
open_eyes = "".join(f'<circle cx="{x}" cy="362" r="33" fill="{INK}"/><circle cx="{x + 11}" cy="350" r="11" fill="#FFFFFF"/>' for x in (414, 610))
closed_eyes = line("M376 372 Q412 338 448 372", 24, INK) + line("M576 372 Q612 338 648 372", 24, INK)
smile = line("M512 484 V508 C506 542 452 548 430 518 M512 508 C518 542 572 548 594 518", 21, INK)
blep = path("M484 532 C500 526 524 526 540 532 V556 C540 574 528 584 512 584 C496 584 484 574 484 556 Z", PINK)
FACES = {
    "1-soft-smile": open_eyes + smile + nose,
    "2-tiny-tongue": open_eyes + blep + smile + nose,
    "3-cosy": closed_eyes + smile + nose,
}


def mitt(x, y, skin, flip=False):
    """A simple rounded hand. (x, y) is the wrist; points right, or left when flipped."""
    b = path("M-40 -37 C10 -44 70 -48 118 -42 C152 -38 170 -20 170 2 C170 28 150 44 116 45 C66 47 10 44 -40 38 Z", skin)
    return g(f"translate({x} {y}) scale({-1 if flip else 1} 1)", b)


def side_hug(shirt, skin, hair):
    """Person beside the dog, cheek against its head."""
    skull = f'<ellipse cx="742" cy="262" rx="130" ry="150" fill="{skin}"/>'
    locks = path("M598 290 C574 140 650 66 758 70 C872 74 932 160 910 280 C904 312 886 320 878 292 C868 246 850 214 816 194 C760 222 690 226 632 214 C622 240 622 262 620 292 C614 316 602 312 598 290 Z", hair)
    torso = path("M470 752 C470 560 590 420 760 410 C930 410 1040 540 1050 752 Z", shirt)
    sleeve = path("M1060 752 C1070 640 1010 560 940 574 C880 590 870 650 800 656 C750 660 700 652 652 640 L628 744 C700 752 780 752 820 752 Z", shirt)
    hand = mitt(640, 690, skin, flip=True)
    return [("hair", locks), ("skull", skull), ("torso", torso)], [("sleeve", sleeve), ("hand", hand)]


def back_hug(shirt, skin, hair):
    """Person behind the dog, both arms around it; the dog hides their face."""
    skull = f'<ellipse cx="540" cy="210" rx="132" ry="150" fill="{skin}"/>'
    locks = path("M392 250 C366 110 440 36 544 36 C652 36 712 116 684 250 C676 280 664 284 658 262 C650 210 630 176 590 160 C540 184 470 180 430 172 C418 196 418 226 414 258 C410 282 396 276 392 250 Z", hair)
    torso = path("M76 752 C60 520 170 372 400 344 H640 C860 372 964 520 948 752 Z", shirt)
    left = path("M66 752 C56 676 96 616 164 624 C250 636 320 656 398 644 C424 642 434 660 434 694 C434 730 424 752 400 752 Z", shirt)
    right = path("M958 752 C968 676 928 616 860 624 C780 636 700 656 600 646 C570 646 560 660 560 694 C560 730 570 752 596 752 Z", shirt)
    hands = mitt(436, 700, skin)
    locks = g("translate(4 -10)", locks)
    return [("hair", locks), ("skull", skull), ("torso", torso)], [("hands", hands), ("sleeve", left + right)]


VARIANTS = {n: dict(t=tilt(512, 644, -6, 0.93), dx=0, face=f, human=back_hug(SKY, SKIN, HAIR))
            for n, f in FACES.items()}
DARK_FILL = {"torso": "0.36,0.49,0.52", "sleeve": "0.43,0.58,0.61"}
TINT_FILL = {"torso": 0.30, "sleeve": 0.38, "skull": 0.45, "hand": 0.50, "hands": 0.50}

for name, v in VARIANTS.items():
    behind, front = v["human"]
    dog = [("face", g(v["t"], v["face"])), ("ears", g(v["t"], ears)), ("head", g(v["t"], head))]
    body = [("body", g(f"translate({v['dx']} 0)", path(BODY, CREAM)))]
    # The person's far layers sit behind the dog's body; arms in front of it.
    stack = front + dog + body + behind
    art = "".join(b for n, b in reversed(stack) if n not in ("body", "face"))
    reflection = (f'<clipPath id="strip"><rect y="{base.SEAM}" width="1024" height="{1024 - base.SEAM}"/></clipPath>'
                  f'<g clip-path="url(#strip)">{g(FLIP_Y, art)}</g>')
    svgs = dict(stack, reflection=reflection, caption=base.layers["caption"])

    out = ROOT / "variants" / f"{name}.icon"
    shutil.rmtree(out, ignore_errors=True)
    (out / "Assets").mkdir(parents=True)
    for n, b in svgs.items():
        (out / "Assets" / f"{n}.svg").write_text(
            f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{b}</svg>\n')
    shutil.copy(base.OUT / "strip.svg", out / "Assets")

    doc = json.loads((ROOT / "AppIcon.icon/icon.json").read_text())
    old = {l["name"]: l for grp in doc["groups"] for l in grp["layers"]}

    def layer(n):
        l = copy.deepcopy(old.get(n.capitalize(), {"glass": n != "body", "image-name": f"{n}.svg", "name": n.capitalize()}))
        spec = []
        if n in DARK_FILL and "tonal" not in name:
            spec.append({"appearance": "dark", "value": {"solid": "srgb:" + DARK_FILL[n] + ",1.00000"}})
        if n in TINT_FILL:
            spec.append({"appearance": "tinted", "value": {"solid": "srgb:" + ",".join([str(TINT_FILL[n])] * 3) + ",1.00000"}})
        if spec:
            l["fill-specializations"] = spec
        return l
    doc["groups"][2]["layers"] = [layer(n) for n, _ in front + dog]
    doc["groups"][3]["layers"] = [layer(n) for n in ["reflection", "body"] + [n for n, _ in behind]]
    (out / "icon.json").write_text(json.dumps(doc, indent=2))
