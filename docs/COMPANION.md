# Bitfocus Companion

## Set up

Follow the [module's readme](../companion-module/README.txt). It's also in the disk image and on each release.

**Presets** has ready-made buttons.

- **Actions**: start, stop, start or stop, skip or restore the next service, set title, speaker or scripture.
- **Feedbacks**: recording, about to stop, any warning, critical warning, no video, no sound, next service skipped, not connected.
- **Variables**: status, time recorded, time left, service, next service, warning, video format, sound level, free hours, title, speaker, scripture.

## Protocol

TCP, port 8771 by default. Each message is one line of JSON. The connection isn't encrypted.

Begin with `{"cmd":"hello","passcode":"…"}`. The app answers `{"type":"hello",…}`, then sends the current state and sends it again whenever it changes. A wrong passcode gets an error with the code `bad_passcode`, and the connection closes.

| Command | Effect |
| --- | --- |
| `record_start`, `record_stop`, `record_toggle` | Control recording. Stopping a scheduled recording ends it for that service. |
| `skip_next`, `restore_next`, `skip_next_toggle` | Skip or restore the next weekly service |
| `set_details` | Set `title`, `speaker` and `scripture`. Fields left out stay unchanged. |
| `ping` | Answers `{"type":"pong"}` |

A refused command gets `{"type":"error","code":"rejected","message":"…"}`. The fields of the state message are listed in `RemoteState` in `Sources/SermonCore/RemoteControl.swift`.
