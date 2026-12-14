import subprocess
import time
from dataclasses import dataclass, field
from typing import Any

from AppKit import NSWorkspace
from ApplicationServices import (
    AXIsProcessTrustedWithOptions,
    AXUIElementCopyAttributeValue,
    AXUIElementCreateApplication,
    AXUIElementPerformAction,
    AXUIElementSetAttributeValue,
    kAXChildrenAttribute,
    kAXDescriptionAttribute,
    kAXFocusedAttribute,
    kAXFocusedWindowAttribute,
    kAXMenuBarAttribute,
    kAXPressAction,
    kAXRoleAttribute,
    kAXTitleAttribute,
    kAXTrustedCheckOptionPrompt,
    kAXValueAttribute,
)

ACTIONABLE_AX_ROLES = frozenset(
    {
        "AXButton",
        "AXCheckBox",
        "AXRadioButton",
        "AXPopUpButton",
        "AXMenuButton",
        "AXMenuBarItem",
        "AXMenuItem",
        "AXLink",
        "AXTextField",
        "AXTextArea",
        "AXSearchField",
        "AXComboBox",
        "AXTab",
        "AXCell",
        "AXRow",
        "AXSlider",
        "AXIncrementor",
    }
)
EDITABLE_AX_ROLES = frozenset({"AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"})
MAX_AX_DEPTH = 25
MAX_AX_ELEMENTS = 250
MAX_AX_LABEL_CHARS = 80


def ensure_accessibility_trust() -> bool:
    """Prompts once for the Accessibility grant because every AX call silently returns nothing without it, which reads as an empty app rather than a permission problem."""
    return bool(AXIsProcessTrustedWithOptions({kAXTrustedCheckOptionPrompt: True}))


def read_ax_attribute(element: Any, attribute: str) -> Any:
    error, value = AXUIElementCopyAttributeValue(element, attribute, None)
    return value if error == 0 else None


def ax_label(element: Any) -> str:
    """Joins title, description and value because apps disagree on which one carries the human readable name, and the model needs whichever exists."""
    parts = [
        read_ax_attribute(element, attribute)
        for attribute in (kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute)
    ]
    text = " | ".join(str(part).strip() for part in parts if isinstance(part, str) and part.strip())
    return text[:MAX_AX_LABEL_CHARS]


@dataclass
class AxElementRef:
    """Holds the live AXUIElement so actions hit the exact control the model saw, instead of re-resolving by label and risking a different match."""

    index: int
    role: str
    label: str
    element: Any


@dataclass
class ScreenSnapshot:
    """An indexed view of the frontmost app; indices are only valid until the next snapshot because the UI may have changed underneath them."""

    app_name: str
    elements: list[AxElementRef] = field(default_factory=list)

    def render(self) -> str:
        lines = [f"Frontmost app: {self.app_name}"]
        lines.extend(f"[{ref.index}] {ref.role} {ref.label}".rstrip() for ref in self.elements)
        return "\n".join(lines)


def frontmost_app() -> tuple[str, int]:
    app = NSWorkspace.sharedWorkspace().frontmostApplication()
    return str(app.localizedName()), int(app.processIdentifier())


def collect_ax_elements(root: Any, into: list[AxElementRef], depth: int = 0) -> None:
    """Walks depth first and keeps only actionable or labelled nodes so a local model sees a short list instead of thousands of layout groups."""
    if depth > MAX_AX_DEPTH or len(into) >= MAX_AX_ELEMENTS:
        return
    role = read_ax_attribute(root, kAXRoleAttribute) or ""
    label = ax_label(root)
    if role in ACTIONABLE_AX_ROLES or (role == "AXStaticText" and label):
        into.append(AxElementRef(index=len(into), role=role, label=label, element=root))
    for child in read_ax_attribute(root, kAXChildrenAttribute) or []:
        collect_ax_elements(child, into, depth + 1)


def take_screen_snapshot() -> ScreenSnapshot:
    """Reads the focused window first and the menu bar second, because the window is where tasks happen and menus are the reliable fallback for commands."""
    app_name, pid = frontmost_app()
    app_element = AXUIElementCreateApplication(pid)
    snapshot = ScreenSnapshot(app_name=app_name)
    window = read_ax_attribute(app_element, kAXFocusedWindowAttribute)
    if window is not None:
        collect_ax_elements(window, snapshot.elements)
    menu_bar = read_ax_attribute(app_element, kAXMenuBarAttribute)
    if menu_bar is not None:
        for item in read_ax_attribute(menu_bar, kAXChildrenAttribute) or []:
            if len(snapshot.elements) >= MAX_AX_ELEMENTS:
                break
            snapshot.elements.append(
                AxElementRef(index=len(snapshot.elements), role="AXMenuBarItem", label=ax_label(item), element=item)
            )
    return snapshot


def press_ax_element(ref: AxElementRef) -> bool:
    """Uses AXPress rather than a synthetic click so it works on occluded or off screen controls and never moves the user's cursor."""
    return AXUIElementPerformAction(ref.element, kAXPressAction) == 0


def set_ax_text(ref: AxElementRef, text: str) -> bool:
    """Writes the value directly for editable fields because it is atomic and immune to keyboard layout, unlike typing character by character."""
    if ref.role not in EDITABLE_AX_ROLES:
        return False
    AXUIElementSetAttributeValue(ref.element, kAXFocusedAttribute, True)
    return AXUIElementSetAttributeValue(ref.element, kAXValueAttribute, text) == 0


def launch_app(name: str, settle_seconds: float = 1.0) -> bool:
    """Shells out to open -a since it resolves app names the way users say them, then waits briefly so the next snapshot sees the new frontmost window."""
    result = subprocess.run(["open", "-a", name], capture_output=True, check=False)
    time.sleep(settle_seconds)
    return result.returncode == 0
