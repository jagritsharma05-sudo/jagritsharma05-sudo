<p align="center"><img src="assets/logo.png" width="140" alt="Bolo logo"></p>
<h1 align="center">Bolo · बोलो</h1>
<p align="center"><b>Your own free, private Wispr Flow.</b> Speak English, Hindi or Hinglish. Bolo types it wherever your cursor is.<br>
No subscription, no account, no cloud. The speech model runs on your own computer.</p>

---

## What it does

| You do | Bolo does |
|---|---|
| **Hold fn 🌐** on Mac (Right Alt on Windows/Linux), speak, release | Types what you said into the app in front (push-to-talk) |
| **Tap** that key, press **Ctrl+Alt+Space**, or **click the floating button** | **Hands-free:** listens until you stop talking, then types. You don't need the keyboard. |
| End with **"send it"** / **"bhej do"** / **"send karo"** | Types the text, then presses **Enter** to send it to the chatbot |
| Say **"new line"**, **"full stop"**, **"question mark"** | Types the matching character |
| Press **Esc**, or start typing while it listens | Cancels. Nothing is typed. |
| **Right-click** the floating button | Menu: language, Hindi script, smart filter, settings |

### Smart filter: writing to an app, or just talking?
In hands-free mode Bolo checks **which app, window or browser tab is in front**:
- **ChatGPT, Claude, Gemini, Perplexity, Cursor, VS Code, Notion, Slack, WhatsApp, Gmail, …** → it types.
- **Anything else** (YouTube, Spotify, a game, the desktop) → it **ignores** you, because you were just talking.
  You can change this to "copy to clipboard only" or "type anyway".

With the hold key, Bolo always types, because holding the key already shows you mean it.

### English · Hindi · Hinglish
- `language: auto` + `hindi_script: roman` *(default)*: English stays English. Hindi and mixed speech come out as **Roman Hinglish**, for example *"kal meeting hai toh please remind karna"*.
- `hindi_script: devanagari`: Hindi comes out as **हिंदी**.
- For your best Hindi, switch `model:` to `large-v3-turbo`. It needs about 3 GB of RAM and is slower on old laptops.

### Safety and privacy (checked)
- 🎙️ **The mic is never always on.** It opens only while you hold the key, or after you tap or click. It closes right after.
- ⏱️ Hands-free mode has hard limits. It stops after 8 s if you say nothing, and never runs longer than 120 s.
- 🔒 Audio stays in memory and is **never saved**. Transcript history is **off** by default.
- 🌐 It goes online only once, to download the speech model. Nothing is sent anywhere after that.
- 📋 Pasted text is marked *transient and concealed*, so clipboard-history apps skip it. Your old clipboard comes back afterwards, unless you copied something new in the meantime.
- 🙈 Logs never contain what you said. Speech that the smart filter ignores is thrown away straight away.
- ⌨️ The key listener is listen-only. It checks for your hotkey and never records or changes what you type.
- 🗂️ `~/.bolo` can only be read by your Mac user account.
- 📖 Small and readable: Swift for the Mac app, Python for the speech engine. You can check every line.

---

## Install

**Mac (native app, recommended).** You need the Xcode Command Line Tools: `xcode-select --install`.
```bash
git clone -b claude/dazzling-mayer-10gkl5 https://github.com/jagritsharma05-sudo/jagritsharma05-sudo.git ~/bolo-src
```
```bash
bash ~/bolo-src/bolo/mac/install.sh
```
This builds `~/Applications/Bolo.app` and adds it to your Dock. A black pill appears at the bottom centre of your screen, and a waveform icon appears in the menu bar. Click the Dock icon to open Settings. The first time, Settings asks for **Microphone**, **Accessibility** and **Input Monitoring**. Allow all three for *Bolo*, then reopen Bolo.

