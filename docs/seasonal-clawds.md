---
aliases: [Seasonal Clawds, Holiday hats, Santa hat, Witch hat, Party hat, Outfits]
tags: [feature, sprites, settings]
---

# Seasonal Clawds

A few times a year, every Clawd dresses up. That covers the Touch Bar, the desktop pet, and the smaller subagent Clawds.

| Outfit | Occasion | First day | Last day | `CLAWD_OUTFIT` |
|---|---|---|---|---|
| Heart, balanced on his head | Valentine's Day | February 10 | February 14 | `heart` |
| Green top hat | St. Patrick's Day | March 15 | March 17 | `topHat` |
| Party hat | Clawd's birthday | May 30 | May 31 | `partyHat` |
| Witch hat | Halloween | October 24 | October 31 | `witchHat` |
| Santa hat | The holidays | December 1 | January 6 | `santaHat` |

![Every outfit on six Clawds in different poses and colours](../assets/seasonal-clawds.png)

Both days are included. Clawd's birthday is the date of this repository's first commit, May 30, 2026; he keeps the hat on for a second day.

Back to [the index](README.md).

## Turning it off

Open **Settings…** from the menu bar and uncheck **Appearance › Seasonal Clawds**. It's on by default, and the choice is remembered across launches. It takes effect right away: every Clawd on screen, on the Touch Bar and the desktop, swaps its sprite. The caption under the checkbox says what Clawds are wearing and until when or, between seasons, what comes next.

The season is read from your Mac's date each time a Clawd changes sprite, so hats go on (or come off) at the first state change after midnight.

## Mixing them all year

Check **Appearance › Mix all outfits, all year** and each Clawd wears an outfit of his own, picked at random, whatever the date. It's off by default, and it needs Seasonal Clawds on.

- Outfits are dealt like cards: the first five Clawds all wear something different before any outfit comes up again.
- A Clawd keeps his outfit while he works, rests and jumps, and wears the same one on the Touch Bar and the desktop.
- Unchecking and checking the box again deals a new mix. So does restarting Clawd.

A mix keeps more sprites in memory than a single season's outfit, since the same animation in two outfits is two sets of frames. Only the ones on screen and a few recent ones are kept.

## Trying one out of season

Launch Clawd with `CLAWD_OUTFIT` set to a name from the table. It wins over the date and the setting. `CLAWD_OUTFIT=none` keeps every outfit off. The caption in Settings still goes by the date.

```bash
CLAWD_OUTFIT=witchHat Clawd.app/Contents/MacOS/Clawd
```

## How it works

There's no hat-wearing copy of each GIF. The hat is drawn on top of the bundled sprites, frame by frame, when a sprite is first decoded (`SpriteFrames.decode`):

1. **Taking off other headgear.** In two sprites Clawd already wears something on his head: the hard hat while building (`Write`/`Edit`) and a cap while carrying. They'd poke out around a hat, and a session's tint would turn them into a pastel blob. Those pixels are taken out of the frames, picked by colour (the hard hat's oranges, the cap's blues and its yellow badge) and only near the head, along with the few blended pixels along their edges. Where the headgear covered his head, it's painted over in body colour; where it stuck out, it's cleared. That leaves a whole, bare head, so it works for a heart that covers almost none of it as well as for a wide brim. The search stops short of the box Clawd carries, which is the cap's blue (`Headgear.bySprite`).
2. **Finding the head.** Clawd's body is one flat colour (`#dd876c`) in every upstream sprite. In each frame, the head's top is the first row with a long unbroken run of that colour, and its edges come from the rows just below. A prop that hides part of the head (the debugger's magnifier, a broom) is handled by trusting the edge that touches the background and measuring a normal-width head from it. A frame with no visible head reuses the nearest frame's spot, so the hat never flickers (`ClawdHead`).
3. **Making room.** Some sprites have the head at the very top of the GIF (dozing, the debugger, headphones), or close to its side. Those canvases grow upward just enough for the hat, and sideways by the same amount on both sides. Clawd stands on the same spot as before.
4. **Drawing.** Each hat is a small pixel-art grid (`Hat`) scaled to the sprites' grid of ~6.7 GIF pixels per art pixel, so it matches Clawd's chunky pixels. Frames where the hat sits in the same spot share one image.
5. **Playing.** The hat lives in its own layer over the sprite (`MascotTroupe.OutfitView`), playing the same keyframes in the same Core Animation transaction, so it moves in step with Clawd. Keeping it out of the sprite's view keeps the session's colour tint off it: a purple Clawd still wears a red heart.

Dressed sprites are cached separately from plain ones (`SpriteFrameCache` keys on sprite and outfit). In season, plain sprites are never decoded, so memory use stays about the same.

### How tall a hat can be

Seven art pixels, one of them over the head. The Touch Bar shows 120 GIF pixels above the ground, and a Clawd standing up in a hat that tall reaches 118. The desktop pet window is 192 GIF pixels tall, and the happy sprite's jump reaches 187. The witch hat stays within that by bending its tip and making up for it with a wide brim. Two sprites do leave the Touch Bar's visible strip at the top of a jump: in the happy one Clawd's own head goes past it, hat or no hat, and in the double jump a hat's tip does, by less than a point.

## Adding another outfit

1. Add a case to `Outfit`, with its `season`, its `hat`, and its words for the Settings caption. The case's name is what `CLAWD_OUTFIT` takes. Seasons can't overlap.
2. Draw it as a `Hat`: rows of characters, a colour for each, and the column that lines up with the left edge of Clawd's 11-pixel-wide head. The bottom row covers the top of his head.

Nothing else changes. `OutfitTests` checks every outfit on every sprite: nothing cut off on the canvas, in the desktop pet window or on the Touch Bar, and no headgear left underneath.
