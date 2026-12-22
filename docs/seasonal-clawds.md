---
aliases: [Seasonal Clawds, Holiday hats, Santa hat]
tags: [feature, sprites, settings]
---

# Seasonal Clawds

From December 1 to January 6, every Clawd wears a pixel-art Santa hat. That covers the Touch Bar, the desktop pet, and the smaller subagent Clawds.

Back to [the index](README.md).

## Turning it off

Open **Settings…** from the menu bar and uncheck **Appearance › Seasonal Clawds**. It's on by default, and the choice is remembered across launches. It takes effect right away: every Clawd on screen, on the Touch Bar and the desktop, swaps its sprite. Outside the season the setting changes nothing you can see.

The season is read from your Mac's date each time a Clawd changes sprite, so hats go on (or come off) at the first state change after midnight.

To try the hat out of season, launch Clawd with `CLAWD_OUTFIT=santaHat`. `CLAWD_OUTFIT=none` keeps it off whatever the date or the setting.

```bash
CLAWD_OUTFIT=santaHat Clawd.app/Contents/MacOS/Clawd
```

## How it works

There's no hat-wearing copy of each GIF. The hat is drawn on top of the bundled sprites, frame by frame, when a sprite is first decoded:

1. **Finding the head.** Clawd's body is one flat colour (`#dd876c`) in every upstream sprite. In each frame, the head's top is the first row with a wide run of that colour, and its edges come from the rows just below. A prop that hides part of the head (the debugger's magnifier, the hard hat, a broom) is handled by trusting the edge that touches the background and measuring a normal-width head from it. A frame with no visible head reuses the nearest frame's spot, so the hat never flickers.
2. **Making room.** Some sprites have the head at the very top of the GIF (dozing, the debugger, headphones). Those canvases grow upward just enough for the hat. Clawd stands on the same ground as before, so nothing else moves.
3. **Drawing.** The hat is a 15 × 7 pixel-art grid (`SantaHat.art`) scaled to the sprites' grid of ~6.7 GIF pixels per art pixel, so it matches Clawd's chunky pixels. Frames where the hat sits in the same spot share one image.
4. **Taking off other headgear.** In two sprites Clawd already wears something on his head: the hard hat while building (`Write`/`Edit`) and a cap while carrying. Both are wider than the Santa hat and poked out around it, and a session's tint turned them into a pastel blob. With the Santa hat on, those pixels are taken out of the frames, picked by colour (the hard hat's oranges, the cap's blues and its yellow badge) and only near the head. Where the headgear covered his head, it's painted over in body colour; where it stuck out, it's cleared. The search stops short of the box Clawd carries, which is the cap's blue (`SantaHat.headgear`).
4. **Playing.** The hat lives in its own layer over the sprite (`MascotTroupe.OutfitView`), playing the same keyframes in the same Core Animation transaction, so it moves in step with Clawd. Keeping it out of the sprite's view keeps the session's colour tint off it: a purple Clawd still wears a red hat.

Hatted sprites are cached separately from plain ones (`SpriteFrameCache` keys on sprite and outfit). In season, plain sprites are never decoded, so memory use stays about the same.

The desktop pet window is 192 sprite pixels tall, up from 176, so the happy sprite's hat isn't cut off at the top of a jump.

## Adding another outfit

`Outfit` holds the outfits and their dates. A new one needs a case, its dates in `Outfit.inSeason`, and its own art and placement, as `SantaHat` has. `SpriteFrames.decode` is where the art gets drawn.
