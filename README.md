<div align="center">

<img src="./assets/icons/astertune_icon.png" alt="AsterTune app icon" width="112" height="112">

# AsterTune

**A local music player built with Flutter & Rust.**

<p align="center"><img src=https://img.shields.io/sourceforge/dt/bloomee?style=for-the-badge&logoSize=auto&label=DOWNLOADS(SF)
 /> <a href="https://github.com/HemantKArya/BloomeeTunes/releases/latest"><img alt="GitHub Downloads (all assets, all releases)" src="https://img.shields.io/github/downloads/HemantKArya/BloomeeTunes/total?style=for-the-badge&label=DOWNLOADS(GH)" >
<img alt="GitHub Release" src="https://img.shields.io/github/v/release/HemantKArya/BloomeeTunes?display_name=release&style=for-the-badge&color=f01d7c" ></a>
<img alt="GitHub License" src="https://img.shields.io/github/license/HemantKArya/BloomeeTunes?style=for-the-badge&color=1881cc" > <img alt="GitHub Actions Workflow Status" src="https://img.shields.io/github/actions/workflow/status/HemantKArya/BloomeeTunes/checkout.yml?style=for-the-badge" > <br><img src=https://img.shields.io/badge/Windows-0078D6?style=for-the-badge&logo=windows&logoColor=white > <img src=https://img.shields.io/badge/Android-3DDC84?style=for-the-badge&logo=android&logoColor=white /> <img src="https://img.shields.io/badge/Linux-FCC624?style=for-the-badge&logo=linux&logoColor=black"/>
</p>


<a href="https://trendshift.io/repositories/11533" target="_blank"><img src="https://trendshift.io/api/badge/repositories/11533" alt="Bloomee on Trendshift" width="250" height="55"/></a>

 **AsterTune** is an open-source player for the music on your device, based on BloomeeTunes. Browse your files, organize playlists, and play without an account or internet connection.

