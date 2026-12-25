# Finder positions are in points. dmgbuild combines background.png and background@2x.png.
format = "UDZO"
files = [(defines["app"], "MacPulse.app")]
symlinks = {"Applications": "/Applications"}
background = defines["background"]
window_rect = ((220, 160), (640, 464))
icon_size = 128
text_size = 14
icon_locations = {"MacPulse.app": (150, 195), "Applications": (490, 195)}
