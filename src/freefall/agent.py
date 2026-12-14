import time
from dataclasses import dataclass, field

from pydantic_ai import Agent, ModelRetry, RunContext
from pydantic_ai.models.openai import OpenAIChatModel
from pydantic_ai.providers.openai import OpenAIProvider

from freefall.ax import (
    AxElementRef,
    ScreenSnapshot,
    launch_app,
    press_ax_element,
    set_ax_text,
    take_screen_snapshot,
)
from freefall.keys import press_key_combo, type_unicode_text
from freefall.local_server import DEFAULT_LOCAL_MODEL, DEFAULT_LOCAL_URL

UI_SETTLE_SECONDS = 0.4

FREEFALL_INSTRUCTIONS = """\
You operate the user's Mac through its accessibility tree.
Call observe to see the frontmost app as numbered elements.
Act with press, set_text, type_text, key_combo and open_app.
Every action returns a fresh observation. Indices from an older observation are stale.
Prefer menu bar items and keyboard shortcuts over hunting through long lists.
Stop as soon as the task is done and reply with one short sentence saying what you did.
If something needs a password, payment or deletion, stop and say so instead of doing it.
"""


@dataclass
class DesktopSession:
    """Carries the latest snapshot between tool calls so an index always resolves against the view the model just read."""

    snapshot: ScreenSnapshot | None = None
    action_log: list[str] = field(default_factory=list)

    def refresh(self) -> str:
        time.sleep(UI_SETTLE_SECONDS)
        self.snapshot = take_screen_snapshot()
        return self.snapshot.render()

    def resolve(self, index: int) -> AxElementRef:
        if self.snapshot is None or not 0 <= index < len(self.snapshot.elements):
            raise ModelRetry(f"No element [{index}] in the latest observation. Call observe first.")
        return self.snapshot.elements[index]


def build_freefall_agent(model_name: str = DEFAULT_LOCAL_MODEL, base_url: str = DEFAULT_LOCAL_URL) -> Agent[DesktopSession, str]:
    """Targets Splash through the OpenAI compatible provider so the whole loop stays on device, and its prefix cache absorbs the history that every agent turn resends."""
    model = OpenAIChatModel(model_name, provider=OpenAIProvider(base_url=base_url, api_key="local"))
    freefall_agent = Agent(model, deps_type=DesktopSession, output_type=str, instructions=FREEFALL_INSTRUCTIONS)

    @freefall_agent.tool
    def observe(ctx: RunContext[DesktopSession]) -> str:
        """List the frontmost app's actionable elements with their indices."""
        return ctx.deps.refresh()

    @freefall_agent.tool
    def press(ctx: RunContext[DesktopSession], index: int) -> str:
        """Press the button, menu item, link or other control at this index."""
        ref = ctx.deps.resolve(index)
        if not press_ax_element(ref):
            raise ModelRetry(f"[{index}] {ref.role} refused AXPress. Try another element or a shortcut.")
        ctx.deps.action_log.append(f"press {ref.role} {ref.label}")
        return ctx.deps.refresh()

    @freefall_agent.tool
    def set_text(ctx: RunContext[DesktopSession], index: int, text: str) -> str:
        """Replace the contents of the text field at this index."""
        ref = ctx.deps.resolve(index)
        if not set_ax_text(ref, text):
            raise ModelRetry(f"[{index}] {ref.role} is not editable. Press it and use type_text instead.")
        ctx.deps.action_log.append(f"set_text {ref.label} = {text!r}")
        return ctx.deps.refresh()

    @freefall_agent.tool
    def type_text(ctx: RunContext[DesktopSession], text: str) -> str:
        """Type text into whatever currently has keyboard focus."""
        type_unicode_text(text)
        ctx.deps.action_log.append(f"type {text!r}")
        return ctx.deps.refresh()

    @freefall_agent.tool
    def key_combo(ctx: RunContext[DesktopSession], combo: str) -> str:
        """Press a shortcut such as cmd+t, cmd+shift+n, return or escape."""
        if not press_key_combo(combo):
            raise ModelRetry(f"Unknown key combo {combo!r}. Use forms like cmd+t or return.")
        ctx.deps.action_log.append(f"key {combo}")
        return ctx.deps.refresh()

    @freefall_agent.tool
    def open_app(ctx: RunContext[DesktopSession], name: str) -> str:
        """Launch or bring forward an application by its name, such as Safari or Notes."""
        if not launch_app(name):
            raise ModelRetry(f"Could not open {name!r}. Check the exact application name.")
        ctx.deps.action_log.append(f"open {name}")
        return ctx.deps.refresh()

    return freefall_agent