**[Original project website](https://tunes.bloomeex.org)** · **[Upstream releases](https://github.com/HemantKArya/BloomeeTunes/releases/latest)** · **[More from Bloomeex](https://bloomeex.org)**

</div>

<div align="center">
  <p float="left">
    <img src="./assets/docs/playlistview.png" width="48%" />
    <img src="./assets/docs/artistview.png" width="48%" />
  </p>
  <p float="left">
    <img src="./assets/docs/playerview.png" width="48%" />
    <img src="./assets/docs/lyricsview1.png" width="48%" />
<img src="./assets/docs/banner2BloomeScrnShot.png" width="90%"/>
  </p>
</div>

---
> ⚠️ **SECURITY WARNING: BEWARE OF FAKE WEBSITES!** ⚠️    
> Due to the app's popularity, several unofficial websites claim to be the "official" Bloomee site. The ONLY official websites maintained by me are:
> 
> - https://tunes.bloomeex.org
> - https://hemantkarya.github.io/BloomeeTunes/
>
> These two URLs are the only official and safe sites for Bloomee. Do not trust other websites claiming to be official — unofficial sites may distribute modified APKs or malware. I am **not responsible** for any damage, privacy loss, or issues caused by downloading the app from third-party sources.
---

## Local playback build

AsterTune opens Local Music. Playback requires an audio file on this device,
including previously downloaded tracks that are still available. Online
discovery, streaming, and new music downloads are not available. Existing
files and playlists are not deleted during an upgrade.

Grant audio access on Android, select a music folder on desktop, or import
files and link folders on iPhone. Use the scan button in Local Music to
refresh the library manually. App updates can still be checked from Settings.
See [Branding](docs/branding.md) for the artwork source and icon regeneration.

### Local Windows release build

Windows development uses the same Flutter version and UCRT64 native audio
runtime as CI. Install the prerequisites and native dependencies once from an
**elevated PowerShell** if needed:

```powershell
.\setup_windows_build.ps1
```

After changing Dart, Rust, or Windows code, build and launch the release app
with one command from the repository root:

```powershell
.\run_windows_release.ps1
```

The first release build also compiles the local MPV/DSP/Steam Audio runtime and
can take several minutes. Later runs reuse `build\windows-local\audio`; use
`-CleanNativeRuntime` only when changing the native runtime sources or toolchain.
Use `-NoRun` to build without launching, and `-SkipNativeRuntime` only when the
runtime cache already exists.

Local lyrics also work without plugins. Put a UTF-8 `Song.lrc` next to
`Song.mp3` in a readable music folder, or store lyrics in the audio file's
lyrics tag. Lines with LRC timestamps scroll in sync; plain lyrics are shown
as text. On iPhone, link the folder to use adjacent lyrics from Files. Adding
an individual audio file copies the audio only, including any lyrics in its tag.

## Music visualizer

Open **Settings → Music visualizer** or tap the spectrum icon on the player.
Choose from six audio-reactive styles, from a segmented retro meter to a star
tunnel. The player, lyrics strip and full-window stage each remember your
settings for each style. Turn off **Replace album cover** to bring back the
artwork. On the stage, toggle lyrics independently, press `F11` for fullscreen
or press `H` to hide the controls. No microphone permission is needed.

## 🚀 Features & Roadmap

- [x] 🚫 **Ad-Free Experience:** Zero interruptions, just pure music.
- [x] 📂 **Local Music:** Play imported music and audio already saved on your device.
- [x] 🎤 **Karaoke-Style Lyrics:** Time-synced lyrics with manual offset adjustment.
- [x] 🎛️ **Audio Equalizer:** Built-in Equalizer and customizable Crossfade transitions.
- [x] 🖥️ **Cross-Platform:** Native media controls and shortcuts for Windows, Linux, and Android.
- [x] 💾 **Backup & Restore:** Easily export/import your library and settings via JSON or M3U.
- [x] 🆎 **Multi-Language Support:** Localized app interface for global users *(Implementing more languages..)*

---
## 🌍 Language Support

| Language | Native Name | Status |
|----------|------------|--------|
| 🇮🇳 Hindi | हिन्दी | ✅ Complete |
| 🇺🇸 English | English | ✅ Complete |
| 🇰🇷 Korean | 한국어 | ✅ Complete |
| 🇩🇪 German | Deutsch | ✅ Complete |
| 🇪🇸 Spanish | Español | ✅ Complete |
| 🇯🇵 Japanese | 日本語 | ✅ Complete |
| 🇨🇳 Chinese | 中文 | ✅ Complete |
| 🇫🇷 French | Français | ✅ Complete |
| 🇵🇹 Portuguese | Português | ✅ Complete |
| 🇹🇷 Turkish | Türkçe | ✅ Complete |

> 🟢 All translations are fully completed and maintained, Still if you feel any language needs more thought then please feel free to open the issue.
---

<h2 align="center">Upstream Downloads</h2>

<h4 align="center">Available for Android, Windows & Linux (Dev) 😍</h4>

<p align="center">
  <a href="https://github.com/HemantKArya/BloomeeTunes/releases/latest">
    <img src="https://img.shields.io/badge/GitHub_Releases-100000?style=for-the-badge&logo=github&logoColor=white" height="40"/>
  </a>
  &nbsp;
  <a href="https://sourceforge.net/projects/bloomee/files/latest/download">
    <img alt="Download the original BloomeeTunes" src="https://a.fsdn.com/con/app/sf-download-button" height="40">
  </a>
</p>
<p align="center">
  <a href="https://apt.izzysoft.de/fdroid/index/apk/ls.bloomee.musicplayer">
    <img alt="izzyondroid" src="https://gitlab.com/IzzyOnDroid/repo/-/raw/master/assets/IzzyOnDroidButtonGreyBorder.svg" height="45"/>
  </a>
</p>

---

## 💖 Support the Development

Bloomee is a passion project. I spend countless hours building, refining, and fixing bugs to give everyone a premium, ad-free music experience. If you love the app and want to see it grow, consider supporting my work! 

Every contribution, big or small, keeps the music playing. ☕🎶

<p align="center">
  <a href="https://liberapay.com/hemantkarya/donate">
    <img alt="Donate using Liberapay" src="https://liberapay.com/assets/widgets/donate.svg">
  </a>
</p>
<p align="center">
  <img src="https://img.shields.io/liberapay/receives/hemantkarya?style=for-the-badge"> 
  <img src="https://img.shields.io/liberapay/patrons/hemantkarya?style=for-the-badge">
</p>

---

## 🤝 Contribute to Bloomee

**Every note counts!** Whether you're a seasoned developer or a beginner (I am relatively new to Flutter myself!), your pull requests, bug reports, and feature suggestions are highly appreciated. 

Contributing to Bloomee is a great way to learn **Flutter, clean architecture, and BLoC patterns** in a real-world codebase.

1. **Discuss:** Open an Issue first to discuss your idea.
2. **Fork & Clone:** Fork the `main` branch.
3. **Branch & Build:** Create your feature branch.
4. **Pull Request:** Submit a PR and let your code join the Bloomee symphony!

*Please read our [CONTRIBUTING.md](CONTRIBUTING.md) for detailed guidelines.*

---

## 📫 Get in Touch

Have questions, feedback, or just want to say hi? Connect with me here:

<div align="center">

<a href="https://www.linkedin.com/in/iamhemantindia/"><img src="https://img.shields.io/badge/LinkedIn-0077B5?style=for-the-badge&logo=linkedin&logoColor=white"/></a>
<a href="https://x.com/iamhemantindia/"><img src="https://img.shields.io/badge/X-000000?style=for-the-badge&logo=x&logoColor=white"/></a>
<a href="https://instagram.com/iamhemantindia/"><img src="https://img.shields.io/badge/Instagram-E4405F?style=for-the-badge&logo=instagram&logoColor=white"/></a>
<a href="mailto:iamhemantindia@protonmail.com"><img src="https://img.shields.io/badge/ProtonMail-6D4AFF?style=for-the-badge&logo=protonmail&logoColor=white"/></a>

</div>

<p align="center"><i>Made with ❤️</i></p>
