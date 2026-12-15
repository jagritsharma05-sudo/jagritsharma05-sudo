"""The floating 'pill': click to talk hands-free, right-click for settings. No keyboard needed."""
from __future__ import annotations

import os
import platform
import subprocess
import tkinter as tk
from pathlib import Path

from . import focus
from .app import IDLE, LISTENING, THINKING
from .config import HOME_DIR

ASSETS = Path(__file__).resolve().parent.parent / "assets"
W, H = 168, 44
COLORS = {IDLE: "#2A2235", LISTENING: "#E0457B", THINKING: "#6A3DE8"}
LABELS = {IDLE: "Bolo  ·  click to talk", LISTENING: "Listening…", THINKING: "Writing…"}


def open_path(path: Path):
    if platform.system() == "Darwin":
        subprocess.Popen(["open", str(path)])
    elif platform.system() == "Windows":
        os.startfile(str(path))  # type: ignore[attr-defined]
    else:
        subprocess.Popen(["xdg-open", str(path)])


class Pill:
    def __init__(self, bolo):
        self.bolo = bolo
        self.root = tk.Tk()
        self.root.title("Bolo")
        self.root.overrideredirect(True)
        self.root.attributes("-topmost", True)
        try:
            self.root.attributes("-alpha", 0.94)
        except tk.TclError:
            pass
        self._set_icon()
        self.state = IDLE
        self.status_text = ""
        self.c = tk.Canvas(self.root, width=W, height=H, highlightthickness=0, bg="#000001")
        self.c.pack()
        if platform.system() == "Windows":
            self.root.wm_attributes("-transparentcolor", "#000001")
        elif platform.system() == "Darwin":
            try:
                self.root.wm_attributes("-transparent", True)
                self.root.config(bg="systemTransparent")
                self.c.config(bg="systemTransparent")
            except tk.TclError:
                pass
        self._place()
        self._drag = None
        self._token = None
        self.c.bind("<Enter>", lambda e: self._remember_focus())
        self.c.bind("<ButtonPress-1>", self._press)
        self.c.bind("<B1-Motion>", self._motion)
        self.c.bind("<ButtonRelease-1>", self._release)
        self.c.bind("<Button-3>", self._menu)
        self.c.bind("<Button-2>", self._menu)  # macOS secondary click on some setups
        self.c.bind("<Control-Button-1>", self._menu)
        self.menu = None
        self.draw()
        self.root.after(50, self._poll)

    # -- window --------------------------------------------------------------
    def _set_icon(self):
        try:
            self._icon = tk.PhotoImage(file=str(ASSETS / "logo_64.png"))
            self.root.iconphoto(True, self._icon)
        except Exception:
            self._icon = None

    def _place(self):
        sw, sh = self.root.winfo_screenwidth(), self.root.winfo_screenheight()
        top = self.bolo.cfg.get("ui", {}).get("pill_position", "bottom") == "top"
        y = 40 if top else sh - H - 90
        self.root.geometry(f"{W}x{H}+{(sw - W) // 2}+{y}")

    def _round_rect(self, x1, y1, x2, y2, r, **kw):
        pts = [x1 + r, y1, x2 - r, y1, x2, y1, x2, y1 + r, x2, y2 - r, x2, y2, x2 - r, y2,
               x1 + r, y2, x1, y2, x1, y2 - r, x1, y1 + r, x1, y1]
        return self.c.create_polygon(pts, smooth=True, **kw)

    def draw(self):
        c = self.c
        c.delete("all")
        self._round_rect(1, 1, W - 1, H - 1, H // 2, fill=COLORS[self.state], outline="#FFFFFF", width=1)
        # mic glyph
        cx, cy = 22, H // 2
        c.create_oval(cx - 5, cy - 11, cx + 5, cy + 3, fill="white", outline="")
        c.create_rectangle(cx - 5, cy - 6, cx + 5, cy - 2, fill="white", outline="")
        c.create_arc(cx - 9, cy - 9, cx + 9, cy + 7, start=200, extent=140, style="arc", outline="white", width=2)
        c.create_line(cx, cy + 7, cx, cy + 11, fill="white", width=2)
        if self.state == LISTENING:
            lvl = self.bolo.recorder.level
            for i in range(5):
                h = 4 + (lvl * 26) * (0.5 + 0.5 * ((i * 37) % 5) / 4)
                x = 44 + i * 7
                c.create_line(x, H / 2 - h / 2, x, H / 2 + h / 2, fill="white", width=3, capstyle="round")
            label = "Listening…" if self.bolo.mode == "hold" else "Listening · click to stop"
            c.create_text(84, H // 2, text=label.split(" · ")[0], fill="white", anchor="w",
                          font=("Helvetica", 12, "bold"))
        else:
            c.create_text(40, H // 2, text=LABELS[self.state], fill="white", anchor="w",
                          font=("Helvetica", 11, "bold" if self.state != IDLE else "normal"))

    # -- events --------------------------------------------------------------
    def _remember_focus(self):
        if self.bolo.state == IDLE:
            self._token = focus.remember()

    def _press(self, e):
        self._drag = (e.x_root, e.y_root, self.root.winfo_x(), self.root.winfo_y(), False)

    def _motion(self, e):
        if not self._drag:
            return
        x0, y0, wx, wy, _ = self._drag
        dx, dy = e.x_root - x0, e.y_root - y0
        if abs(dx) + abs(dy) > 4:
            self._drag = (x0, y0, wx, wy, True)
            self.root.geometry(f"+{wx + dx}+{wy + dy}")

    def _release(self, e):
        moved = self._drag and self._drag[4]
        self._drag = None
        if not moved:
            focus.restore(self._token)  # hand focus straight back to your chatbot/app first
            self.bolo.toggle_hands_free(focus_token=self._token)

    def _menu(self, e):
        b = self.bolo
        cfg = b.cfg
        cfg.reload()
        m = tk.Menu(self.root, tearoff=0)
        lang = tk.StringVar(value=str(cfg.get("language")))
        for value, label in [("auto", "Auto (English / Hindi)"), ("en", "English"),
                             ("hinglish", "Hinglish (Roman letters)"), ("hi", "Hindi")]:
            m.add_radiobutton(label=label, variable=lang, value=value,
                              command=lambda v=value: cfg.set_and_save("language", v))
        m.add_separator()
        script = tk.StringVar(value=str(cfg.get("hindi_script")))
        m.add_radiobutton(label="Hindi as Roman (kaise ho)", variable=script, value="roman",
                          command=lambda: cfg.set_and_save("hindi_script", "roman"))
        m.add_radiobutton(label="Hindi as Devanagari (कैसे हो)", variable=script, value="devanagari",
                          command=lambda: cfg.set_and_save("hindi_script", "devanagari"))
        m.add_separator()
        smart = tk.BooleanVar(value=bool(cfg.get("smart_filter", {}).get("enabled", True)))
        m.add_checkbutton(label="Smart filter (only type into chat/writing apps)", variable=smart,
                          command=lambda: cfg.set_and_save("smart_filter.enabled", smart.get()))
        m.add_separator()
        m.add_command(label="Open settings (config.yaml)…", command=lambda: open_path(cfg.path))
        m.add_command(label="Open history", command=lambda: open_path(HOME_DIR / "history.txt")
                      if (HOME_DIR / "history.txt").exists() else None)
        m.add_command(label="Last: " + (self.status_text[:48] or "—"), state="disabled")
        m.add_separator()
        m.add_command(label="Quit Bolo", command=self.quit)
        self.menu = m
        try:
            m.tk_popup(e.x_root, e.y_root)
        finally:
            m.grab_release()

    def _poll(self):
        dirty = self.state == LISTENING
        try:
            while True:
                kind, payload = self.bolo.events.get_nowait()
                if kind == "state":
                    self.state = payload[0]
                    dirty = True
                elif kind == "status":
                    self.status_text = payload
        except Exception:
            pass
        if dirty:
            self.draw()
        self.root.after(50, self._poll)

    def quit(self):
        self.root.destroy()
        os._exit(0)

    def run(self):
        self.root.mainloop()
