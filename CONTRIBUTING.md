# Contributing to Clawd

Thanks for helping out. Fixes, features, sprites and docs are all welcome. For anything big, open a draft pull request early so we can agree on the approach before you build it all.

## Set up

You need macOS 13 or newer and the Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/Rodrien/clawd-touchbar.git
cd clawd-touchbar
make run
```

`make` on its own builds `Clawd.app` without launching it. Quit any Clawd that's already running first, since both would listen on port 53777.

Two environment variables help when trying things out:

| Command | What it does |
|---|---|
| `CLAWD_DEMO_CYCLE=1 make run` | Cycles every Clawd through all ten states |
| `CLAWD_SIMULATE_NO_TOUCHBAR=1 make run` | Behaves like a Mac without a Touch Bar |

## Branches

Start from an up-to-date `main` and name your branch `<type>/<short-description>`:

```bash
git switch -c feat/desktop-pet
```

| Type | Use it for | Example |
|---|---|---|
| `feat` or `feature` | Something new for the user | `feat/desktop-pet` |
| `fix` | A bug fix | `fix/dock-overlap` |
| `docs` | Documentation only | `docs/contributing` |
| `refactor` | Restructuring with no change in behaviour | `refactor/mascot-troupe` |
| `perf` | Making something faster or lighter | `perf/sprite-frame-cache` |
| `test` | Adding or fixing tests only | `test/hook-installer` |
| `build` | The Makefile, `Package.swift` or packaging | `build/universal-binary` |
| `ci` | GitHub Actions workflows | `ci/release-installer` |
| `chore` | Upkeep that fits nowhere else | `chore/post-merge-cleanup` |

Write the description in lowercase words joined by hyphens. Leave out your username. If a branch does several things, name it after the main one.

CI checks the name on every pull request. To check it yourself, run `scripts/check-branch-name.sh`. Get the name right before you open the pull request; until then, `git branch -m <new-name>` renames it.

## Commits

Commit messages start with the same types (always `feat`, not `feature`), followed by a colon and a short summary:

```text
feat: desktop pet mode with Clawds along or beside the Dock
fix: drop duplicate hook events that arrive within two seconds
```

Use the body to explain why, when the summary doesn't make it obvious.

## Tests

```bash
swift test
```

This needs full Xcode. With only the Command Line Tools, the tests are skipped **without an error**, so a clean run there proves nothing. If you don't have Xcode, rely on CI, which runs the whole suite on every pull request.

Add tests for new logic and for bugs you fix. They live in `Tests/ClawdTests`.

Tests can't see the Touch Bar, the menu bar or the Dock. If you change something visible, run the app and look at it.

## Pull requests

Open pull requests against `main` in [Rodrien/clawd-touchbar](https://github.com/Rodrien/clawd-touchbar). GitHub may suggest the upstream repo, `b-barri/clawd-touchbar`, as the base, so check it before you submit.

- Keep each pull request to one topic.
- Title it like a commit: `feat: ...`, `fix: ...`.
- Say what changed, why, and how you tested it, including the Mac you used and whether it has a Touch Bar.
- Add a screenshot or recording for visible changes.
- Update the [README](README.md) and the guides in [`docs/`](docs/README.md) when behaviour changes. The conventions for guides are in [Writing notes here](docs/README.md#writing-notes-here).

## Sprites

- Use [`scripts/svg2gif.swift`](scripts/svg2gif.swift) to render an SVG to a GIF. Keep its default size: every GIF is drawn at the same scale, so other sizes make Clawd grow or shrink between states.
- Put the GIF in its state's folder under `Resources/sprites/`, and the source SVG, if there is one, in `Resources/upstream-svgs/`.
- Record where it came from and its license in [`NOTICE.md`](NOTICE.md). Only add artwork whose license is compatible with AGPL-3.0.

## License

Clawd is licensed under [AGPL-3.0](LICENSE), and contributions are accepted under the same license.
