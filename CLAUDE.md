# LLM Usage Bar

Follow [AGENTS.md](AGENTS.md) for installation and credential safety.
For development, use `swift test` and `swift build -c release` without launching
the app. Use synthetic values for [layout previews](docs/images/menu-bar-layouts.png).

When preparing a release, match `FALLBACK_VERSION` in `scripts/bundle-app.sh`
to the new tag without its `v` prefix so GitHub source archives build with the
same bundle version as a tagged clone.

`CompactnessControl` handles pointer, keyboard and accessibility adjustments.
`Preferences.compactness` stores a continuous position from Normal (0) through
Compact (0.5) to Extra Compact (1). Preserve the fallback for all three legacy
`menuBarLayout` strings. Keep slider actions limited to saving and redrawing
the title. Defer menu rebuilds during a drag, including when a poll completes.
`StatusTitle` draws the readings and supplies their accessibility labels.
Run `StatusTitleTests` and `CompactnessControlTests` for focused checks. Browser
links live in the provider formatting files, separate from API endpoints.
