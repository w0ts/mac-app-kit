# dmgbuild settings, from the app's mac-app.json (see layout.py). Needs -D config, folder and background.
import os
import sys

sys.path.insert(0, defines["kit"])
import layout

_layout = layout.load(defines["config"])
_folder = defines["folder"]

background = defines["background"]
files = [(os.path.join(_folder, i["source"]), i["name"]) for i in _layout["items"] if "link" not in i]
symlinks = {i["name"]: i["link"] for i in _layout["items"] if "link" in i}
icon_locations = {i["name"]: (i["x"], i["y"]) for i in _layout["items"]}
icon = os.path.join(_folder, _layout["icon"])
# No hide_extensions: it marks the app in a way that breaks its signature (codesign --strict).

format = "UDZO"
filesystem = "HFS+"

# 68 points taller than the image: that much goes to the title and tab bars.
window_rect = ((200, 120), (_layout["width"], _layout["height"] + 68))
default_view = "icon-view"
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
icon_size = _layout["iconSize"]
text_size = 13
arrange_by = None
