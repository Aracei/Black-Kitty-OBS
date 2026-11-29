<div align="center">
<img src="docs/media/screaming-cat.png" width="210" alt="Black Kitty">

# Black Kitty OBS

**A lively cat avatar for OBS, no webcam required.**

`v0.9.0` · Windows / OBS Studio · HTML + Lua · local

[Download](docs/download/Black_Kitty_OBS_0.9.0.zip) · [Russian README](README.md) · [Telegram](https://t.me/cat_headphone)
</div>

> The 0.9.5 development branch adds [local face tracking](SETUP_0.9.5.md). The 0.9.0 release remains the stable build.

![Emotion gallery](docs/media/emotions.jpg)

A lightweight, voice-reactive character with eight speaking expressions, sleep and break modes, independent gaze and eyelids, procedural motion, deformable geometry and configurable speech articulation. It uses OBS WebSocket for microphone levels and an OBS Lua script for global hotkeys. No separate tracker, executable, Python installation or subscription is needed for the current version. The UI is currently Russian.

## Black Kitty in action

| Delight | Panic while speaking |
| :---: | :---: |
| ![Delight](docs/media/live-delight.png) | ![Panic while speaking](docs/media/live-panic.png) |

**Mood controls**

![Mood controls](docs/media/live-controls.png)

## Setup

1. Extract the release ZIP to a permanent folder. Enable OBS WebSocket under Tools → WebSocket Server Settings; keep authentication enabled.
2. Add a microphone and Browser source. Enable Local file and select `Black_Kitty_OBS_0.9.0.html`. Start with 1000 × 1000.
3. Right-click the browser source → Interact. Enter local host, port (usually 4455) and password in the connection tab. Select the microphone in Audio.
4. Create the internal control channel from Connection settings. Add `Black_Kitty_Hotkeys.lua` via Tools → Scripts, and check OBS hotkey settings.
5. Hide the panel before streaming; H in the interaction window or double-click brings it back.

NumPad 1–9: frustration, crying, surprise, anger, normal, contempt, panic, delight, break.

Version 0.9.0 is the current pre-1.0 release. Compatibility across different OBS setups still needs further testing. The face-tracking experiment is archived separately.

Black Kitty OBS is a project by Aracei, based on a sticker pack he assembled and adapted for his Telegram channel [@cat_headphone](https://t.me/cat_headphone). The original black cat artist is unknown. Redistribution rights for the underlying artwork have not been verified. No license has been assigned. See [NOTICE](NOTICE.md).

## Contact

Project Telegram: [@cat_headphone](https://t.me/cat_headphone).
