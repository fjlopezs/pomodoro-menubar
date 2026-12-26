# Pomodoro (menu bar)

Tomighty-style Pomodoro timer for the macOS menu bar, written in Swift/AppKit.

- Wind sound on start, looping tic-tac while running, rewind on stop/restart, desk bell when done.
- Timer logic is a pure state machine (`Sources/StateMachine.swift`).
- Configurable durations, long break every N pomodoros, auto-start, open at login.

## Build and install

```bash
./build.sh     # builds build/Pomodoro.app
./install.sh   # copies to /Applications and enables open at login
```

Requires macOS 13+ and the Xcode command line tools.

## Sounds

`Resources/sounds` comes from [Tomighty](https://github.com/tomighty/tomighty); see `sound-licenses.txt`.