To update later:
```bash
cd ~/bolo-src && git pull && bash bolo/mac/install.sh
```
Each install:
- Builds and signs Bolo with a private **"Bolo Local Signing"** certificate. The certificate is created once in your login keychain and can only sign code. Because the signature stays the same, macOS **keeps Bolo's permissions** across updates. The first time, macOS may ask for your login password to let `codesign` use the key: click **Always Allow**. If the certificate can't be used, the installer prints the exact error, falls back to a temporary signature, and Settings shows which permission to grant again. To see what's in your keychain and how the app is signed: `bash ~/bolo-src/bolo/mac/sign.sh --check`.
- Clears Bolo's old permission entries only when the signature really changed (stored in `~/.bolo/.requirement`). An update with the same signature keeps your permissions.
- If plain signing doesn't work, it trusts the certificate for code signing only, in your user's trust settings. macOS shows a password box for this, and the installer tells you before it appears.
- Keeps the signed app untouched: no Python cache files are written inside it, and its `engine/bolo` folder is read-only. It ends with `sign.sh --verify`, which prints whether Bolo is signed with "Bolo Local Signing" and whether its seal is intact. Run it any time with `bash ~/bolo-src/bolo/mac/sign.sh --verify`.
- To remove Bolo completely: `chmod -R u+w ~/Applications/Bolo.app && rm -rf ~/Applications/Bolo.app ~/.bolo`.
- Replaces every old Bolo tile in the Dock with one fresh tile, so you never see a stale icon.
- Gets the speech model ready (a one-time ≈460 MB download with a progress bar, or reuses a copy already on your Mac) and loads it once. Your first dictation is then instant and fully offline.

**Faster on Apple Silicon:** Settings › Speed › *Auto* (the default) tries the Apple GPU first and uses the CPU if the GPU isn't available. Choose *Apple GPU* or *CPU* to force one. Settings shows what it's actually running on.

**Where everything lives on a Mac**
| Path | What |
|---|---|
| `~/Applications/Bolo.app` | The app |
| `~/.bolo/config.yaml` | All your settings |
| `~/.bolo/models/small/` | The speech model, as plain files, downloaded once |
| `~/.bolo/venv/` | The hidden speech engine |
| `~/.bolo/bolo.log` | Log. It never contains what you said. |
| `~/bolo-src/` | Source code (this repo) |

**Windows:** `powershell -ExecutionPolicy Bypass -File scripts\install_windows.ps1`. **Linux (X11):** `bash scripts/install_linux.sh`. These two use the simpler Python version with a floating button.

---

## Make it yours

Everything is in **`~/.bolo/config.yaml`**. Right-click the button › *Open settings*. Bolo reloads the file before every recording, so you never need to restart it.

```yaml
model: small                 # large-v3-turbo for best Hindi
language: auto               # auto | en | hi | hinglish
hindi_script: roman          # roman | devanagari
hotkeys:
  hold_to_talk: alt_r        # e.g. ctrl_r, f8, cmd_r
  hands_free: ctrl+alt+space
vocabulary: [Claude, Jagrit, Supabase]      # words it should spell right
replacements:
  "my email": "me@example.com"
send_phrases: ["send it", "bhej do"]
smart_filter:
  elsewhere: ignore          # ignore | clipboard | type
  write_into: [chatgpt, claude, notion]     # add your own apps or sites
```

Check a recording without typing anything: `python -m bolo --transcribe some.wav`

### Code map
| File | What's inside |
|---|---|
| `bolo/app.py` | The flow: hotkey → mic → Whisper → clean-up → smart filter → type |
| `bolo/transcriber.py` | faster-whisper settings and English/Hindi/Hinglish logic |
| `bolo/textproc.py` | Filler removal, replacements, punctuation, "send it" |
| `bolo/focus.py` | Finds which app or tab is in front (Mac, Windows, Linux) |
| `bolo/hotkeys.py` | Hold, tap and combo shortcuts |
| `bolo/ui.py` | Floating button for Windows/Linux |
| `bolo/engine.py` | Speech engine that the Mac app talks to |
| `mac/Sources/*.swift` | Native Mac app: pill, hotkeys, mic, paste, settings |
| `bolo/default_config.yaml` | All settings, with comments |

Run the tests: `python -m pytest tests`

---

### Why not just use an existing open-source app?
Good free ones exist, and Bolo uses the same approach (local Whisper with VAD):
[**Handy**](https://github.com/cjpais/Handy) (MIT, Rust/Tauri),
[**OpenWhispr**](https://github.com/OpenWhispr/openwhispr) (MIT, Electron) and
[**VoiceInk**](https://github.com/Beingpax/VoiceInk) (Mac only).
None of them has a Hinglish-first mode or the "am I writing, or just talking?" smart filter. They are also large codebases that are hard to change. Bolo is small enough to change in an evening.

Built on [faster-whisper](https://github.com/SYSTRAN/faster-whisper) (MIT) and OpenAI Whisper models (MIT).
