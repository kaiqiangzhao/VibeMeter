# VibeMeter

VibeMeter is a macOS app with desktop widgets for viewing local Codex and Claude Code usage. It summarizes message counts, token totals, and recent trends without uploading usage data. 

A standalone shell script is also included — you can get usage stats without installing the app.

## Why

VibeMeter was born from a simple question: **How much do I rely on AI in my daily work?**

Instead of guessing, let data speak. VibeMeter quantifies the level of AI automation by tracking the number of messages sent to AI Agents (Codex, Claude Code, etc.) each day. **Fewer messages mean higher automation** — the AI can accomplish more work independently without frequent human intervention. More messages indicate that the AI still requires substantial human guidance to complete tasks.

This metric also serves as self-motivation. Watching the daily message trend chart, you'll be prompted to think: How can I make AI work more autonomously? Which tasks can require less human intervention? The goal is to reduce message count over time, achieving higher and higher automation.

## Features

- Tracks Codex and Claude Code message counts.
- Shows token totals and tokens per message when token data is available.
- Provides 7, 14, and 30 day views.
- Includes small, medium, and large macOS desktop widgets.
- Supports optional background refresh.
- Runs locally.

## Requirements

- macOS 14.0 or later.
- Xcode, if you want to build from source.

## Install

Open the DMG, then drag `VibeMeter.app` into `Applications`.

Local builds may show the normal macOS first-launch confirmation.

## Use Without The App

If you do not want to install the macOS app, you can use the standalone `agent-message-stats` skill:

```sh
mkdir -p ~/.codex/skills
cp -R skills/agent-message-stats ~/.codex/skills/
```

Then start a new Codex session and ask:

```text
Use $agent-message-stats 查询今天和近 7 日 agent 消息数和 token 消耗
```

You can also run the bundled script directly:

```sh
sh skills/agent-message-stats/scripts/run_agent_message_stats.sh
```

## Use

1. Launch `VibeMeter`.
2. Click `Refresh` to scan local usage history.
3. Switch between 7, 14, and 30 day ranges.
4. Add the `VibeMeter` widget from the macOS widget gallery.
5. Enable background refresh if you want VibeMeter to update the widget snapshot periodically.

## Privacy

VibeMeter reads local Codex and Claude Code history from your Mac. The widget uses a local snapshot written by the app, so it does not scan your home directory itself.

The app stores aggregate usage counts and token totals. Its parser cache stores stable message fingerprints for de-duplication, not the original message text.

VibeMeter does not upload usage data.

## Development

Open the project in Xcode:

```sh
open VibeMeter.xcodeproj
```

Build the app:

```sh
xcodebuild build \
  -project VibeMeter.xcodeproj \
  -scheme VibeMeter \
  -configuration Debug
```

Run tests:

```sh
xcodebuild test \
  -project VibeMeter.xcodeproj \
  -scheme VibeMeter \
  -configuration Debug
```

The app and widget targets must use compatible signing settings and the same App Group capability.

## Package

Build a Release app first:

```sh
xcodebuild build \
  -project VibeMeter.xcodeproj \
  -scheme VibeMeter \
  -configuration Release
```

Create the DMG:

```sh
scripts/package_dmg.sh
```

The generated image is written to `dist/`.

## Project Structure

- `VibeMeter/`: main macOS app.
- `VibeMeterWidget/`: WidgetKit extension.
- `Shared/`: models, localization, and shared snapshot code.
- `VibeMeterTests/`: unit and regression tests.
- `scripts/`: packaging helpers.
