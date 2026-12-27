# Bitfocus Companion

## Set up

Follow the [module's readme](../companion-module/README.txt). It's also in the disk image and on each release.

**Presets** has ready-made buttons.

- **Actions**: layout, main and second picture, swap, small picture position and size, start, stop, start or stop, sound louder, quieter, level, mute and unmute, skip or restore the next service, set title, speaker or scripture.
- **Feedbacks**: layout, source is main or second, source has no video, recording, about to stop, any warning, critical warning, no video, no sound, sound muted, next service skipped, not connected.
- **Variables**: status, time recorded, time left, service, next service, warning, video format, sound meter, sound level, sound muted, free hours, title, speaker, scripture.

## Protocol

TCP, port 8771 by default. Each message is one line of JSON. The connection isn't encrypted.

Begin with `{"cmd":"hello","passcode":"…"}`. The app answers `{"type":"hello",…}`, then sends the current state and sends it again whenever it changes. A wrong passcode gets an error with the code `bad_passcode`, and the connection closes.

| Command | Effect |
| --- | --- |
| `record_start`, `record_stop`, `record_toggle` | Control recording. Stopping a scheduled recording ends it for that service. |
| `skip_next`, `restore_next`, `skip_next_toggle` | Skip or restore the next weekly service |
| `set_details` | Set `title`, `speaker` and `scripture`. Fields left out stay unchanged. |
| `layout` | `value`: `single`, `pip` or `side_by_side` |
| `main_source`, `inset_source` | `source`: 1 to 4, in the order shown in Settings |
| `swap_sources` | Trade the two pictures |
| `inset_corner` | `value`: `top_left`, `top_right`, `bottom_left` or `bottom_right` |
| `inset_size` | `value`: `small`, `medium` or `large` |
| `sound_change` | `level`: how much louder, or quieter if negative, in decibels |
| `sound_level` | `level`: -24 to 24, in decibels. 0 leaves the sound as it arrives. |
| `mute`, `unmute`, `mute_toggle` | Mute the recorded sound. A new recording always starts unmuted. |
| `ping` | Answers `{"type":"pong"}` |

A refused command gets `{"type":"error","code":"rejected","message":"…"}`. The fields of the state message are listed in `RemoteState` in `Sources/SermonCore/RemoteControl.swift`.
