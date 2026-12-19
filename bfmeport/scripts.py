"""Rewrite OpenBFME scripts that a phone cannot load. Works on the app's copy, never on OpenBFME itself."""
import re
from pathlib import Path

from .tools import write_lf

MOST = 100  # Godot reads "a" + "b" + "c" one level deeper per piece; a phone's main thread runs out of stack in the thousands
PIECE = r'"[^"\\\n]*"'


def join_strings(text: str) -> str:
    """Join very long sums of plain strings, one per line, into a single string."""
    def join(m: re.Match) -> str:
        pieces = re.findall(PIECE, m[0])
        return '"' + "".join(p[1:-1] for p in pieces) + '"' if len(pieces) > MOST else m[0]
    return re.sub(rf"{PIECE}(?:\s*\n\s*\+ {PIECE})+", join, text)


def make_loadable(project: Path) -> list[str]:
    changed = []
    for p in project.rglob("*.gd"):
        text = p.read_text(encoding="utf-8")
        new = join_strings(text)
        if new != text:
            write_lf(p, new)
            changed.append(p.name)
    return changed
