# Putting Booth in the Microsoft Store

**Booth Vocal Studio** is live in the Store since December 2026 ([Store link](https://apps.microsoft.com/detail/9NDKR1RHMDLW)). Follow these steps again for
every update. Store rules below were read on 23 December 2026 (Store Policies 7.20).

## 1. Build and try the package

```powershell
cd windows
.\package-msix.ps1 -Install      # tests, package, and a test install. Needs Developer Mode.
```

- [ ] Booth Vocal Studio opens from the Start menu, with the right icon there and in the taskbar.
- [ ] Your settings from the other Booth are there, and your songs are in the list.
- [ ] Record, listen, and save a WAV and an MP3 in Quick Vocal. Windows may ask about the microphone.
- [ ] In the Studio, FL Studio renders a song, and **Open in FL Studio** opens it.
- [ ] If you use a local AI: download a small model and ask something.
- [ ] `.\package-msix.ps1 -Uninstall`: your songs are still in `Music\Booth`.

The version is `<Version>` in `src/Booth.App/Booth.App.csproj`. Raise it for every upload; the Store refuses the same one twice.

## 2. Submit in Partner Center

- [ ] **Packages**: upload `publish\BoothVocalStudio_<version>.0_x64.msix`. Unsigned is right, the Store signs it. Windows 10 and 11
      desktop only.
- [ ] **Pricing**: free. **Category**: Music.
- [ ] **Privacy policy URL**: `https://www.seednseeds.com/booth/privacy/`. Required, because Booth uses the
      microphone.
- [ ] **Age ratings**: fill in the questionnaire. Booth has no shared content, chat, ads or purchases. It can show text written by an AI.
      The answers are Umair's declaration. With AI content, swearing and drug references answered yes (the AI can write such words), the Store
      gives 12+, Teen in the US, 14 in Brazil and Chile, and 18+ in Russia.
- [ ] **Generative AI**: say **yes**. Ask Booth and *Help me write* make text live. The Store requires that, a line about it in the
      description (below), and a way to report an answer (**Settings › Report an AI answer**).
- [ ] **Restricted capability `runFullTrust`**, the reason to paste:
      > Booth is a desktop app (.NET, Win32). It records and plays audio through the Windows audio APIs, keeps songs in the Music folder, and
      > can start FL Studio, which the user installs separately.
- [ ] **Notes for certification**, to paste:
      > No account is needed. To test without any other software: choose Quick Vocal on the first screen, drop in any MP3, press Record, sing
      > or speak, stop, and press Save the song. FL Studio, Ardour and AI are optional. Ask Booth needs the user's own API key or a model on
      > the PC. Only when the user asks for a local model, Booth downloads the model file from Hugging Face and llama.cpp (the open source
      > program that runs it) from its GitHub releases. No drivers or services are installed.

## 3. The listing

**Pictures**

- [ ] Screenshots: PNG, at least 1366 × 768, 1 required, 4 or more suggested, 10 at most. `store/` has 1920 × 1080 ones, in this
      order: `start.png` (Realtime Orchestra as the highlight), `orchestra-playing.png`, `orchestra-brief.png`, `orchestra-short.png`,
      `exports.png`, `notifications.png`, then the older `quick-vocal.png` and `studio.png` drafts. The new six are rendered from the
      app with sample songs, on a computer without FL Studio or a local AI model: the orchestra plays its built-in parts, and two
      players are shown writing their next phrase as they do with a model. Check them against the app on your PC before you upload.
- [ ] Tile icon 300 × 300: `store/tile-300.png`.
- [ ] The icons inside the package are in `msix/Assets` (`msix/make-assets.sh` makes them again from `docs/brand`).

**Short description**

> Sing over a beat and save a finished song. Or let Booth build the band around your voice.

**Description**

> Sing over a beat and walk away with a finished song, compose the music first, or let Booth build a whole band around your voice. Free, with no account.
>
> Pick a picture and start: eleven ways to make a song, each one click away. Six of them need FL Studio or Ardour, which are separate programs. The others need nothing else.
>
> QUICK VOCAL: from a beat to a finished song, on one screen
> • Drop in a beat (MP3, WAV or M4A). Booth hears its tempo and key.
> • Put on headphones and sing. Every take is kept.
> • Pick one of six vocal sounds: pop, trap, R&B, lo-fi, acoustic or big ballad. Then shape clarity, warmth, smoothness, echo and space.
> • Clean up room noise.
> • Hear your mix as it would sound on a phone, in earbuds or in a car.
> • Save a mastered WAV, an MP3 or the separate stems.
> It works offline: no music program and no AI.
>
> REALTIME ORCHESTRA: conduct an orchestra of AI players
> • Pick a ready-made brief (Blockbuster epic, K-drama ballad, Korean thriller, Gugak fusion, Sufi epic and more) or a style.
> • Eleven players, from strings, horns and choir to timpani, harp and a hybrid synth, play it live. Each one writes its own part
>   as the music plays, with a small AI on your PC, or with its built-in parts and no AI at all.
> • Cue players in and out, hand over the theme, turn the energy knob, jump to the climax.
> • Save it as WAV, MP3 or MIDI, or turn a section into a vertical video for Reels, Shorts or TikTok.
>
> EXPORTS AND NOTIFICATIONS
> • Everything you make is in one place: audio, videos, MIDI, lyrics and kits.
> • Booth tells you when long work is done or a file is ready.
>
> MAKE THE MUSIC FIRST
> • Jam live: just sing, and the band follows your key, your chords and your energy.
> • Compose a song: start from one of 20 templates, set the length, key, tempo and band, and hear every change. Then sing on it, or export it for a producer.
> • Break down a track: see the tempo, key and parts of a song you love, and learn how it is built. With FL Studio or Ardour, Booth can write a new instrumental with a similar shape and feel.
> • Score a story or game: drop in a script, a book or a list of levels. Booth reads the mood of each scene and writes a soundtrack, with themes for the main characters.
>
> STUDIO: a band around your voice (needs FL Studio or Ardour)
> • Sing an idea, sing over a song, or bring a vocal you already have.
> • Booth finds your key and tempo and writes chords, bass, drums and keys around your melody.
> • Choose from 18 styles, from pop, hip-hop, trap and house to desi pop, ghazal, bhangra and qawwali.
> • Compare three different ideas for the same vocal, and keep the one you like.
> • Move the song to a key that suits your voice.
> • Tune your take and add harmonies made from your own voice.
> • Put your words on screen while you record.
> • Every change is a new version, so you can always go back.
> • Open the result as a real FL Studio or Ardour project, with your voice in it and every part editable.
>
> ASK BOOTH (optional, uses generative AI)
> Say what you want changed, or get help with words for a tune you hummed. The answers are written live by an AI: a model on your own PC, or a cloud provider with your own key, which may cost money. AI can get things wrong or write something you don't want, so check it. You can report an answer in Settings.
>
> YOUR VOICE STAYS YOURS
> Your recordings stay on your PC. Booth is free and open source.

**What's new in this version** (1.1.0)

> Eleven ways to start, each one click away, on a new start screen with pictures.
> • Compose a song first: 20 templates, 1 to 7 minutes long, in any key. Sing on it or export it for a producer.
> • Break down a track: see how a song is built, and get a new instrumental with a similar shape and feel (the instrumental needs FL Studio or Ardour).
> • Score a story or game: a script, a book or game levels become a soundtrack.
> • 18 song styles, up from 9. New: pop, hip-hop, trap, reggaeton, desi pop, ghazal, bhangra, qawwali and sufi rock.
> • The window fits smaller screens, and Booth shows what it is doing while it gets a recording ready.

**Product features**

- Sing over any MP3, WAV or M4A beat
- Six vocal sounds, from clean pop to big ballad
- Room noise clean-up
- Mix check: phone, earbuds and car
- Save a mastered WAV, an MP3 or stems
- Quick Vocal works offline, with no account
- Compose a song from 20 templates, and export it for a producer
- Break down a track into its tempo, key and parts
- Turn a script, a book or game levels into a soundtrack
- 18 song styles, from pop and trap to ghazal and bhangra
- A band written around your melody (needs FL Studio or Ardour)
- Three ideas for one vocal (needs FL Studio or Ardour)
- Vocal tuning and harmonies from your own voice (Studio mode)
- Open your song as an FL Studio or Ardour project
- Optional AI help, on your own PC or with your own key

FL Studio is Image-Line's trademark. Name it only to say what Booth works with, and don't use its logo.

- [ ] Website (under **Properties**, not in the listing): https://www.seednseeds.com/booth/
- [ ] Search terms: vocal recorder, sing over beat, vocal effects, mixing, mastering, songwriting, karaoke recorder.

## How the Store version differs

- **Settings and downloaded AI models** are in `%LOCALAPPDATA%\Packages\UmairAdil.BoothVocalStudio_mnx95e59h6788\LocalState\Booth`, not
  `%APPDATA%\Booth`. Windows gives Store apps a private AppData that other programs may not see, and Booth passes model files to
  llama.cpp. On its first start it copies the settings of a Booth that was installed another way. See `AppFolder.cs`.
- **Songs** are in `Music\Booth` in every version. Two versions of Booth on one PC share them; don't open the same song in both at once.
- **Open in FL Studio** goes through Windows Explorer, so `.flp` files open in the FL Studio that Windows has set for them, not the
  one picked in Booth's settings. That keeps settings you change in FL Studio out of Booth's private registry. While Booth renders, it
  starts FL Studio itself; FL settings saved during a render can stay private to Booth.
- **Updates** come from the Store.
