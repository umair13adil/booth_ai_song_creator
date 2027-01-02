# Booth for Windows

The Windows variant of Booth: the same singer-first app, with the same look as the Mac app, driving **FL Studio** (or
Ardour). .NET 8, [Avalonia](https://avaloniaui.net) for the UI, NAudio for the microphone and playback. For what Booth is
and why, start with the [main README](../README.md).

**To just use Booth, install [Booth Vocal Studio from the Microsoft Store](https://apps.microsoft.com/detail/9NDKR1RHMDLW).** It's free. The rest of this page is about
how it works and how to build it.

Booth on Windows works in two ways. **[Quick Vocal](#quick-vocal)** takes you from a beat to a finished song on one screen, offline, with no
music program. **Studio** is the full Booth below, with FL Studio or Ardour. Both are on the
[start screen](#start-screen), one click each.

Everything from the Mac app is here: recording to Booth's chords, singing raw, singing over a song, bringing a vocal, song
sheets and live jamming; the guided flow with Booth's five roles; the Studio with versions, one-tap changes, Ask Booth and
mastering. These are on Windows only for now:

| | |
|---|---|
| **Without a music program** | [Quick Vocal](#quick-vocal) · [Tune a vocal](#tune-a-vocal) · [Live on the mic](#live-on-the-mic) · [Extract a vocal](#extract-a-vocal) · [Compose a song first](#compose-a-song-first) · [Score a story or game](#score-a-story-or-game) |
| **Getting going** | [Setup assistant](#first-run) · [mic button](#switching-mics) · [walkthroughs](#walkthroughs) · [What Booth remembers](#what-booth-remembers) |
| **Before you record** | [Fit to my voice](#fit-to-my-voice) · [Help me write](#help-me-write-words-for-a-hummed-tune) · [Your lyrics](#your-lyrics-a-list-of-their-own) · [Vocal booth sheet](#vocal-booth-sheet-words-that-move-with-the-beat) |
| **Producing** | [Three ideas for my vocal](#three-ideas-for-my-vocal) · [Break down a track](#break-down-a-track) · [Tuning and harmonies](#tuning-and-harmonies) · redo any guided step · delete songs |
| **FL Studio** | [How Booth drives it](#how-booth-drives-fl-studio) · [live playback](#play-live-from-an-open-fl-studio) · [what works and what doesn't](#what-works-with-fl-studio-and-what-doesnt) |
| **Reference** | [Build](#build) · [packages](#packages) · [Ask Booth providers](#ask-booth-with-any-ai-provider) · [song names](#song-names) · [settings](#settings) · [screens](#screens) |

The features in the first four rows, and live playback, have automated tests but haven't all been tried yet with a real
FL Studio, microphone and singer.

```
windows/
  src/Booth.Core      music, song model, engines (FL Studio, Ardour), vocal analyzer, guided flow, vocal chain,
                      tuning, lyrics, mastering, Ask Booth (local models, Claude, OpenAI, Gemini, any OpenAI-compatible API)
  src/Booth.App       the app (Start, Record, Guide, Studio, Jam; sound, vocal and settings sheets)
  scripts/fl-studio   the MIDI script for live playback from FL Studio
  tools/Booth.FlProbe checks Booth's FL engine against the FL Studio on this PC
  msix, installer     the Microsoft Store package, the installer and the WinGet drafts
  store/              pictures for the Store listing
  tests/              arranger, .flp writer, FL Studio engine, guided flow, analyzer and audio tests
```

## Build

```powershell
winget install Microsoft.DotNet.SDK.8
cd windows
.\build.ps1            # tests, then publish\Booth.exe (self-contained, no install needed)
```

`dotnet run --project src/Booth.App` runs it from source. The core and its tests also build and run on macOS and Linux.

## Packages

| | |
|---|---|
| `.\build.ps1` | One `Booth.exe`, no install needed |
| `.\package-msix.ps1` | The Microsoft Store package. `-Install` puts it on this PC to try it (needs Developer Mode). |
| `.\build-installer.ps1` | The installer for GitHub Releases, and WinGet manifests that match it (needs Inno Setup) |

The version for all of them is `<Version>` in `src/Booth.App/Booth.App.csproj`. [STORE.md](STORE.md) goes through the Store submission and
says how the Store version differs. [LAUNCH.md](LAUNCH.md) is the checklist for a release. GitHub builds, installs and starts both packages
on Windows for every pull request that changes them, and never publishes anything.

## Start screen

A tile for every way to start, with a picture of what it does: coral is your voice, lilac is what Booth makes, white is what
you bring. One click opens it; rest the mouse on a tile for the full explanation. You can also drop a beat anywhere on the
screen to sing on it.

* **What the next song starts with** (style, key, tempo, and a name, words or description if you add them) is the line at the top right.
  Click it to change any of it, or ignore it.
* **Without FL Studio or Ardour,** the tiles that need one are dimmed. Clicking one offers to set it up, or to use Quick Vocal.
* **Just looking?** If you open a tile that makes a guided song and go back without adding anything, Booth doesn't keep the empty song.

![Start screen](../docs/screenshots/windows-start.png)

## Quick Vocal

One screen, top to bottom:

1. **Your beat.** Drop in an MP3, WAV or M4A. Booth hears the tempo, which the echoes follow, and the key when it is clear.
2. **Sing.** Recording starts with the beat. Every take is kept; **Timing** moves one that sits early or late.
3. **Your vocal sound.** Six sounds by kind of song, with Clarity, Warmth, Smoothness, Echo and Space. **Clean up room noise** learns the
   noise from the pauses in your take, so leave a second or two of silence.
4. **Mix check.** *With sound* and *As sung* compare at the same loudness. *Phone*, *Earbuds* and *Car* are typical curves, not
   measurements of one model, and only change what you hear, never a file.
5. **Save your song.** A WAV or MP3 at streaming loudness (about -14 LUFS, peaks at -1 dB), or a ZIP with the beat, your vocal and the
   untouched take. MP3 uses the encoder in Windows, which "N" editions leave out until you add Microsoft's Media Feature Pack.

**Open in FL Studio** writes a new project with the beat and your vocal, and **Open in Booth's studio** makes a studio song from it.
The quick song stays as it is. Nothing here uses the internet or an AI.

![Quick Vocal](../docs/screenshots/windows-quick.png)

## Tune a vocal

For a vocal recorded anywhere. Drop in an MP3, WAV or M4A of one voice, up to 15 minutes, and Booth finds the notes and the key.
It all runs on this PC, with no music program, plugin or AI.

![Tune a vocal](../docs/screenshots/windows-tune.png)

*The voice is a clip from [VocalSet](https://zenodo.org/records/1193957) (CC BY 4.0).*

1. **See it and fix it.** Orange is what you sang, lilac is the tuned voice, and every block is a note. Drag a note, or use the arrow keys,
   to move it, or leave one exactly as sung.
2. **How it should sound.** *Natural*, *Modern pop* or *Robot*, then **Speed**, **Strength** and **Keep vibrato** by hand. Booth can turn
   down steady room noise too.
3. **The key.** Booth guesses it; set it if you know it. 12 scales, five of them for South Asian music (Kafi, Khamaj, Bhairavi, Kalyan,
   Bhairav), or your own set of notes, and what A is tuned to.
4. **Extras.** Doubles and harmonies from your own voice, and Quick Vocal's six sounds.
5. **Listen** switches between *As sung* and *Tuned* while it plays. **Save WAV** (24-bit) or **MP3**, or **Build a song around it**.

Files go in `Tuned vocals\<name>\` beside your songs. The recording you dropped in is never changed.

**How close it gets.** Measured on 62 clips by four male singers from VocalSet, with Praat as the judge:

| | As sung | Natural | Modern pop | Robot |
|---|---|---|---|---|
| Held notes, average distance from the note Booth aimed for | 26 to 27 cents | 5.7 | 3.6 | 1.4 |

(100 cents is a semitone. The worst clip, with a wide vibrato, stayed about 23 cents off.) MP3 at 96 kbps and steady noise made
almost no difference to the notes Booth heard in the three vocals tried. A strong room echo gave 2 to 8% wrong notes.

**Limits**

- One voice at a time. In a finished song, a third or more of the notes come out wrong. Booth warns when it hears a busy mix, but
  a voice over one clean, held chord can slip past the warning.
- The key is a guess, and was right for 31 of 37 test clips (the weights were chosen on the same clips). With the wrong key, right notes get moved.
- This part works on a recording. To sing with tuning on, see [Live on the mic](#live-on-the-mic). You can move a whole note, but not redraw the pitch inside it or change its timing.
- Not yet judged by ear, tried on women's voices, or compared with a studio plugin. MP3 and M4A files, playback and dropping files in
  haven't been tried on a real PC.

The code is `VocalTake` and `VoiceTuner.Free` in `Booth.Core/Audio`, with tests in `TuneVocalTests.cs`.

## Live on the mic

In **Tune a vocal**, switch to **Live on the mic** at the top right. Put headphones on, press **Start**, and hear yourself through another voice
while you sing. It all runs on this PC.

![Live on the mic](../docs/screenshots/windows-live.png)

- **Voices:** My own voice, Deeper, Brighter, Airy, Raspy, Low voice, High voice and Robot. They change the size of the throat, the breath and
  the roughness, or the octave, so you always stay in the song's key.
- **Styles:** Glossy pop, Moody melodic rap, Dreamy R&B and Arena rock add tuning, doubles or a harmony, echo and room.
- **How much**, **Tuning** and **Echo and room** can be moved while you sing. Set the song's key when tuning is on.
- **Record** (R) keeps two files in `Tuned vocals\Live takes\`: what you heard, and what you sang. **Tune this take** opens the second one in the tuner.

Every sound is made from the singer's own voice with a few numbers (`LiveSound.cs`). None copies a real singer, and there is no way to
load somebody else's voice.

**The delay.** The screen shows how late you hear yourself, worked out from Windows' own clocks. Rest the mouse on it for the parts.

| | |
|---|---|
| Changing the voice | about one vibration: 2 to 4 ms on average in the test clips, 6.5 ms at most. *My own voice* without tuning adds none |
| Noticing a new note | 20 to 50 ms, but only the tuning waits for it, not the sound |
| Windows and the sound card | depends on the PC. Booth asks for the shortest lumps the driver allows, without its extra effects |

Singers are picky: in [an AES study](https://cdn.abicart.com/shop/ws42/76342/art85/220769785-35ade3-AES_Latency.pdf), the strictest estimates for a singer
with in-ear monitors were 1 ms for "good" and 6.5 ms for "fair", which no ordinary PC reaches. Expect an audio interface with the headphones plugged into it to do best, and Bluetooth headphones to be too late to sing with.
To measure a PC without singing: `dotnet run -c Release --project tools/Booth.LiveProbe` (opens the mic for ten seconds, plays and keeps nothing).

**Limits**

- One voice at a time, through headphones. Through speakers the mic hears itself and howls.
- Checked with recordings of male singers and one pitched up to a woman's range, by measuring the result. Not yet judged by ear.
- The octave voices sound the least natural, most of all far from your own range.
- It plays no beat of its own. Play one in another program and Windows mixes the two.

The code is in `Booth.Core/Live` (`LivePitch` hears the note, `LiveGrains` moves the voice, `LiveQueue` joins the mic's clock to the headphones'), with
`LiveMonitor` and `LowLatency` in the app. Tests: `LiveVoiceTests.cs`.

## Extract a vocal

For a finished song. Drop in an MP3, WAV or M4A, up to 15 minutes, and Booth gives you the singing on its own (an acapella) and the
music without it.

![Extract a vocal](../docs/screenshots/windows-extract.png)

*The voice is a clip from [VocalSet](https://zenodo.org/records/1193957) (CC BY 4.0) over Booth's own band.*

1. **The first time, one download.** Booth asks before it fetches the voice model (464 MB). After that it works offline, and no song
   ever leaves the PC.
2. **Wait a little.** Booth uses the graphics card if it gives the same answer as the processor and is faster. It tries both once, the
   first time. On the processor alone a song takes about three times
   its own length on 4 cores: 10 to 15 minutes for a 4-minute song. It needs about 4 GB of free memory. You can leave the screen
   meanwhile, and Booth carries on.
3. **Compare.** Switch between *Vocal*, *Music* and *Whole song* at the same spot, or click the wave to listen from there.
4. **Save acapella** (24-bit WAV), **Save MP3**, or **Save the music**. **Tune it** opens it in [Tune a vocal](#tune-a-vocal), and
   **Build a song around it** starts a new song with it.

Files go in `Acapellas\<name>\` beside your songs, at the level and the time they have in the song, so the vocal and the music line up
with it. The result is kept: the same song opens at once the next time.

**How clean it gets.** Measured on 20 seconds each of six songs from the MUSDB18-HQ test set, where the real vocal is known:

| | Whole song | Booth's acapella |
|---|---|---|
| Vocal against everything that isn't it (SDR, middle of six songs) | -6 dB | 16 dB |
| Hardest song (a quiet voice under a big arrangement) | -9 dB | 9 dB |
| What's left of the music while nobody sings, against the singing (worst of the five songs with pauses) | | -71 dB, not audible |

**Limits**

- Echo and reverb on the voice come along with it, and so do backing singers: Booth can't tell one singer from another.
- While someone sings, a loud, dense arrangement can leave a faint shimmer or dull the voice a little. Instruments that sound like a
  voice, such as a solo violin or a veena, can slip into the vocal.
- Not yet judged by ear, or tried on a real graphics card.

The model is Mel-Band RoFormer by Kimberley Jensen ([MIT](https://huggingface.co/KimberleyJSN/melbandroformer)), run with ONNX Runtime
and DirectML. What it was trained on isn't fully documented. The code is in `Booth.Core/Acapella`, with tests in `AcapellaTests.cs`. To try it from the command line:
`dotnet run -c Release --project tools/Booth.AcapellaProbe -- <out folder> <song>`.

## Compose a song first

For a singer who wants the music before the vocal and has never used a DAW. Pick **Compose a song first** on the start
screen. One screen, top to bottom, and every change plays on
Booth's own band straight away, with no music program:

1. **A starting point.** 20 templates in the style picker's five groups (rainy night lo-fi, late-night R&B, big piano
   ballad, radio pop, desi pop with a tabla, evening ghazal, wedding bhangra, stadium rock, summer Afrobeats, club house, dark trap...), each a
   style, key, tempo, song shape and the producer's choices. Or keep what you have and change only the style.
2. **Shape and length.** Six song shapes (radio single, short and sweet, hook first, story song, long verses, club
   mix) and a length from one to seven minutes. Booth grows or shortens the verses and choruses to fit and adds a
   chorus when it needs one. Every section has its own play button and shows its chords.
3. **Key, tempo and band.** Any key, the tempo, the style's grooves and kits, three chord sets, and producer's
   touches: lift the chorus, strings, calm held chords, drums waiting in the intro, a drop before the chorus, and how
   the song ends.
4. **A tune to sing.** Booth writes a guide tune over the chords in a low, middle or high voice: chord notes on the
   strong beats, a breath every two bars in the verses, a higher chorus with the same hook every time. *Try another
   tune* writes a new one. It is a starting point to hum along to and change; it isn't in the beat you sing over.
5. **Mix and polish.** A level and a mute for drums, bass, keys, strings and the guide tune, and Booth's three
   mastering styles. Change anything while it plays and Booth carries on from the same bar with the change in.
6. **When it sounds right.** *Sing on it now* makes the instrumental the beat in [Quick Vocal](#quick-vocal), at the
   composed tempo. *Take it to the studio* makes an ordinary Booth song with the band already built in FL Studio or
   Ardour, so the real instruments play the same parts (it keeps `composition.json` and `Guide tune.mid` in the song's
   folder). *Export for a producer* writes one ZIP to `Booth\Producer packs`:

   | | |
   |---|---|
   | `Instrumental (mastered).wav`, `With guide tune (mastered).wav` | 44.1 kHz, 24-bit |
   | `Stems/` | one WAV per part at its mix level, all from 0:00, adding up to the mix |
   | `MIDI/All parts.mid`, `MIDI/<part>.mid` | type 1, tempo, key and a marker per section; General MIDI drums on channel 10 |
   | `Song sheet.txt` | key, tempo and chords per bar, in the form *From a song sheet* reads back |
   | `Read me first.txt` | key, tempo, length, every section with its bars, start time and chords |

Compositions save as you go (in `Booth\_Compositions`, which the song list skips), and the newest one opens next time.
The sounds are a sketch: a small synth in `Booth.Core/Composer/SketchSynth.cs`. The arrangement itself is Booth's usual
arranger (`Theory.cs`), so what the studio and the MIDI play is the same song.

## Score a story or game

Start screen > **Score a story or game**. Drop in the writing a soundtrack is for, and Booth reads it, scores it and hands
over the whole score as a production kit. It reads on this PC with no AI, and plays on Booth's own band, so it needs no
music program.

**What it reads.** Screenplays (Fountain, Final Draft `.fdx`, PDF, Word), books (EPUB, PDF, Word, text, Markdown),
stories, game design documents, and level lists as Excel (`.xlsx`), CSV or JSON. Text can also be pasted. Booth splits
the writing at its scene headings (`INT. KITCHEN - NIGHT`), chapters, or levels (`Level 2: Ice Caves`, a row per level
in a sheet, an object per level in JSON), and cuts writing with no headings into even parts. In a sheet or a level file,
columns or keys called *mood*, *tempo*/*BPM*, *length*/*duration* and *style*/*genre* are followed as they are.

**How it reads the feelings.** Each part gets one of twelve moods (calm, wonder, joyful, playful, romantic, sad,
mystery, tense, action, dark, epic, triumphant) from the words in it, with *not* and *never* taking a word back, plus how
intense it is (how strongly the words lean, how fast the sentences run) and where it happens (night, city, sea, desert,
space, castle, village...). The main characters are the names in capitals above their lines in a script, or the names
that come up most across a book or game. A story set in Pakistan or India (Lahore, haveli, mehndi, chai...) is noticed.
The screen shows what Booth read, and every cue says why it sounds the way it does.

**How it scores.** The choices a composer would make, written down as rules (`Booth.Core/Score/`):

- **Themes.** A two-bar motif for the story and one for each of up to three main characters, the same every time for the
  same name. The main title and credits play the story's theme. A scene led by a character plays their theme, and the
  main theme answers it in the big moments.
- **Keys.** D minor for a dark story, D major for a bright one. Each cue takes the home key or its relative major or
  minor for its mood, and the big moments in the last third go up a step.
- **Sound.** Each mood has a recipe per palette: *Cinematic* (piano, strings, big drums), *South Asian* (ghazal, Sufi
  rock, bhangra, desi pop), *Electronic*, *Live band* or *Lo-fi and chill*. *Let Booth pick* is cinematic, or South
  Asian when the story is set there. Intensity pushes the tempo, fills and mastering; sad and calm scenes lose the drums.
- **Shapes.** A scene gets a *cue* (opens soft, states the theme, rises, resolves) or an *underscore* (low and steady
  under dialogue, the theme only hinted at). A film gets a main title and end credits; a book a prologue and epilogue,
  with a track per chapter.
- **Games.** A main menu loop, a seamless loop for every level in an *explore* and an *intense* layer that share tempo,
  key, chords and length (so the game fades between them on any bar), and *Victory* and *Game Over* stings. A boss
  level is played harder.
- **Grouping.** Up to 24 cues. Short scenes in a row with the same feeling share a cue, and then the shortest
  neighbours are joined.

Every cue can be heard on its own, given another mood if it's wrong for the scene (a level's two layers stay in step),
or opened in the composer to change anything and take it to FL Studio or Ardour.

**The kit.** *Export the soundtrack kit* writes one ZIP to `Booth\Soundtrack kits`:

| | |
|---|---|
| `Score/` (film, book) or `Loops/` (game) | every cue mastered, 24-bit, at 48 kHz for film and games and 44.1 kHz for a book. Loops end exactly on their last bar with the ringing folded back into their start, and carry loop points in a `smpl` chunk (FMOD, Wwise and samplers read them) |
| `Stems and MIDI/<cue>/` | a stem per part that adds up to the mix, MIDI for every part and all parts (the theme voiced for flute, violin, clarinet, cello, horn or glockenspiel by mood), a song sheet, and the cue's `Composition.json` |
| `Themes/Themes.mid` | every theme on its own track, in the home key |
| `Cue sheet.csv` | a row per cue for Excel: number, title, the scene it plays under, mood, intensity, key, tempo, bars, length, loop points, theme, style, loudness (LUFS), file and why |
| `Read me first.txt` | the music brief: themes and where they play, every cue, and how to put the score in an edit, an audiobook or a game engine |
| `Score.json` | the whole score, to open in Booth again |

Scores save as you go in `Booth\_Soundtracks`, and *Your scores* opens them again.

The audio plays on the composer's sketch instruments. For a final mix, put real instruments or sample libraries on the
MIDI and stems, or open cues in the composer and take them to the studio. Booth writes every note itself from the
text; no recordings of other music are used. Tests: `SoundtrackTests.cs`. It hasn't been tried on long real scripts or
books yet, so expect the mood words to need tuning.

## First run

The first time Booth opens on a PC, a setup assistant goes through what a new singer needs: FL Studio (found by itself,
or pick `FL64.exe`), the microphone with a live level, a test sound for the headphones, and where Ask Booth's AI runs
(a model that suits the PC, your own cloud key, or later). Any page can be passed, and closing Booth halfway carries on
at the same page. Singers who already use Booth don't get it after an update; **Settings › Run setup again** opens it.

![Setup assistant: mic and headphones](../docs/screenshots/windows-setup.png)

## Switching mics

The mic button at the top of every screen where Booth listens (Record, the sound check, the guided take, Jam) shows
which mic it hears and switches it: the list has a live level, picks up mics plugged in since, and the choice is kept
for next time. It's locked during a take or a jam.

A mic that is turned off in Windows is missing from every app's list; Booth names it there and opens the Windows page
to turn it on. Booth also says so when nothing at all comes in from the mic, in the list and during a take or a jam. That
is usual for virtual mics (Voicemeeter, VB-Cable) while their app isn't running, so Booth starts with a real mic if it can.

![The mic list on the Record screen](../docs/screenshots/windows-mic.png)

## Walkthroughs

The first time you use a feature, Booth plays a short animated walkthrough of it: two or three moving pictures with a
line or two each. **Skip** (or Esc) closes it and Booth carries on with what you clicked. Each one plays once.
*Turn off all walkthroughs* stops them; **Settings → Walkthroughs** turns them back on and lets you watch any of them again.
With Windows' animation effects turned off, the pictures are still and wait for you. They never open while you record.

![A walkthrough](../docs/screenshots/windows-walkthrough.gif)

To add one for a new feature, add it to `Booth.Core/Tours/TourCatalog.cs` and name the button command or the view that
opens the feature; the feature's own code doesn't change. `TourStage.cs` draws the pictures. What's been seen is in
`%APPDATA%\Booth\tours.json`.

## What Booth remembers

Booth learns how you work from the songs you've already made, so a new one starts closer to where you usually end up.
It counts what your songs have in common; no AI is involved. A habit needs at least two songs that agree, and newer
and finished songs count more.

* **New song:** genre, tempo, key, strings, drums, vocal sound, tuning and way of starting are filled in, and the way you usually start is
  marked **Usual**. Click the line at the top right to change any of them, or press **Start fresh this time**.
* **Recommendations:** the guided steps suggest what you kept before, marked **Your usual**, and **Do N steps my usual
  way** does them in one go and stops before mastering. *Three ideas for my vocal* fills in your usual mood, ambience
  and style, and ranks the closest idea by your habits as well as your voice. The third idea ignores them, so it can
  still surprise you. *Fit to my voice* can start from the notes heard in your past takes.
* **What Booth remembers** (from the start screen) lists every habit and the songs it came from, with a switch for each.
  To leave out one song, right-click it in your list. **Forget everything** starts over.

**Where it's kept:** the habits are worked out from your songs folder each time. `%APPDATA%\Booth\memory.json` holds only
your switches, the songs to leave out, and measurements of your voice (range, tone, how steady). No audio, no lyrics.

**Ask Booth:** a local model gets a short line about your habits. A cloud AI gets none of it unless you tick the box on
that page, and even then only the music habits, never how your voice sounds.

## Three ideas for my vocal

Start screen > **Three ideas for my vocal** (or **Three ideas** in the studio, for a song that already has a take).
Bring a vocal or sing one, and Booth makes three different productions of it to compare:

- **Closest match**: everything you picked, fitted to how you sing.
- **Different feel**: the same genre, with the band playing it another way.
- **Surprise**: may leave your genre, unless you lock it.

Booth first listens for tempo, key, range, lines, how many notes you sing, held notes, how much you swell, the tone of
your voice, room noise, whether there is a steady beat, and which tune comes back (the chorus). You can correct the
tempo and key, check them against a click, or say you sang without a beat (held chords, no drums). Then pick any of
mood, type, ambience, style and genre. Anything left on **Let Booth decide** follows your voice, and a locked choice
holds for all three.

The genres are lo-fi, acoustic, R&B, pop ballad, Afrobeats, jazz (swung hats, walking bass), funk (sixteenths, ghost
notes), rock (driving eighths), house (four on the floor), pop (three long pushes a bar), hip-hop (boom bap), trap (hat
rolls, long 808), reggaeton (dembow), desi pop (dholak over a pop
beat), ghazal (keherwa on tabla, harmonium), bhangra (swung dhol chaal, tumbi), qawwali (dholak, claps, harmonium) and sufi
rock (rock drums and dholak). The start screen, the guided steps and the jam offer the same 18; naming one in
the vibe box or in a song sheet picks it. Ardour has no rock or funk kit, so it plays those on the tight kit.

A style's tempo, drums, kits and neighbours are one entry in `Music/Styles.cs`. Its notes are in `Arranger`, its chords in
`Progressions`, and its FL Studio sounds in `FlKit` and `FlSounds.cs`. Lo-fi, acoustic, R&B, pop ballad and Afrobeats share
one set of chords; every other style has its own. Trap is written at about 140 BPM, and at half that count Booth plays two
bars of it in one, so 70 BPM sounds the same.

FL Studio's templates have no South Asian instruments, so Booth calculates its own (`Audio/BoothSounds.cs`): tabla, dholak,
dhol, harmonium and tumbi. No recordings are used, so there is no license to follow. FL Studio plays them from WAV files in
the song's `Booth sounds` folder, on Sampler channels; the jam plays the same sounds. Hand-drum strokes are written on MIDI
notes 60, 61, 62 and 64, and the Tabla, Dholak and Dhol kits can play any drum pattern. The tabla is tuned to the song's key.
On Ardour these parts fall back to the drum kit and Ardour's instruments.

Pop, hip-hop, trap and reggaeton were rendered on FL Studio 2024 on 2026-12-26: every part plays. Nobody has judged them by
ear yet. The five South Asian styles have not been rendered on a real FL Studio yet.

The same 20 or so seconds of each idea are rendered and matched in loudness, and switching between them (or pressing
1, 2, 3) keeps your place. **Use this one** makes it your song as a new version, rendered in full. Until then nothing in
the song changes. **More like this** gives three close variations, and **Three new ideas** never repeats one you heard
(until there are none left).

It runs on fixed rules on this PC: no AI provider, no tokens, and the same vocal with the same choices gives the same ideas.
With FL Studio the three clips are written as three projects in one folder and rendered in one launch
(`FL64 /R /Ewav /F"folder"`), holding only the instruments they play. A clip that doesn't come out of that is rendered on
its own.

The sounds to choose from are listed in `FlSounds.cs`; ones your FL Studio doesn't have are left out. How loud they are
against each other is a first guess until you measure it on your PC (close FL Studio first):

```powershell
dotnet run --project tools\Booth.FlProbe -- sounds C:\temp\booth-sounds --save
dotnet run --project tools\Booth.FlProbe -- ideas C:\temp\booth-ideas "C:\path\to\a vocal.wav"
```

`sounds` measures every sound and writes `%APPDATA%\Booth\fl-levels.json`, which Booth uses from then on. `ideas` makes
three ideas for each vocal you give it (or for a made-up one), says what it heard, and times one launch against three.
Close FL Studio first; `sounds` takes up to ten minutes, because it measures again until every sound is about as loud as the keys. Sounds that turn out silent are left out of the ideas.
`-- e2e C:\temp\booth-e2e Pop HipHop Trap Reggaeton` renders a short song in each of those genres and measures every part alone.
First run on a real FL Studio on 2026-12-22: the ideas render, and after the fixes that run
led to, three take about 30 seconds. Nobody has judged the ideas by ear yet.

## Break down a track

Start screen > **Break down a track**. Drop in a finished song (WAV, MP3 or M4A) and Booth listens to it the way a DJ
would, on this PC and without any AI:

![Break down a track](../docs/screenshots/windows-breakdown.png)

*Shown with a made-up test track.*

- **What Booth heard:** tempo, the bar grid, the key with its Camelot code (8A is A minor), length in bars, the style it
  sounds closest to and why, and the groove (kick on every beat, half-time backbeat, eighth or sixteenth hats, swing).
- **The parts:** intro, verse, build-up, chorus or drop, breakdown, bridge and outro, found on four-bar phrases, as wide as
  they are long and as tall as they are loud. Parts that sound alike share a letter. Click one to hear it.
- **DJ notes:** where the first big moment lands and after what, where it strips back, where to mix in and out, which keys
  it mixes with, where the weight of the track is and how often the chords move.
- **Layers:** how much the drums, the bass and everything else carry, and **Split into drums, bass and music**: three
  WAVs (harmonic/percussive separation plus a low-end split) to solo, loop and learn from. They are rough splits, not
  studio stems, and the voice stays in the music layer.

**Make your own instrumental** writes a new song with no vocals, played by Booth's band through FL Studio or Ardour:

- **Close to its vibe:** the same tempo, key, parts, energy and groove, in the style it sounds like.
- **Same shape, new style:** the same tempo, key and parts, in a style next door.
- **Flip it:** half or double time and the other side of the key (A minor becomes C major), the way a DJ flips a record.

Pick a style yourself or let Booth choose, and keep the track's length or go shorter (up to the first big part). The screen
lists what came from the track and what is Booth's own before you press **Write my instrumental**.

It is for inspiration, not copying. The new song takes the track's measurements only. The chords come from Booth's own
progressions for the style, every note from Booth's arranger, and no audio, melody or sample of the track goes into it:
the track isn't a backing file, and the song keeps only the numbers it was made from (`Booth/inspiration.json`). The song
is an ordinary studio song, so you can change it, sing on it, master it and export it like any other.

Breakdowns are kept beside your songs in `Track breakdowns\<track>\`: the profile (`breakdown.json`), the track as Booth
read it, and the layers once split. The code is in `Booth.Core/Breakdown/`, with tests on two made-up tracks
(`BreakdownTests.cs`). It hasn't been tried on real songs yet: expect the part labels to need tuning.

## Fit to my voice

On the Record screen and in the sound check. Booth finds the notes that sit too high or low for you and suggests a better
key, before you spend takes on the wrong one.

1. **Your range**: one slow slide from your lowest easy note to your highest. Booth remembers it for every song, and you can
   nudge either end by a semitone.
2. **The tune**: sing the part with the highest or lowest notes over the band. Booth can't know the tune before it hears it,
   because a song here starts as chords. If you already have a take, Booth reads the notes from that instead.
3. **Your key**: the notes that are out of reach, the key that suits you best, and a chart to try other keys on.

**Use** moves the band as it stands: same parts, chord changes, sounds and levels, rendered once in the new key. Takes are kept
and remember the key they were sung in, so Booth won't mix an old take with a band in another key. Going back to an older
version brings its take back too. Once Booth knows your range, it also tells you when a new take strained past it.

It runs on fixed rules on this PC: no AI and no tokens. The range and try-out recordings are deleted once measured. Songs
that start from your own vocal don't need it (they're already in the key you sang), and Booth can't change the key of a backing
track. The code is `SungNotes`, `KeyFitter` and `Producer.Key.cs` in `Booth.Core`.

![Fit to my voice](../docs/screenshots/windows-fit.png)

## Help me write: words for a hummed tune

"Help me write" is next to the lyrics on Record and in the first guided step.

1. **Your tune.** Pick the part, hum it on "da da da" with a breath between lines, or use the take you have. `HumReader`
   finds the lines, the syllables in each and the held notes from the sound alone, on this PC. If the band is ready it plays
   along from one bar before the part. Closed-mouth humming ("mmm") hides repeated notes, so its counts can be low; − and +
   correct a line.
2. **What it's about.** A few words, and English, Urdu or Hindi (Roman letters).
3. **Your words.** The AI from Settings (this computer or cloud) writes three ideas. It gets the number of syllables per
   line, the held ones, your description, the mood and the song's other lyrics, never the recording. Booth counts every line
   itself (`Syllables`) and sends lines that are off by more than one back to be reworded. Edit any word, ask for another
   wording of one line, or type everything yourself without AI: the count follows.

"Put in my lyrics" writes them under the part's heading, and asks before replacing words. In a song made from a song sheet
the lines shown while recording change too. Cloud use counts in the monthly budget like Ask Booth.

![Help me write](../docs/screenshots/windows-lyrics.png)

(The words in this picture are sample text, not a real model's answer.)

## Your lyrics: a list of their own

The first screen has two lists, **Songs** and **Lyrics**. Lyrics are saved apart from songs, so the same words can be sung
in as many songs and takes as you like.

- **Write or bring in.** "Write lyrics" opens a page that saves as you type. "Add the words of … songs" copies in what your
  songs already have; songs with the same words share one entry. In a song, "Save to my lyrics" does it for that one.
- **Use them.** Pick lyrics in the new song form, press "Start a song with these" in the lyrics page, or "My lyrics…" under
  a song's words (Record and the first guided step).
- **Editing.** Every song has its own copy, so changing or deleting saved lyrics never changes a song. The lyrics page lists
  the songs that use them, and "Use these words" updates one. In the song, "Update saved" and "Use saved" go either way.
  Booth asks before it replaces words that are kept nowhere else.
- **Takes** remember the words they were sung to: a take sung to different words says so, and its tooltip shows them.

Each entry is a JSON file in `Music\Booth\.lyrics` (`Booth.Core/Model/LyricBook.cs`); fields from a newer Booth are kept.

![Your lyrics](../docs/screenshots/windows-my-lyrics.png)

## Vocal booth sheet: words that move with the beat

"Booth sheet" is next to the lyrics on Record and in the first guided step.

1. **Your lyrics.** Type them, paste them, open a text file or pick saved ones. A finished booth sheet can be pasted too.
2. **The marks.** The AI from Settings adds breaths (`/` quick, `//` full), held notes (`[—]`), loud words (CAPITALS), soft
   words (*italics*) and a cue per part. It gets the lyrics, the song's name, tempo, key and style, never a recording. Booth
   compares every line word by word (`SheetWriter`), asks once more when words changed, and else marks the line itself.
   "Quick marks, no AI" uses only Booth's rules. Tone, hold, breath and cues can be changed per line.
3. **The booth.** Full screen. The line to sing is big and lights up word by word, with beat dots, a count-in and a map of
   the song. Keys: R record, Space play, Esc back, + and − text size.
4. **The take log.** Booth fills in which take covered which part. After a take, mark lines good or redo in the booth. "Save
   as Markdown" writes header, legend, cue sheet and log into the song's folder.

**Timing.** `SheetTimeline` puts the parts on the song's bars and shares the bars out over the lines by syllables, breaths and
held notes. That is an estimate. "Tap the lines" plays the song once and takes each line's start from the space bar; a tempo
change moves the taps along. The screen follows the sound as it is heard (`HeardClock`), not where Booth reads the file. A
song sung raw has no band or backing track to move with, so there the sheet can be made but not played.

A vocal sheet pasted under "From a song sheet" starts a song with the same parts, with a click and guide chords.

![The booth](../docs/screenshots/windows-booth-screen.png)

![The sheet](../docs/screenshots/windows-booth-sheet.png)

(Sample lyrics, marked by Booth's own rules.)

## Tuning and harmonies

**Vocal sound** in the studio has a Tuning slider and harmonies made from your own take. Everything runs on this PC;
no AI and no plugins.

- **Tuning** goes from Off through Natural to Tight. Booth finds each note you sang and moves it towards the note of
  the song's key (or of the chord playing) that you were nearest to. Natural keeps vibrato and slides; Tight flattens
  them for the hard-tuned sound. A note held squarely between the scale's notes is taken as meant and left there, and
  a take sung evenly flat or sharp is allowed for.
- **Harmonies**: *Double me* (two more of you on the same notes), *Above*, *Below*, or both, in the choruses or the
  whole song. Held notes land on the song's chord tones and follow the chords, so new chords make new harmonies.
- They are part of a version: go back to an older one and its tuning comes back too. Your recorded take is never changed.
- They need one voice at a time. A take with the band bleeding into the microphone, or two people singing, won't tune well.
- The harmonies are mixed into the vocal clip, not a separate channel in FL Studio.

The code is `PitchTrack` (finds the pitch), `VoiceShifter` (moves it, keeping the vowels) and `VoiceTuner` (picks the
notes) in `Booth.Core/Audio`.

## Ask Booth with any AI provider

**On this computer (free, private).** Settings finds Ollama, LM Studio, llama.cpp and model files already on the PC,
recommends a model that suits its memory and graphics card, and downloads, starts and tests it for you. In this mode no
ask leaves the PC.

**In the cloud.** Pick the provider in **Settings** (gear at the bottom of the song list), paste its API key and choose a model
(**Load models** lists what your key can use). Keys are stored per provider, encrypted with Windows DPAPI, and are
only sent to that provider. Booth also reads the usual environment variables (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`,
`GEMINI_API_KEY`, `OPENROUTER_API_KEY`, ...).

| Provider | How Booth talks to it | Default model |
|---|---|---|
| Anthropic Claude | Anthropic SDK, with automatic fallback if a request is declined | `claude-opus-5-5` |
| OpenAI | Chat Completions with tool calling | `gpt-6.3-astra` |
| Google Gemini | Gemini's OpenAI-compatible endpoint | `gemini-3.8-flash` |
| OpenRouter, Groq, Mistral, DeepSeek, xAI | their OpenAI-compatible endpoints | pick one |
| Ollama | `http://localhost:11434/v1`, no key | pick one |
| Custom | any OpenAI-compatible base URL | pick one |

The model must support tool (function) calling, because Ask Booth changes the song through Booth's tools.
Claude is what Booth is built and tested with; other strong tool-calling models work too, small local models less
reliably.

## Song names

Same as the Mac: leave the name empty and Booth names the song from the vocal file you bring in
(`dil_e_nadaan-vocal_take3_FINAL.m4a` → **Dil e Nadaan**), the backing track (**Midnight Rain (my version)**), the
vibe, the key it hears, the sheet or the jam. Click the name at the top of any song screen, or right-click a song in
**Your songs** → **Rename…**, to rename it any time. Only the name changes: the song folder and the FL Studio
project keep theirs. The rules live in `Booth.Core/Model/SongNamer.cs` (port of `SongNamer.swift`; the tests check
the same names on both).

## How Booth drives FL Studio

FL Studio's Python API only runs inside FL as MIDI-controller or piano-roll scripts. It can't add instruments,
import audio, place playlist clips or render, and the community FL Studio MCP servers inherit those limits. So Booth
goes around the open app:

1. **Booth writes the `.flp` itself.** It starts from one of FL Studio's own templates for the genre
   (Chillout for lo-fi, HipHop-Trap for R&B, ...), clears it, and writes one pattern per part (keys, bass, drums,
   pad) plus playlist clips across the whole song. Instruments come from the template's own channels; when a template
   lacks one, Booth copies that channel (plugin and settings) from another stock template. Drum kits come from an FPC
   (General MIDI notes) or from single-hit Samplers.
2. **Booth records and shapes your vocal.** It records the mic itself, runs its vocal chain (tone EQ, compressor,
   tempo-synced echo, reverb: the same four macros as the Mac app) and puts the result in the project as a Sampler
   channel on playlist track 1.
3. **FL Studio renders it headless:** `FL64.exe /R /Ewav song.flp`. Booth plays the result as the version preview,
   and *Master & export* masters the render in Booth (glue compression, tone, peaks at -1 dB).
4. **Open in FL Studio** opens the same project with every channel, pattern and clip editable.

The project writer is a C# port of the format work in
[Project5pi MIDI for Claude](https://github.com/ProjectFlowmar/project5pi-midi-for-claude) (MIT), which documents the
`.flp` event layout up to FL Studio 2026.

### Play live from an open FL Studio

Optional. Without it, Play in Booth always plays Booth's own render. With it, when the song is open in FL Studio,
the studio's Play, Stop, seek, skip and part loop drive FL Studio in Song mode, so you hear the project as it is in FL,
including edits you just made there. The playhead follows FL.

Set up once:

1. Install [loopMIDI](https://www.tobias-erichsen.de/software/loopmidi.html) and add two ports named exactly
   `Booth` and `Booth Reply`. Turn on loopMIDI's Autostart: the ports must exist before FL Studio starts.
2. Copy the folder `windows\scripts\fl-studio\BoothTransport` into
   `Documents\Image-Line\FL Studio\Settings\Hardware\` and restart FL Studio.
3. In FL Studio, **Options > MIDI Settings**: under Input pick `Booth`, enable it, set Controller type to
   **Booth Transport (user)** and give it a port number no other device uses. Under Output pick `Booth Reply` and give
   it the **same** port number. Don't enable `Booth Reply` as an input or `Booth` as an output.

Booth plays its own render instead (and says why) when FL has another project open, when the script doesn't answer, or
when Booth changed the song after FL opened it. This only controls playback: Booth still can't change a project that is
open in FL, and FL must still be closed while Booth renders. Booth's volume slider doesn't change FL's volume, and
comparing versions always plays Booth's renders.

Booth writes the whole project again whenever you change the song in Booth, so edits you saved in FL are replaced. To
keep them, save the project under another name in FL.

Turn it off or rename the ports with `FlLivePlay`, `FlMidiPort` and `FlMidiReplyPort` in `settings.json`.

### What works with FL Studio, and what doesn't

| | FL Studio | Ardour (Mac app) |
|---|---|---|
| Build the band (keys, bass, drums, strings) from FL's stock instruments | yes | yes |
| One-tap changes, versions, compare and go back | yes (each version is a saved `.flp` + preview) | yes |
| Your vocal in the song | yes, recorded by Booth, placed as a Sampler clip | yes |
| Vocal sound (tone, smooth, echo, space) | yes, processed in Booth before FL | ACE plugins in Ardour |
| Tuning and harmonies in your own voice | yes, made in Booth before FL | not yet |
| Lane levels and mutes | yes (levels move note velocity relative to the template's mix) | faders |
| Drum kits | from FL templates' FPC or samplers | Booth Drums |
| Render and master | yes, FL renders; Booth masters | yes |
| Load a specific third-party plugin by name | no (FL can't load plugins from outside) | yes |
| Move FL's mixer faders or add mixer effects | no, not from a project file yet | yes |
| Play, stop and seek inside the open DAW | optional, see [Play live from an open FL Studio](#play-live-from-an-open-fl-studio) | yes |
| Record inside the DAW | no, Booth records; FL must be **closed** while Booth renders | yes |
| Ask Booth | Booth's own tools; local models, Claude, OpenAI, Gemini and more | Booth's tools plus Ardour's MCP tools; local models or Claude |
| Guided flow previews | clean-up, sound and tempo instant; chords, band, mix and master render only the preview's bars in FL, and a preview you've heard before plays at once. The whole song renders once, when you finish | rendered by Ardour |
| Redo any guided step | yes: click a step in the checklist (or **Redo a step** in the studio) | not yet |
| Delete a song | yes, after you confirm (right-click or the bin icon in Your songs) | not yet |
| Fit the song to your range (**Fit to my voice**) | yes, before you record or after a take | not yet |

Pin your own instruments in `%APPDATA%\Booth\fl-kit.json`, e.g.
`{ "base": "My Template", "keys": "My Template/Rhodes", "drums": "Trap" }`.

### Checking against a real FL Studio

`tools\Booth.FlProbe` runs Booth's FL engine against the FL Studio on this PC (close FL Studio first):

```powershell
dotnet run --project tools\Booth.FlProbe -- templates
dotnet run --project tools\Booth.FlProbe -- e2e C:\temp\booth-e2e Lofi Rnb Ballad
```

`templates` lists every FL template with its FL version, PPQ, playlist item size and channels.
`e2e` builds an 8-bar song per genre with a test-tone vocal, renders it with `FL64 /R`, then renders
each part alone and prints the length and RMS level for each bar, so a silent or missing part shows up.
Last checked with FL Studio 2024 (24.1.1.4285): the first five genres render, and every part plays.

## Exports and notifications

**Exports** (start screen sidebar) lists everything Booth has made, newest first, in tabs for audio, videos, MIDI, lyrics and
kits: each song's mastered and exported files, acapellas, tuned vocals, Realtime Orchestra pieces and shorts, producer packs,
soundtrack kits and beats, plus the lyric book (edit, or save any lyric sheet as a text file). Play audio in place, open a file,
or show it in its folder.

**Notifications** keeps the history of what Booth finished, saved or couldn't do (kept in `activity.json` in Booth's settings
folder). Work that takes longer than 8 seconds, and every saved file, shows a toast in the corner of any screen with buttons
to open it, show it in its folder or see all exports; when Booth is behind another window, its taskbar button flashes.
While Booth works, its mark animates (the bars bounce and the dot breathes) in place of a bare progress line.

## Realtime Orchestra

**Realtime Orchestra** is the wide card at the top of the start screen, the highlight of Booth. You decide what to compose (a cinematic style, key, tempo,
length and what it's for), a Maestro plans the piece, and a full orchestra of eleven players plays it live: strings, cellos
and basses, French horns, low brass, woodwinds, timpani, percussion, harp, choir, a hybrid synth and piano. Each player is its
own small AI agent on this PC; you conduct.

* **How it stays live:** the agents never make sound. Each writes its next 4 bars (a rhythm and scale degrees over the
  chords) one or two phrases ahead onto a shared score board, and Booth's own synth plays the board on the audio clock. A late
  or unreadable answer is covered by that player's built-in part, so the music never stops.
* **Ready-made briefs:** Blockbuster epic, Tense countdown, K-drama ballad, Korean thriller, Gugak fusion (gayageum, daegeum and
  janggu on a five-note scale) and Sufi epic (harmonium, bansuri, dhol and chorus). Each style has its own sounds and players;
  every brief can be changed before the Maestro plans it.
* **A swarm, not a chain of command:** every agent reads what the others just played. They thin out when the band is busy,
  hand the motif to each other, leave room for an answer, and two agents pushing the same way lift the next section. Quiet
  sections rest most of the orchestra; everyone plays at the peak.
* **One shared model, little memory:** all agents use the model picked under Ask Booth, loaded once in llama-server. Players
  share at most six slots, so the whole orchestra needs no more memory than six players. When the model answers slower than
  the music, only the lead and the motif keep writing and the stage says so.
* **The stage:** a live waveform of every player drawn from the real audio, with a close-up of the wave itself, over eleven
  compact cards. A card dims while its player rests, its outline pulses while its AI writes, and it glows with every note.
* **Conducting:** per player mute, solo, loudness and baton cues (enter, rest, take the motif, swell, accent). Each cue shows
  on the card when Booth hears it and again when it lands on the bar. An energy fader; next section, go to the climax, a big
  hit for the whole orchestra.
* **Keep it:** save WAV, MP3 or MIDI (a track per instrument, for your own libraries in FL Studio), while it plays or after.
* **Make a short:** pick a played section and Booth makes a vertical 720 × 1280 MP4 (up to a minute, H.264 and AAC with
  Windows' own encoders) with the orchestra's waveform moving to the music. Audio only (MP3) is there too.

The code is in `src/Booth.Core/Orchestra`. `tools/Booth.OrchestraProbe` is the speed test: it plays a whole piece in real time
against a local model and reports each agent's answer time, how often the built-in parts had to cover, and the model's memory.

```powershell
dotnet run --project tools/Booth.OrchestraProbe -- models
dotnet run --project tools/Booth.OrchestraProbe -- speed --model qwen3 --out C:\temp\orchestra
```

## Settings

`%APPDATA%\Booth\settings.json` ([elsewhere](STORE.md#how-the-store-version-differs) in the Store version): engine (`flstudio` or `ardour`), FL64.exe path (found in Program Files when empty),
extra template folders, Ardour MCP port, songs folder (`Music\Booth` by default), previews on/off, the Ask Booth
provider, model and (DPAPI-encrypted) keys.

## Screens

<table>
  <tr>
    <td width="50%"><img src="../docs/screenshots/windows-start.png" alt="Start"><br><b>Start.</b> One click opens each way to start.</td>
    <td width="50%"><img src="../docs/screenshots/windows-start-modes.png" alt="Ways to start"><br><b>What the next song starts with.</b> Name, vibe, genre, key and tempo, all optional.</td>
  </tr>
  <tr>
    <td><img src="../docs/screenshots/windows-record.png" alt="Record"><br><b>Record.</b> Bar counter, sections, live pitch, lyrics and takes.</td>
    <td><img src="../docs/screenshots/windows-guide.png" alt="Guide"><br><b>Guided flow.</b> Chords picked from the notes you sang.</td>
  </tr>
  <tr>
    <td><img src="../docs/screenshots/windows-studio.png" alt="Studio"><br><b>Studio.</b> Versions, lanes, one-tap changes, Ask Booth.</td>
    <td><img src="../docs/screenshots/windows-vocal.png" alt="Vocal sound"><br><b>Your vocal sound.</b></td>
  </tr>
  <tr>
    <td><img src="../docs/screenshots/windows-drums.png" alt="Drum sound"><br><b>Drum sound.</b> FL Studio kits, pattern, swing, feel, fills.</td>
    <td><img src="../docs/screenshots/windows-settings.png" alt="Settings"><br><b>Settings.</b> Engine and Ask Booth provider.</td>
  </tr>
  <tr>
    <td><img src="../docs/screenshots/windows-ideas.png" alt="Three ideas"><br><b>Three ideas for my vocal.</b> What Booth heard, what you want, and three productions to compare.</td>
    <td><img src="../docs/screenshots/windows-memory.png" alt="What Booth remembers"><br><b>What Booth remembers.</b> Every habit, where it came from, and its switch.</td>
  </tr>
</table>

(Rendered headless on Linux with sample songs, with FL Studio absent, hence "FL Studio not found".)
