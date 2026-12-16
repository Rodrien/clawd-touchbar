---
aliases: [Home, Clawd docs]
tags: [index]
---

# Clawd docs

The longer guides behind the [project README](../README.md): what each feature does, how it works inside, and what to check when it doesn't.

This folder is an [Obsidian](https://obsidian.md) vault. In Obsidian, choose **Open folder as vault** and pick `docs/`. The notes are plain Markdown with relative links, so they read just as well on GitHub or in an editor.

## Using Clawd

- [Tap to jump](tap-to-jump.md): tapping a Clawd, or its row in the menu, takes you to that session's terminal. In Orca it opens the session's own pane; in Terminal and iTerm2, its tab.

## Writing notes here

- One topic per note, named in kebab-case (`tap-to-jump.md`), with a readable title as its first heading.
- Link with ordinary Markdown links, like `[Tap to jump](tap-to-jump.md)`, not `[[wikilinks]]`: GitHub doesn't render wikilinks. The shared vault settings make Obsidian create Markdown links for you.
- Put images in `docs/assets/`.
- Diagrams in ```` ```mermaid ```` blocks render in both Obsidian and GitHub.
- Add every new note to the list above.
