# HearingProtection

![HearingProtection red speaker icon](icon.svg)

Minimal background macOS app that draws a red (`#a01010`) click-through speaker overlay at `(1292.75, 16.25)` whenever system output volume is above 50% (and not muted).

- **No permissions required** (uses fixed top-left coordinates `1290, 16`).
- **Event-driven** via CoreAudio property listeners (no polling timer).
- **Click-through** so clicking the overlay still hits the native macOS Sound menu (HomePod/AirPlay unaffected).
- **No Dock icon or extra menu bar icon** (`LSUIElement = true`).

## Build

```bash
chmod +x build.sh
./build.sh
```

This creates `build/HearingProtection.app`.

## Run

```bash
open build/HearingProtection.app
```

You can also override position or threshold when launching the binary directly:

```bash
./build/HearingProtection.app/Contents/MacOS/HearingProtection --x 1290 --y 16 --threshold 0.5
```

## Quit

Since there is no Dock or menu bar icon:

```bash
killall HearingProtection
```

(Or quit it from Activity Monitor.)
