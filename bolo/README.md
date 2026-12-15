<p align="center"><img src="assets/logo.png" width="140" alt="Bolo logo"></p>
<h1 align="center">Bolo · बोलो</h1>
<p align="center"><b>Your own free, private Wispr Flow.</b> Speak English, Hindi or Hinglish. Bolo types it wherever your cursor is.<br>
No subscription, no account, no cloud. The speech model runs on your own computer.</p>

---

## What it does

| You do | Bolo does |
|---|---|
| **Hold Right ⌥ Option / Right Alt**, speak, release | Types what you said into the app in front (push-to-talk) |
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

### Safety and privacy
- 🎙️ **The mic is never always on.** It opens only while you hold the key, or after you tap or click. It closes right after.
- ⏱️ Hands-free mode has hard limits. It stops after 8 s if you say nothing, and never runs longer than 120 s.
- 🔒 Audio stays in memory and is **never saved**. Transcript history is **off** by default.
- 🌐 It goes online only once, to download the speech model. Nothing is sent anywhere after that.
- 📖 About 1,100 lines of readable Python. You can check every line.

---

## Install (one command)

**Mac** (puts Bolo in your Dock):
```bash
git clone https://github.com/jagritsharma05-sudo/jagritsharma05-sudo.git ~/bolo-src
```
```bash
bash ~/bolo-src/bolo/scripts/install_macos.sh
```
The first time it runs, macOS asks for **Microphone**, **Accessibility** and **Input Monitoring**. Allow all three for *Bolo* in System Settings › Privacy & Security. Accessibility lets it paste text. Input Monitoring lets it notice your hotkey.

**Windows:** `powershell -ExecutionPolicy Bypass -File scripts\install_windows.ps1`. Then right-click the desktop icon › *Pin to taskbar*.
**Linux (X11):** `bash scripts/install_linux.sh`

Run it without installing: `pip install -r requirements.txt && python -m bolo`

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
| `bolo/ui.py` | The floating button and right-click menu |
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
