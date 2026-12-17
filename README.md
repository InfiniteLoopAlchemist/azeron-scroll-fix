# azeron-scroll-fix

Smooth, reliable scrolling for the Azeron Cyro's scroll wheel on macOS.

The Cyro's wheel misbehaves on the Mac in two ways:

- During a fast spin it sends a stray notch in the opposite direction, about 40 ms after the real ones, so the page jerks back.
- Each physical click sends anywhere from 0 to 3 notches, so some clicks jump far and some do not move at all.

This small background program fixes both:

- Drops a notch that reverses direction within 120 ms of the last one.
- Turns every notch into a fixed distance on one continuous glide, so uneven clicks even out and a click that sent nothing still has movement under it.
- Touches only notched wheels. Trackpad and Magic Mouse scrolling pass straight through.
- In World of Warcraft it only drops the stray notches and adds no smoothing, so camera zoom feels the same.

## Build

```sh
swiftc -O main.swift -o azeron-scroll-fix
codesign -s - -f -i com.ila.azeron-scroll-fix azeron-scroll-fix
./azeron-scroll-fix --selftest
```

## Run

```sh
./azeron-scroll-fix
```

The first run needs Accessibility permission (System Settings, Privacy and Security, Accessibility). Rebuilding changes the binary's signature, so the permission may need granting again.

To start it at login, fill in `com.ila.azeron-scroll-fix.plist` and load it:

```sh
sed -e "s|__BIN__|$PWD/azeron-scroll-fix|" -e "s|__LOG__|$HOME/Library/Logs/azeron-scroll-fix.log|" com.ila.azeron-scroll-fix.plist > ~/Library/LaunchAgents/com.ila.azeron-scroll-fix.plist
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.ila.azeron-scroll-fix.plist
```

## Settings

Environment variables, all optional:

| Variable | Default | Meaning |
|---|---|---|
| `AZ_SCROLL_STEP` | 221 | Pixels per notch |
| `AZ_SCROLL_GLIDE` | 0.25 | Glide time constant, seconds |
| `AZ_SCROLL_WINDOW` | 0.12 | Stray reverse notch window, seconds |
| `AZ_SCROLL_DEBUG` | unset | Set to log every notch, kept or dropped |
