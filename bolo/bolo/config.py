"""Config loading: packaged defaults + the user's ~/.bolo/config.yaml, hot-reloaded."""
from __future__ import annotations

import copy
import re
import os
import shutil
from pathlib import Path

import yaml

DEFAULT_PATH = Path(__file__).with_name("default_config.yaml")
HOME_DIR = Path(os.environ.get("BOLO_HOME", Path.home() / ".bolo"))
USER_PATH = HOME_DIR / "config.yaml"


def _merge(base: dict, over: dict) -> dict:
    out = copy.deepcopy(base)
    for k, v in (over or {}).items():
        if isinstance(v, dict) and isinstance(out.get(k), dict):
            out[k] = _merge(out[k], v)
        else:
            out[k] = v
    return out


class Config:
    """Dict-like config that reloads itself when the user's file changes."""

    def __init__(self, path: Path = USER_PATH):
        self.path = Path(path)
        self._mtime = None
        self.data: dict = {}
        self.ensure_user_file()
        self.reload(force=True)

    def ensure_user_file(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        try:  # only you can read Bolo's folder (settings, optional history)
            os.chmod(self.path.parent, 0o700)
        except OSError:
            pass
        if not self.path.exists():
            shutil.copy(DEFAULT_PATH, self.path)
            os.chmod(self.path, 0o600)

    def reload(self, force: bool = False) -> bool:
        """Re-read the file if it changed. Returns True when new values were loaded."""
        try:
            mtime = self.path.stat().st_mtime
        except FileNotFoundError:
            self.ensure_user_file()
            mtime = self.path.stat().st_mtime
        if not force and mtime == self._mtime:
            return False
        defaults = yaml.safe_load(DEFAULT_PATH.read_text(encoding="utf-8")) or {}
        try:
            user = yaml.safe_load(self.path.read_text(encoding="utf-8")) or {}
        except yaml.YAMLError as e:  # keep last good config on a typo
            print(f"[bolo] config.yaml has an error, keeping previous settings: {e}")
            self._mtime = mtime
            return False
        self.data = _merge(defaults, user)
        self._mtime = mtime
        return True

    def __getitem__(self, key):
        return self.data[key]

    def get(self, key, default=None):
        return self.data.get(key, default)

    def set_and_save(self, dotted_key: str, value) -> None:
        """Change one setting (e.g. 'language') and write it back to the user's file."""
        user = yaml.safe_load(self.path.read_text(encoding="utf-8")) or {}
        node = user
        parts = dotted_key.split(".")
        for p in parts[:-1]:
            node = node.setdefault(p, {})
        node[parts[-1]] = value
        # Edit the line in place so your comments in config.yaml survive.
        text = self.path.read_text(encoding="utf-8")
        new = _replace_key(text, parts, value)
        if new is None:
            new = yaml.safe_dump(user, allow_unicode=True, sort_keys=False)
        self.path.write_text(new, encoding="utf-8")
        self.reload(force=True)


def _yaml_scalar(value) -> str:
    return yaml.safe_dump(value, default_flow_style=True, allow_unicode=True).strip().removesuffix("...").strip()


def _replace_key(text: str, parts: list[str], value) -> str | None:
    """Swap the value of `a.b.c: value  # comment` in place, keeping comments and layout."""
    lines = text.splitlines(keepends=True)
    start, end, indent = 0, len(lines), -1
    for depth, key in enumerate(parts):
        found = None
        child_indent = None
        for i in range(start, end):
            line = lines[i]
            stripped = line.lstrip(" ")
            ind = len(line) - len(stripped)
            if not stripped.strip() or stripped.startswith("#"):
                continue
            if ind <= indent:
                break
            if child_indent is None:
                child_indent = ind
            if ind == child_indent and stripped.startswith(f"{key}:"):
                found = (i, ind)
                break
        if found is None:
            return None
        i, ind = found
        if depth == len(parts) - 1:
            m = re.match(rf"^(\s*{re.escape(key)}:)[ \t]*[^#\n]*?([ \t]+#[^\n]*)?(\n?)$", lines[i])
            if not m:
                return None
            lines[i] = f"{m.group(1)} {_yaml_scalar(value)}{m.group(2) or ''}{m.group(3)}"
            return "".join(lines)
        # narrow the search to this block
        start, indent = i + 1, ind
        end = len(lines)
        for n in range(i + 1, len(lines)):
            st = lines[n].lstrip(" ")
            if st.strip() and not st.startswith("#") and len(lines[n]) - len(st) <= ind:
                end = n
                break
    return None
