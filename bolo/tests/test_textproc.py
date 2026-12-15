from pathlib import Path

import yaml

from bolo import textproc
from bolo.focus import matches

CFG = yaml.safe_load((Path(__file__).parents[1] / "bolo" / "default_config.yaml").read_text())


def p(s):
    return textproc.process(s, CFG)


def test_fillers_and_punctuation():
    assert p("um so basically uh fix this bug").text == "So basically fix this bug."


def test_hinglish_kept_roman():
    assert p("kal meeting hai toh remind karna").text == "Kal meeting hai toh remind karna."


def test_devanagari_gets_danda():
    assert p("मुझे कल याद दिलाना").text == "मुझे कल याद दिलाना।"


def test_send_phrase_presses_enter():
    r = p("write a poem about chai, bhej do.")
    assert r.press_enter and r.text == "Write a poem about chai."


def test_new_line_replacement():
    assert p("Hello, new line, how are you").text == "Hello\nHow are you."


def test_hallucination_dropped():
    assert p("Thanks for watching!").text == ""
    assert p("   ").text == ""


def test_smart_filter_matching():
    pats = CFG["smart_filter"]["write_into"]
    assert matches({"app": "Google Chrome", "title": "ChatGPT", "url": "https://chatgpt.com/c/1"}, pats)
    assert matches({"app": "Claude", "title": "", "url": ""}, pats)
    assert not matches({"app": "Spotify", "title": "Liked Songs", "url": ""}, pats)
    assert not matches({"app": "Google Chrome", "title": "YouTube", "url": "https://youtube.com"}, pats)


def test_settings_menu_keeps_comments(tmp_path, monkeypatch):
    from bolo.config import Config

    c = Config(tmp_path / "config.yaml")
    c.set_and_save("language", "hinglish")
    c.set_and_save("hands_free.silence_seconds", 2.5)
    c.set_and_save("smart_filter.enabled", False)
    assert c["language"] == "hinglish"
    assert c["hands_free"]["silence_seconds"] == 2.5
    assert c["hotkeys"]["hands_free"] == "ctrl+alt+space"  # same key name elsewhere untouched
    assert c["smart_filter"]["enabled"] is False
    assert "# how long you pause" in c.path.read_text()
