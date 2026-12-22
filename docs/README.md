---
aliases: [Home, Clawd docs]
tags: [index]
---

# Clawd docs

The longer guides behind the [project README](../README.md): what each feature does, how it works inside, and what to check when it doesn't.

This folder is an [Obsidian](https://obsidian.md) vault. In Obsidian, choose **Open folder as vault** and pick `docs/`. The notes are plain Markdown with relative links, so they read just as well on GitHub or in an editor.

## Using Clawd

- [Tap to jump](tap-to-jump.md): tapping a Clawd, or its row in the menu, takes you to that session's terminal. In Orca it opens the session's own pane; in Terminal and iTerm2, its tab.
- [Desktop pet](desktop-pet.md): Clawds walking along or beside the Dock, on any Mac, at the size you choose.
- [Seasonal Clawds](seasonal-clawds.md): what Clawd wears for five occasions a year and when, how a hat finds his head in every frame, and the setting that turns it off.
- [Playful Clawds](playful-clawds.md): high-fives when two Clawds meet, throwing desktop Clawds around, and the squeeze while a conversation is compacted.

## Setting up

- [Hook installation](hook-installation.md): the setup window's Install / Update / Remove Hooks, and how it treats your `settings.json`.
- [Claude Code plugin](claude-code-plugin.md): installing the same hooks as a plugin instead, and why to use one route, not both.

## Writing notes here

- One topic per note, named in kebab-case (`tap-to-jump.md`), with a readable title as its first heading.
- Link with ordinary Markdown links, like `[Tap to jump](tap-to-jump.md)`, not `[[wikilinks]]`: GitHub doesn't render wikilinks. The shared vault settings make Obsidian create Markdown links for you.
- Put images in `docs/assets/`.
- Diagrams in ```` ```mermaid ```` blocks render in both Obsidian and GitHub.
- Add every new note to the list above.
