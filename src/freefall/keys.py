from Quartz import (
    CGEventCreateKeyboardEvent,
    CGEventKeyboardSetUnicodeString,
    CGEventPost,
    CGEventSetFlags,
    kCGEventFlagMaskAlternate,
    kCGEventFlagMaskCommand,
    kCGEventFlagMaskControl,
    kCGEventFlagMaskShift,
    kCGHIDEventTap,
)

MODIFIER_FLAGS = {
    "cmd": kCGEventFlagMaskCommand,
    "shift": kCGEventFlagMaskShift,
    "alt": kCGEventFlagMaskAlternate,
    "opt": kCGEventFlagMaskAlternate,
    "ctrl": kCGEventFlagMaskControl,
}
ANSI_KEYCODES = {
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
    "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
    "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "o": 31,
    "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
    "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "esc": 53,
    "left": 123, "right": 124, "down": 125, "up": 126, ",": 43, ".": 47, "/": 44,
}
UNICODE_CHUNK_CHARS = 20


def press_key_combo(combo: str) -> bool:
    """Accepts strings like cmd+shift+t because that is how models already write shortcuts, and posts by virtual keycode so modifiers apply reliably."""
    *modifiers, key = [part.strip().lower() for part in combo.split("+")]
    keycode = ANSI_KEYCODES.get(key)
    if keycode is None or any(modifier not in MODIFIER_FLAGS for modifier in modifiers):
        return False
    flags = 0
    for modifier in modifiers:
        flags |= MODIFIER_FLAGS[modifier]
    for is_down in (True, False):
        event = CGEventCreateKeyboardEvent(None, keycode, is_down)
        CGEventSetFlags(event, flags)
        CGEventPost(kCGHIDEventTap, event)
    return True


def type_unicode_text(text: str) -> None:
    """Sends text as unicode payloads rather than keycodes so non ASCII and non US layouts type exactly what was asked."""
    for start in range(0, len(text), UNICODE_CHUNK_CHARS):
        chunk = text[start : start + UNICODE_CHUNK_CHARS]
        for is_down in (True, False):
            event = CGEventCreateKeyboardEvent(None, 0, is_down)
            CGEventKeyboardSetUnicodeString(event, len(chunk), chunk)
            CGEventPost(kCGHIDEventTap, event)
