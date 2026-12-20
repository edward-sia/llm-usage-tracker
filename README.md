# LLM Usage Bar

See Claude and ChatGPT subscription usage and your OpenRouter credit balance in the macOS menu bar.

![The Compactness slider at 75% above two views of the same readings: Normal at 350 points and Extra Compact at 150 points with thin meters](docs/images/compactness-preview.png)

*Offscreen preview with sample readings.*

- **Claude** shows the percentage used for the 5-hour session, weekly and model-specific limits when available.
- **ChatGPT** shows the percentage used in each window your plan reports, such as 5-hour, weekly or monthly.
- **OpenRouter** shows your remaining credits in dollars.

Color highlights high usage and low credit. Hover for reset times. Click for usage bars, refresh status, provider links and settings for visibility, refresh interval and **Launch at login**.

On `main`, drag **Compactness** to go from a single line to stacked percentages to whole percentages with thin meters. The app remembers your position.

## Install from source

Requires **macOS 14+** and Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/edward-sia/llm-usage-tracker.git
cd llm-usage-tracker
make install
```

This builds the current app, installs it in `/Applications` and opens it. To update, run `git pull && make install` in the same folder. For a specific version, use a [tagged release](https://github.com/edward-sia/llm-usage-tracker/releases). See the [install and verification guide](AGENTS.md) for agent-assisted setup or uninstall steps.

### Connect a provider

Set up at least one provider. Providers without credentials stay hidden.

| Provider | Setup |
|---|---|
| Claude | Run `claude` and sign in. The app reads the Claude Code Keychain entry or `~/.claude/.credentials.json`. |
| ChatGPT | Run `codex` and choose **Sign in with ChatGPT**. The app reads `~/.codex/auth.json` or `$CODEX_HOME/auth.json`. |
| OpenRouter | Set `OPENROUTER_API_KEY` in a shell config file such as `~/.zshrc`. |

The app reads existing credentials to query the providers directly. It leaves credentials untouched and sends no telemetry.

## Troubleshooting

- **Not signed in** means the app found no provider credentials. Open the menu for setup hints.
- **⚠︎ next to a reading** means the latest refresh failed. Hover or click to see the reason.
- **Missing provider**? Check its credentials and the corresponding **Show** setting in the menu.

See the [logs and rate-limit guide](AGENTS.md#debugging-reading-the-apps-logs) for refresh details.

## Development

Run `make test` for tests or `make run` to build and launch locally. See [development notes](CLAUDE.md) and [design notes](docs/superpowers/specs/).

## License

[MIT](LICENSE)
