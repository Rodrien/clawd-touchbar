---
aliases: [Playful Clawds, High-fives, Throwing Clawds, Compaction squeeze]
tags: [feature, animation, settings]
---

# Playful Clawds

Three small bits of play on top of the session states: Clawds high-five when they meet, desktop Clawds can be picked up and thrown, and a Clawd squeezes like an accordion while its conversation is compacted.

Back to [the index](README.md).

## High-fives

When two Clawds walk into each other in the same lane, and both are **idle** or **waiting for you** (`awaiting`), they stop, jump together with the happy sprite for about a second and a half, then walk off the way they came. It works on the Touch Bar and the desktop pet, subagent Clawds included.

- **Busy Clawds don't play.** One that is thinking, working, asking, sleeping or showing an error walks past the other. A high-five never hides what a session is doing.
- **A new state ends it at once.** If a session needs you mid high-five (a permission prompt, say), its Clawd switches straight to the new sprite. The other one finishes alone.
- **30-second cooldown.** After a high-five, a Clawd won't do another for 30 seconds, so a crowded Touch Bar doesn't turn into nonstop clapping.
- **"Meeting"** means the two are walking towards each other and their centres are within 88 sprite pixels, which is how far apart two Clawds are when their hands touch. Only neighbours in a lane can meet.

Turn it off in **Settings › Appearance › Playful Clawds** (menu bar › **Settings…**). It takes effect on the next step of the walk and is saved as `playfulClawds` (default on).

## Throwing desktop Clawds

On the [desktop pet](desktop-pet.md), press on a Clawd and drag:

1. **Pick up.** Once the pointer moves 4 points, Clawd is lifted and flails (the startled "!" sprite) under the pointer. A press that doesn't move is still a click and jumps to the session.
2. **Throw.** Let go while moving and Clawd flies off at the speed of the last ~80 ms of the drag, capped at 3,200 points per second. Stop before letting go and he just drops.
3. **Bounce.** Gravity pulls him down. He bounces off the bottom of the window, the screen's sides and the top, losing more than half his speed each time. He comes to rest once a bounce is too weak to lift him.
4. **Land.** A quick squash on touchdown, then the session's current sprite again. If he landed outside the area he walks in (on the Dock, with **Beside the Dock**), he walks back to the nearest strip. Sleeping Clawds walk back too.

You can catch a Clawd in mid-air. The session's state keeps updating while he's held or flying and shows as soon as he lands.

**How the window copes.** The pet's window is normally one Clawd tall at the bottom of the screen. While a Clawd is held or flying, it grows to the top of the screen (under the menu bar) and shrinks back once everyone has landed. Clicks still only land on Clawds: the window takes the mouse only while the pointer is over one, as it always does, and keeps it from the press until you let go.

The Touch Bar has no drag. Its Clawds can't be thrown.

## The compaction squeeze

While Claude Code compacts a conversation (`PreCompact`), its Clawd shows the sweeping sprite and squeezes down like an accordion, about once every 1.4 seconds. When compaction finishes (`PostCompact`), he springs back up with one big boing and the happy jump. Before, the sweeping sprite was the only cue, and it also shows up in the ordinary working rotation, so you couldn't tell compaction apart.

## How it works

- `MascotPlay` (`Sources/Clawd/MascotPlay.swift`) holds the rules without views, so tests can drive them: who meets whom, one physics step of a flight, throw speed from pointer samples, which lane a landing Clawd joins, and the squash-and-stretch animations.
- `MascotTroupe` gives each mascot an `activity` (none, high-five, held, flying) next to its session state. The walk tick moves walkers, steps flights, ends high-fives that are over and starts new ones. The session state is always stored. Only the sprite waits until the activity ends.
- The squeeze, pop and landing are Core Animation keyframe animations of the mascot view's `transform`, scaled around Clawd's feet so he stays standing where he is. The render server runs them, as it does the GIF frames.
- `DesktopPetController` tells a click from a drag, keeps the last few pointer positions for the throw, and grows or shrinks the window.
