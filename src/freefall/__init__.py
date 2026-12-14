import os
from typing import Annotated

import typer
from pydantic_ai import UsageLimits

from freefall.local_server import DEFAULT_LOCAL_MODEL, DEFAULT_LOCAL_URL

freefall_cli = typer.Typer(no_args_is_help=True, help="Drive your Mac with a fully on-device model.")

DEFAULT_REQUEST_LIMIT = 40


@freefall_cli.command()
def serve(
    model: Annotated[str, typer.Option(help="Model for Splash to serve; it fetches the matching DFlash draft itself.")] = DEFAULT_LOCAL_MODEL,
    port: Annotated[int, typer.Option(help="Port for the OpenAI compatible endpoint.")] = 8000,
) -> None:
    """Start Splash in the foreground so model load errors are visible before any agent run depends on it."""
    os.execvp("splash", ["splash", "serve", "--model", model, "--port", str(port)])


@freefall_cli.command()
def run(
    task: Annotated[str, typer.Argument(help="What you want done, in plain words.")],
    model: Annotated[str, typer.Option(help="Model name the server is serving.")] = DEFAULT_LOCAL_MODEL,
    base_url: Annotated[str, typer.Option(help="OpenAI compatible endpoint of the local server.")] = DEFAULT_LOCAL_URL,
    request_limit: Annotated[int, typer.Option(help="Ceiling on model calls so a confused local model cannot loop forever.")] = DEFAULT_REQUEST_LIMIT,
) -> None:
    """Run one typed task against the frontmost app and print what was done."""
    from freefall.agent import DesktopSession, build_freefall_agent
    from freefall.ax import ensure_accessibility_trust

    if not ensure_accessibility_trust():
        typer.echo("Grant Accessibility to your terminal in System Settings, then run again.", err=True)
        raise typer.Exit(1)
    session = DesktopSession()
    result = build_freefall_agent(model, base_url).run_sync(
        task, deps=session, usage_limits=UsageLimits(request_limit=request_limit)
    )
    for step in session.action_log:
        typer.echo(f"  {step}")
    typer.echo(result.output)


@freefall_cli.command()
def look(
    delay: Annotated[float, typer.Option(help="Seconds to wait so you can switch away from the terminal.")] = 3.0,
) -> None:
    """Print the snapshot the model would see, which is the fastest way to debug why it cannot find a control."""
    import time

    from freefall.ax import ensure_accessibility_trust, take_screen_snapshot

    ensure_accessibility_trust()
    time.sleep(delay)
    typer.echo(take_screen_snapshot().render())


def main() -> None:
    freefall_cli()
