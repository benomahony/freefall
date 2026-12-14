# freefall

A local take on OpenAI's Skydive. You type what you want and a model running on your Mac does it.

Nothing leaves the machine. The model runs under [Splash](https://github.com/incoai/splash), whose speculative decoding and prefix cache keep each agent step quick. The agent reads the macOS accessibility tree instead of screenshots, so it presses controls by name, never moves your cursor, and fits in a small model's context.

## Setup

```sh
git clone https://github.com/benomahony/freefall
cd freefall
uv sync
brew install incoai/tap/splash
```

Grant Accessibility to your terminal in System Settings, Privacy and Security.

## Use

Start the model server in one terminal.

```sh
uv run freefall serve
```

Give it a task in another.

```sh
uv run freefall run "open Notes and start a note titled Groceries"
```

See exactly what the model sees for any app. Switch to it within three seconds.

```sh
uv run freefall look
```

Pick another model with `--model` on both `serve` and `run`. Any model Splash supports with tool calling works.

## How it works

`ax.py` snapshots the focused window and menu bar into a numbered list of actionable elements. `keys.py` posts keyboard events through Quartz. `agent.py` is a pydantic-ai agent whose tools act on those indices and return a fresh snapshot after every action, so the model never acts on a stale view.

## Prior art

[MacOS-Use](https://github.com/CursorTouch/MacOS-Use) and [OpenLive](https://github.com/katipally/openlive) proved that pressing accessibility elements by name beats aiming at pixels on macOS.
