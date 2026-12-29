# Contributing to Recall

Recall is a SwiftUI and AppKit menu bar app. Its interface is in Simplified Chinese. Please keep the launch gesture quick, keyboard input predictable and the idle process quiet.

## Run from source

Use a Mac with Xcode 16.2 or later and a compatible macOS SDK. Clone the repository so Git picks its SHA-256 object format. Quit any other copy of Recall to free the global shortcut. Open [Recall.xcodeproj](Recall.xcodeproj), select **Recall → My Mac** and press **⌘R**. The double chevron appears in the menu bar. No signing account or third-party app dependency is required.

The local build uses the same bundle identifier as the installed app. To experiment without touching your saved commands, use the isolated tests below.

## Check a change

Run the checks you need from the repository root.

| Command | What it checks |
| --- | --- |
| `zsh Tools/quality.zsh` | Checks pinned SwiftLint and SwiftFormat archives against SHA-256 and lints Swift sources without rewriting them |
| `zsh Tests/check.zsh` | Matching, shortcut handling, storage, icon import, login item state, HUD geometry and motion |
| `zsh Tests/check.zsh --render` | Also renders the app and tests transparency. Local PNGs go to `Preview/` |
| `zsh Tests/gui.zsh --build-only` | Compiles desktop tests for CI |
| `zsh Tests/gui.zsh` | Exercises the panel and settings on a desktop, temporarily registering test shortcuts and opening a test app that exits immediately |
| `zsh Tests/performance.zsh` | Samples the test process on a desktop, including idle wakeups after dismissal |
| `zsh Tools/release.zsh` | Builds and verifies the local Universal DMG and checksum in `build/` without installing it |

The first quality check downloads its tools into `.DerivedData/Tools`. To test the release logic, install `.github/requirements.txt` in a Python 3.11 virtual environment and run `bash Tests/release.sh`. All its Git operations take place in a disposable repository without remotes.

## Submit a change

CI runs on pushes to `main` and on PRs targeting `main`. Topic branches are checked when a PR opens. Each update checks the whole PR, including its title, and supersedes older runs. Markdown and preview image changes alone skip the macOS build.

1. Fork Recall or create a topic branch if you have write access. Use names such as `feat/command-groups` or `fix/hotkey-repeat`.
2. Write each commit and the PR title in English using [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/). Check locally with `bash Tools/check-commits.sh origin/main..HEAD`.
3. Open a PR against `main`. Describe the behavior, include tests and attach a short recording for visible changes. Remove personal information from recordings.
4. Resolve review threads and wait for checks and approval. Prefer **Squash and merge** using the PR title. Mark breaking changes with `!` in the title so the marker survives the squash. With a standard GitHub merge, CI and release checks still validate every commit in the branch.

| Example | Automatic version change |
| --- | --- |
| `fix(hotkey): ignore key repeats` or `perf(hud): reuse icon thumbnails` | Patch |
| `feat(commands): support custom icons` | Minor |
| `feat(commands)!: replace the saved command format` | Major |
| `docs`, `refactor`, `test`, `style`, `build`, `ci`, `chore`, `revert` | None by default |

The release workflow manages the version, build number and changelog. See the [maintainer guide](docs/releasing.md) for publishing and recovery.

## Code map

- `Recall/Core` validates commands and matches input. An exact hit completes immediately. Candidate display limits never restrict matching.
- `Recall/App` stores preferences, resolves applications and executes actions. Preserve existing `commands.v1` data during migrations.
- `Recall/Audio` mixes short interface sounds independently of the panel. Keep clips in 48 kHz stereo WAV format. The audio checks render offline without using the speakers.
- `Recall/Input` owns the global trigger. `Recall/Overlay` separates the temporary key window from the passive animated panel.
- `Recall/Settings` manages command drafts, preferences and the login item. Keep edits reversible until the user saves.
