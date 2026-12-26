"""Reads the "dmg" part of an app's mac-app.json and fills in what it leaves out.

Used by settings.py (what goes where) and make-dmg.sh (what render-background.swift draws), so that both agree.
"""

import json
import re
import sys

WIDTH = 660
ROW = 196  # the app and Applications
EXTRA_ROW = 390  # a folder below them


def load(path: str) -> dict:
    with open(path, encoding="utf-8") as file:
        config = json.load(file)
    dmg = config["dmg"]
    bundle = config["app"].rsplit("/", 1)[-1]
    extras = dmg.get("extras", [])
    items = dmg.get("items") or _usual_items(bundle, extras)
    items = [{**item, "source": item.get("source", item["name"])} for item in items]
    if not re.fullmatch(r"#[0-9a-fA-F]{6}", dmg["accent"]):
        raise SystemExit(f"{path}: accent must look like #e8467c")
    return {
        "title": dmg.get("title", config["name"]),
        "hint": dmg.get("hint", f"Drag {config['name']} into Applications, then open it from there."),
        "accent": dmg["accent"],
        "icon": f"{bundle}/Contents/Resources/{dmg['icon']}",
        "width": dmg.get("width", WIDTH),
        "height": dmg.get("height", 500 if extras else 400),
        "iconSize": dmg.get("iconSize", 112),
        "items": items,
        "arrows": dmg["arrows"] if "arrows" in dmg else [{"from": 262, "to": 400, "y": ROW}],
        "labels": dmg.get("labels", []),
    }


def _usual_items(bundle: str, extras: list) -> list:
    if len(extras) > 1:
        raise SystemExit("more than one extra: give every place in \"items\"")
    usual = [{"name": bundle, "x": 170, "y": ROW}, {"name": "Applications", "link": "/Applications", "x": 490, "y": ROW}]
    return usual + [{"name": name, "x": WIDTH // 2, "y": EXTRA_ROW} for name in extras]


if __name__ == "__main__":
    json.dump(load(sys.argv[1]), sys.stdout)
