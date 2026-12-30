# Mechmac

Free, open-source mechanical keyboard sound & experimental trackpad haptics for Apple Silicon MacBooks (`macOS 14+`).

## What It Does
- **Sub-10 ms Mechanical Sound:** Lock-free C11 32-voice CoreAudio mixer (`128`-frame hardware buffer @ `48 kHz`) with separate **key-down** and **key-up** sounds, key-zone differentiation (Space, Enter, Backspace, Modifiers, Function, Alphas), round-robin variations, and spatial stereo panning.
- **9 Real Recorded Switch Profiles + Mechvibes Importer:** Ships with trimmed (`0.08 ms` attack) `48 kHz` real switch recordings — **Holy Panda**, **Gateron Ink Black**, **Durock Alpaca**, **NovelKeys Cream**, **Kailh Box Navy**, **Cherry MX Blue PBT**, **Cherry MX Brown PBT**, **Topre Electro-Capacitive**, and **IBM Buckling Spring** — plus import support for custom `pack.json` and Mechvibes `config.json` folders.
- **Typing Force Dynamics (Apple Silicon):** Reads the MacBook's internal `800 Hz` SPU motion sensor (`AppleSPUHIDDevice`) via a `14 ms` lookback buffer (zero added audio delay) to scale strike volume, pitch tilt, and multi-velocity layers (when supported by a pack) to how hard you type.
- **Experimental Trackpad Haptics + Optional Sub-Bass Thump:** Off by default. Uses the Force Touch trackpad actuator (`MultitouchSupport` loaded dynamically via `dlopen`) with Light / Medium / Strong presets and a **Buzz Test** button, plus an optional `82 Hz` speaker chassis thump. *(Note: MacBook keys have no actuators under individual keycaps, so trackpad haptics are felt mostly through the trackpad / lower palm rest.)*
- **Smart Context Rules:** Auto-mutes when an external keyboard is active, during microphone calls, on Bluetooth audio (optional), or inside excluded apps; pauses automatically during macOS Secure Input (password fields).

## Build, Test & Run Locally

```bash
chmod +x scripts/build_app.sh
./scripts/build_app.sh
build/Mechmac.app/Contents/MacOS/Mechmac --self-test
open build/Mechmac.app
```

## First Launch & Permissions
1. Because this project is free and does not pay for an Apple Developer ID ($99/yr), on first launch macOS may show an unverified developer prompt. Click **Done**, then open **System Settings → Privacy & Security → Open Anyway** (or run `xattr -cr /Applications/Mechmac.app`).
2. Click **Grant Input Monitoring** in the Mechmac window and enable **Mechmac** under **System Settings → Privacy & Security → Input Monitoring** (click **Relaunch Mechmac** if macOS prompts to quit & reopen). Keystrokes are never logged, stored, or sent anywhere.

## Free Hosting & Distribution
- **Source & Releases:** Hosted at [kush0712/Mechmac](https://github.com/kush0712/Mechmac); move `Packaging/github-release-workflow.yml` to `.github/workflows/release.yml` and tag a release (`v1.0.0`) to build and upload `Mechmac.dmg` automatically.
- **Website:** Enable GitHub Pages serving `/docs` for `https://kush0712.github.io/Mechmac/`.
- **Homebrew Tap:** Use the cask template in `Packaging/homebrew/mechmac.rb` (update `sha256` per release) in your `homebrew-tap` repo.

## License & Credits
- Source code is licensed under the [MIT License](LICENSE).
- Sound pack attributions and licenses (MIT & CC BY 4.0) are listed in [CREDITS.md](CREDITS.md).
