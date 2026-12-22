<img src="Art/Cliplet.png" width="112" alt="A coral recording dot framed in violet">

# Cliplet

Put a frame around part of your screen. Record a few seconds. Get a clip small enough to send.

A native Swift and AppKit utility for **Apple silicon, macOS 15 Sequoia or later**. Cliplet uses ScreenCaptureKit to record and a separate Homebrew installation of FFmpeg to compress. No account, uploads, microphone access or global keyboard shortcuts.

## Install

With [Homebrew](https://brew.sh) in its standard Apple silicon location:

```sh
brew install --cask baketnk/tap/cliplet
```

This is a personal tap, not the official Homebrew catalog. Review [the cask](https://github.com/baketnk/homebrew-tap/blob/main/Casks/cliplet.rb) before trusting it. It installs FFmpeg if needed. If Homebrew asks for explicit trust, run `brew trust --cask baketnk/tap/cliplet` after review, then repeat the install command.

For a manual install, run `brew install ffmpeg`, download the [release ZIP](https://github.com/baketnk/cliplet/releases/latest) and move the unzipped app to Applications.

**The download is ad-hoc signed, not Apple notarized.** macOS may block it on first launch. If you trust the download, follow [Apple’s per-app instructions](https://support.apple.com/en-us/102445) in Privacy & Security. You can also build locally. No paid developer account is needed.

## Make a clip

1. Move and resize the purple frame. Keep the whole frame on one display. Only the area inside the border is recorded, without the pointer.
2. Choose **MP4 · 9 MB**, **MP4 · 5 MB**, or a silent looping **GIF** (9 MB target). System audio is on by default for MP4. It can include other apps, even outside the frame.
3. Press **Record**. Allow Screen & System Audio Recording in System Settings if prompted. You may need to reopen Cliplet after granting access.
4. The frame disappears during capture. Click **Stop** in the menu bar, or let the one-minute timer stop it. Finder reveals the result in `~/Movies/Cliplet/`.

Compression can take a moment. If a clip won't fit, Cliplet keeps the original MP4. Try a shorter recording, especially for busy GIFs. Check the output before sharing.

## Build locally

Install Xcode Command Line Tools with the macOS 15 SDK or newer, then:

```sh
brew install ffmpeg
git clone https://github.com/baketnk/cliplet.git
cd cliplet
./build.sh
open Cliplet.app
```

The script builds for arm64, assembles the icon from `Art/Cliplet.png` and signs the bundle locally. The original vector artwork is in `Art/Cliplet.svg`. FFmpeg and ffprobe are expected in `/opt/homebrew/bin/`.

To exercise the crop calculation and all three encoders without capturing the screen, pass a **copy** of a short test video named `sample.original.mp4` in a fresh directory:

```sh
Cliplet.app/Contents/MacOS/Cliplet --test /path/to/sample.original.mp4
```

## License

[MIT](LICENSE). FFmpeg is not bundled and is licensed separately.
