#!/usr/bin/env python3
"""Round 3: a happy dog being hugged. Writes variants/<name>.icon, sharing the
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
ear = g("rotate(13 392 180)", path(EAR_L, INK))
ears = ear + g(MIRROR_X, ear)
head = path(HEAD, CREAM)
eyes = line("M370 372 Q412 312 454 372", 27, INK) + line("M570 372 Q612 312 654 372", 27, INK)
nose = path("M512 388 C548 388 570 398 570 418 C570 444 536 462 512 462 C488 462 454 444 454 418 C454 398 476 388 512 388 Z", INK)
mouth = path("M400 476 C396 462 412 454 424 464 C450 486 484 492 512 476 C540 492 574 486 600 464 "
             "C612 454 628 462 624 476 C614 552 572 594 512 594 C452 594 410 552 400 476 Z", INK)
tongue = path("M512 530 C548 518 574 534 570 562 C566 600 544 616 512 616 C480 616 458 600 454 562 C450 534 476 518 512 530 Z", PINK)
face = mouth + tongue + nose + eyes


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


VARIANTS = {
    "A-side-hug": dict(t=tilt(404, 640, 8, 1.0), dx=-100, human=side_hug(SKY, SKIN, HAIR)),
    "B-back-hug": dict(t=tilt(512, 644, -6, 0.93), dx=0, human=back_hug(SKY, SKIN, HAIR)),
    "C-back-hug-tonal": dict(t=tilt(512, 644, -6, 0.93), dx=0, human=back_hug(TONAL, "#A85B08", "#7E4306")),
}
DARK_FILL = {"torso": "0.36,0.49,0.52", "sleeve": "0.43,0.58,0.61"}
TINT_FILL = {"torso": 0.30, "sleeve": 0.38, "skull": 0.45, "hand": 0.50, "hands": 0.50}

for name, v in VARIANTS.items():
    behind, front = v["human"]
    dog = [("face", g(v["t"], face)), ("ears", g(v["t"], ears)), ("head", g(v["t"], head))]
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
