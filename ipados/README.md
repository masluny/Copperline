# CrankUp for iPad

The iPad version of [CrankUp](https://github.com/masluny/CrankUp): low-latency guitar effects with
17 effects and 52 factory tones. The C++ DSP engine and the `catalog.xml` of effects and tones are
the same files the Windows and macOS apps use. The app around them is SwiftUI for iPadOS 17 and later.

| 13-inch, landscape | 11-inch, portrait | Split View |
| :---: | :---: | :---: |
| <img src="../docs/ipad/ipad-13-landscape.png" width="420"> | <img src="../docs/ipad/ipad-11-portrait.png" width="230"> | <img src="../docs/ipad/ipad-split-half.png" width="160"> |

## Open and run

Needs Xcode 16 or later. Open `ipados/CrankUp.xcodeproj`, choose an iPad simulator or your iPad, and run.
To run it on your own iPad, choose your team under **Signing & Capabilities** first.

Plug in an audio interface (USB-C, or Lightning with the Camera Connection Kit) or a guitar adapter,
open **Settings** and choose the guitar input. Then tap **Start Monitoring**, start with the volume low,
and allow microphone access when iPadOS asks.

## What changed from the macOS app

| Area | macOS | iPad |
| --- | --- | --- |
| Audio host | AUHAL on any CoreAudio device, aggregate device for split input/output | RemoteIO on the AVAudioSession route ([host.cpp](Sources/CrankHost/host.cpp)) |
| Devices | Pick any input and output | Pick the input; output follows what is connected (interface, headphones, AirPlay/Bluetooth button) |
| Input processing | none | `measurement` mode, so iPadOS adds no gain control or noise reduction |
| Safety | | Refuses built-in mic + built-in speaker (feedback); stops when the device is unplugged, on calls and Siri |
| Background | | Keeps playing while you switch to a backing track in another app |
| Presets and IRs | Open/Save panels | Files app: Open, Save, open `.crankup` from Files, Mail or AirDrop |
| XML | `XMLDocument` | Small `XMLParser` reader; files are compatible both ways |
| Layout | One window size, 1020×690 minimum | Three layouts: landscape (as on macOS), portrait (stacked editor), Split View and Slide Over (stacked header, knobs in two columns, scrolls when needed) |
| Touch | Mouse, Shift for fine control | Drag knobs up/down; slide sideways while dragging for finer steps; double-tap for the default. Touch and hold a module for its menu, or drag it onto another module to move it. 44-point touch targets |
| Keyboard | Menu commands | Same commands and shortcuts with a hardware keyboard: Space, ⌘R, ⌘B, ⌘O, ⌘S, ⌘, |

Not carried over: the Copperline migration (iPad never had Copperline) and the HostCheck executable,
which is now a launch argument (below).

## Checks

Run on a booted simulator after building:

```bash
xcrun simctl launch --console-pty booted io.github.masluny.crankup --selftest
```

```bash
xcrun simctl launch --console-pty booted io.github.masluny.crankup --hostcheck
```

```bash
xcrun simctl launch --console-pty booted io.github.masluny.crankup --snapshot /tmp/crankup-ipad
```

- `--selftest`: the catalogue, all 53 factory entries, preset round trips (including names with XML characters and a preset in the macOS layout), WAV import, Copperline presets and drag-and-drop order.
- `--hostcheck`: runs RemoteIO and the engine with the heaviest chain, no input and −60 dB master, and checks the callback count and load. It is silent.
- `--snapshot`: renders the screens at iPad sizes, light and dark, into the folder.

In the simulator the feedback guard is off, because the simulator reports the Mac's devices as built-in.
Use headphones there.

## Layout

| Folder | Contents |
| --- | --- |
| `engine/` | Shared C++17 DSP engine, unchanged from CrankUp |
| `shared/` | `catalog.xml`, unchanged |
| `ipados/Sources/CrankUp` | SwiftUI app |
| `ipados/Sources/CrankHost` | RemoteIO host behind the same C interface as macOS |
| `ipados/Resources` | Info.plist, app icons (light, dark, tinted), colours |
| `ipados/project.yml` | [XcodeGen](https://github.com/yonaskolb/XcodeGen) spec; run `xcodegen` in `ipados/` after adding files |
| `ipados/make_icons.py` | Renders the app icons from the CrankUp mark (needs `rsvg-convert`) |

The folders mirror the CrankUp repository, so `ipados/` can sit next to `macos/` and `windows/` there.
