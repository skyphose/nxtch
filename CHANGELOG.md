# changelog

newest first. every version is a git tag, so `git checkout v0.3.0` gets you that build.

## 0.6.12 - 2026-12-24

a security fix for clipboard history, copied photos are kept, and nxtch sleeps while you cant see it.

- security: a password copied in a password manager could end up in clipboard history if you switched to another app within a second of copying, and the manager doesnt mark its copies as secret. 0.6.11 has this, and probably every version before it. now the app you switched away from counts too. if you use one of those, check your history for old ones.
- fixed: clipboard history missed most images copied from a browser. a copied photo comes in two forms, a small jpeg and the same picture as a huge tiff, and nxtch only looked for png and tiff. on my mac a 2160 x 3840 photo was a 0.4 MB jpeg and a 24.9 MB tiff: over the 20 MB limit, so nothing was recorded, and nothing said so. now nxtch takes png, jpeg, heic, gif or webp first and the tiff only when its all there is. the image is kept as it came (that photo is 0.4 MB on disk, where a png of it would be several MB) and pasted back as it came, with a png made when an app asks for one. checked with that photo.
- an image that is skipped, for its size or because it cant be read, now leaves a line in the log. one form that cant be read no longer hides a good one beside it.
- copying an image from history whose file has gone missing used to empty your clipboard. now what is on it stays.
- a pass on memory that is held for no reason, after an image offered to other apps kept 25 MB in an early build of this version.
  - the shelf made and kept a thumbnail for every file on it. now only for tiles that get drawn, and at most 100. 1000 files: 13 MB, from 72.
  - the now-playing helper grew by about 1 KB for every look at whats playing, up to 2 MB an hour with a second player open. macos keeps that memory and there is no way to hand it back, so past 20 MB the helper ends and nxtch starts a fresh one. the song stays on the card.
  - an image offered to other apps is let go once something else is copied.
  - copies of thousands of files are limited to 20,000 paths in the history, oldest out first. pinned ones and the newest always stay.
  - the memory watchdog warns at 80 MB, from 150, and again each time it happens.
- lighter while music plays. measured with the notch closed and one app playing: nxtch went from about 200 thread switches a second to about 95. cpu is 0.3 to 0.8% depending on the moment, from 0.8% in the one run before, so no bigger claim there. the meter now takes sound 2048 frames at a time instead of 512, and handles it on core audio's own thread instead of waking a second one. volume sliders keep the small buffer, so they add no delay.
- the closed notch's meter stops listening while nobody can see it. volume changes keep working meanwhile.
- fixed: macos 27 showed the closed notch over full-screen apps even with full screen off in the gear menu. now it stays out of them again. push the pointer to the top edge and it comes in with the menu bar, ready to use, then leaves with the pointer. the clipboard shortcut still opens it too.
- changed: nxtch stays on the macbooks own display. with the lid shut it used to move to the external display as a pill. now it hides, and "external display when lid is shut" in the gear menu brings the pill back.
- while its hidden, or the screen is off or locked, nxtch sleeps: no meter, one safety check every 5 seconds. clipboard history keeps recording in full screen and pauses while the screen is off or locked.
- dropping thousands of files on the shelf no longer freezes the notch. it saved the whole list once per file.
- fixed: opening the media or clipboard tab with a long list changed the scroll bar while macos was still laying it out, hundreds of times per opening. no crash seen from it, but apple calls that undefined behavior.

## 0.6.11 - 2026-12-20

fixes nxtch using a whole core or more after its helper crashed.

- fixed: nxtch could sit at 100% of a core, or several, until you quit it. two bugs of mine, one on top of the other. a live stream reports an infinite duration, json has no way to write infinity, and the now-playing helper crashed trying. nxtch restarted it, as it should, but kept listening to the dead helper's closed pipe, and a closed pipe says "readable" for ever: one core spinning per crash. on my mac a chrome stream crashed the helper three times in six seconds and nxtch then used 300% for 16 minutes until i looked. the helper now leaves out a number json cant hold, and nxtch stops listening when a pipe closes. checked by killing the helper twice: 0.5% afterwards. the pipe half of this has been there since the helper was first written. it only ever showed when a helper died.
- the watchdog that checks memory once a minute checks the processor too. nxtch uses about 1% of a core with audio playing, so half a core for five minutes in a row is logged as an error, and ten restarts nxtch. the bug above would have been caught in ten minutes instead of whenever someone noticed the fan.
- fixed: if the "record system audio" question sat unanswered for 3 minutes, macos took it down and nxtch carried on as if it had been answered. the next audio tap then put the question up again and waited for it on the thread that draws: the notch froze, 90 seconds in my log. now an unanswered question is asked again in the background until it gets an answer, and the notch stays usable the whole time.
- after three quick failures of the now-playing helper nxtch falls back to the one without covers. that used to last until you restarted nxtch. now the normal helper gets another try every ten minutes.

## 0.6.10 - 2026-12-18

a paused song stays on the card, and a log that remembers.

- nxtch's log keeps a history now. 13 lines that mark real events (launch, the helper starting and stopping, audio taps moving and how long it took, a cover arriving, an update check, a refused paste or drop) are written at the level macos saves to disk for days. before, all but the errors were gone within minutes, so "how has it been doing" had no answer. the lines carry app names, counts and timings, never a song title, a file name or anything from the clipboard, and they stay on your mac. read them with `/usr/bin/log show --last 3d --predicate 'subsystem == "dev.nxtch.app"'`.
- the four failures that went through `NSLog` go through the same logger as everything else.
- the mixer no longer re-checks every app's audio tap each time a different app takes over now playing. nothing it decided there has depended on that since 0.6.4, when the closed meter started listening to every app at once.
- gone: the `-tapBufferFrames` switch and the delay log from 0.6.6. they were added to measure how far behind a volume tap plays, the measurement was never taken, and they cost two writes in every audio callback. `-debugLevels YES` still logs whether the meters have sound.
- the now-playing helper runs for as long as nxtch does. a paused song stays on the card instead of vanishing after 2 minutes, and nothing has to start up when you open the notch. since 0.6.4 it only ran while something played, to save what i took for 22 MB. that number counted memory shared with other programs: measured properly the helper is 3.9 MB, 0.002 mW at rest and one wakeup every 5 seconds. my mistake in 0.6.4, and it cost that 2 minute forgetting for no good reason.
- the cover with the app's icon in its corner is one piece of code for the card and the mixer rows, where it was two.
- tidier source, same behavior: the two catch-all files are split by what they do (`Keyboard.swift`, `MemoryWatchdog.swift`, `Settings.swift`, `NotchModel.swift`, `NowPlayingLines.swift`). 16 files became 21, and none is over 500 lines.

## 0.6.9 - 2026-12-06

a check for updates button that only asks when you press it, and a notch that opens without waiting.

- a check for updates button in the about window. nxtch still never checks on its own: no switch, no schedule, nothing in the background. each press asks `api.github.com` for the latest version number, once, and the words under the button say so. no cookie, no identifier, a user agent that is just `nxtch`. it never downloads or installs: a newer version is a line of text and a link to the releases page. nothing is saved, not even that you checked. until now nxtch had no network code at all. now it has one file of it, `Updates.swift`, and `build.sh` refuses any other.
- a song's cover is unpacked off the main thread. a cover arrives as a few hundred KB of text, and reading and decoding it used to share the thread that draws the notch.
- a report from the now-playing helper that changes nothing no longer redraws anything.
- a late line from a helper that was already stopped is ignored.
- a meter bar that moved less than 0.3 pt isnt redrawn, and a tick where none moved does nothing. on my mac the difference is inside the noise: 0.8 to 1.0 mW with a stream playing, before and after.
- the now-playing helper no longer links appkit, which it never used. 4.1 MB, from 4.3.
- the notch starts moving sooner when it opens, closes or changes tab. the meters' audio taps were moved in that same instant, 10 to 160 ms on the thread that draws. now the animation goes first and the taps follow 0.35 s later. the cost: meters that just appeared sit flat for that long.

## 0.6.8 - 2026-11-20

lighter covers.

- covers are kept at 160 pixels, about as big as nxtch ever draws them. they came at up to 640 pixels and more, about 1.6 MB each once decoded. measured on my mac with one cover showing: 16.6 MB, down from 18.5.

## 0.6.7 - 2026-11-18

builds without xcode again.

- fixed: 0.6.6 didnt build without full xcode. the scroll bar used swiftui's `@State`, which needs a plugin the command line tools dont have. my builds had xcode, so i didnt see it. `build.sh` now stops with the line number if anything uses one of those.

## 0.6.6 - 2026-11-18

covers from your media players, and a meter that matches them.

- the song's cover shows beside the closed notch, on the now-playing card and in the mixer, in place of the app's icon. it fades in when the song changes. covers come from media players only (spotify, music, quicktime and the like). browsers keep their icon: firefox sends a video's thumbnail for about 2 seconds and then takes it back.
- the meter takes the cover's color while there is one.
- two apps playing at once each keep their own song and cover. macOS only follows one, so a firefox video used to wipe spotify's. the other app's song changes show within 1.5 s. the card shows the one playing music with a cover. its buttons go wherever macOS sends them, so they rest while that's the other app.
- what's playing now comes from a small library of nxtch's that apple's `/usr/bin/perl` loads, the idea from [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter). measured on my mac: 0.07% cpu and 25 MB, against 0.17% and 30 MB for the `osascript` helper it replaces. it quits within 10 s if nxtch goes away. if perl ever stops working, the `osascript` helper takes over, without covers.
- volume tops out at 125%, down from 150%. a peak limiter replaced the soft clipper: it turns down only for a moment when a peak would clip, so the boost goes into the quieter parts. 150% on music that was already loud mostly squashed it.
- clipboard history in the gear menu is a list: off, or keep things 1 hour, 1 day, 1 week, 2 weeks or 1 month. a week is the default, as before. a shorter time drops the older items right away.
- a thin scroll bar on the clipboard and the mixer when the list doesnt fit. it stays visible and you can drag it.
- the clipboard shortcut and ⌘V follow your keyboard layout, so V on dvorak is the dvorak V.
- with reduce motion on, presses, the shelf's delete zone and the opening notch no longer grow, shrink or bounce. before, only the clipboard rows listened.
- for measuring: `-debugLevels YES` also logs how far behind a volume tap plays, and `-tapBufferFrames N` tries another buffer size.

## 0.6.5 - 2026-11-14

esc from anywhere, and a smaller clipboard.

- esc closes the open notch from any app. it used to work only while the clipboard search had focus. the cost: while the notch is open, esc goes to nxtch and not to the app underneath.
- the clipboard tab is about 10% shorter: 28 pt rows, down from 32, with smaller icons and previews to match. still six rows.

## 0.6.4 - 2026-11-11

for macbooks with a notch, and only those. and 22 MB lighter when nothing is playing.

- the now-playing helper only runs while an app is playing or the notch is open, and quits 2 minutes after. it was a second process of about 22 MB running all day, more than nxtch's own 14. the cost: a paused track is forgotten after those 2 minutes and comes back about a second after you open the notch.
- fixed: the meter beside the closed notch went flat whenever the app listed first was the quiet one, easy to hit with three apps playing. it listens to every playing app now, mixed, through one tap. same cost as before, and the tap is no longer rebuilt each time the first app changes.
- the intel build from 0.6.3 is gone. every mac with a notch is apple silicon, so it could only ever serve macs nxtch isnt for, and i never ran it. the app is 0.7 MB again, half of 0.6.3.
- the pill on a display without a notch stays. its what you get with the lid shut on an external display.

## 0.6.3 - 2026-11-11

a mixer that keeps up again, hover on the icons, an about window, and an intel build.

- fixed: the mixer could be 30 s late when an app started or stopped playing. my miss in 0.6.2. nxtch listened for a notice macos never sends, and a 5 s re-check had been hiding that until i slowed it to 30. it listens for the one macos does send now.
- resting on the icons or the meter beside the notch opens it, not just the notch itself. a click there no longer reaches the menu bar item underneath.
- about nxtch in the gear menu: icon, version, a link to the latest release. still no network code. the link opens your browser.
- clipboard rows lift under the pointer, dip on press and pop when copied.
- the audio question comes when nxtch opens, not when something first plays, and the notch no longer freezes until you answer it.
- the notch is on screen 0.3 s after launch. it used to wait 1 - 2 s for the audio taps when music was playing.

- lighter at rest: an invisible window the size of the notch tells nxtch the pointer arrived, so the routine pointer check runs once a second. 1 wakeup a second at rest, down from 3. with music playing nothing changed. the cost: hovering while another app's menu is open can take up to a second.
- one app for apple silicon and intel, 1.4 MB. the intel half has never been run, i dont have one.
- macs without a notch: the pill sits on the menu bar's screen, as tall as the menu bar. the icons beside the notch and the open width follow the notch size. checked at four pretend sizes, not on a second mac.
- a guess: on one macbook air on macos 26.6 the notch drew a step behind, shut while open and open after closing. i couldnt reproduce it. nxtch now redraws right after it opens or closes. unproven.
- if macos refuses the tap-only audio device from 0.6.2, the meter goes back to the 0.6.1 way. that fallback has never fired on my mac.

## 0.6.2 - 2026-11-11

lighter at rest and while music plays, a meters switch, a shortcut picker, and fixes from a second audit.

- clipboard: pick the shortcut in the gear menu - ⌃⌥V, ⌃⌘V, ⌃⇧V or off. shown in the search field.
- shelf: a mail attachment could still move out in 0.6.1. my miss - the drag left the choice to finder, and finder moves on the same disk. copy only now. links and a lowercase `library` cant hide it either.
- releases: the job that runs the build has no write access. a separate job, running none of the repo's code, publishes and attests. the readme's verify command checks the exact tag now, not any build.

- fixed: with two apps playing, the meter beside the closed notch could sit flat after the now-playing app changed. the view wasnt told its tap had moved.
- meters read the levels 10 times a second and glide between readings, down from 30 redraws a second. fewer wakeups. cpu about the same in my runs, so no claim there.
- smaller: clipboard rows only rebuild when their own state changes, app icons are only loaded for apps that are shown, the progress line stops ticking while paused.
- a meter's audio tap no longer opens a silent stream to your speakers. macos's audio service does about 1 point less cpu while music plays (7.3% -> 6.4% across two runs each).
- level meters can be turned off in the gear menu. off also stops the audio taps that feed them.
- lighter: the now-playing helper waits for macos to say something changed instead of checking every second. measured at rest: 0.05% cpu and 1.7 wakeups a second, down from about 0.5% and 29. it shows changes sooner too.
- lighter: the cursor check slows to 3 a second when the pointer is far from the notch. the clipboard check runs once a second, the audio safety refresh every 30 s. the app binary is 0.67 MB, half what it was.

## 0.6.1 - 2026-11-11

mail attachments stay in mail, a memory watchdog, and the first signed tag.

- memory watchdog: once a minute nxtch reads its own memory. past 150 MB it logs a warning, past 400 MB it logs a fault and restarts itself. never in the first 10 minutes after launch, so a fast leak cant loop it.
- leak check: none. `leaks` found 0 at idle and after 4 minutes of use. memory went 21 -> 34 MB the first time the notch opened, then stayed flat. that first open is swiftui and the system fonts and icons setting up, not nxtch's own data.
- clipboard: the empty tab says "No history".
- shelf: files another app keeps (in `~/Library`, inside a package, or in a folder you cant write to) only copy out now. dragging them out used to move them, taking a mail attachment out of mail.

## 0.6.0 - 2026-11-10

a download instead of homebrew, and the repo goes public.

- install: download the zip from the releases page. github builds it from the version tag, not my laptop, and each zip carries an attestation you can check with `gh attestation verify`.
- macos asks you to allow the zip once under privacy & security. building it yourself still skips that.
- homebrew is gone. its formula couldnt pin the exact commit it built, and `build.sh` loses the two settings only homebrew used.

## 0.5.2 - 2026-11-10

fixes from a last security audit before going public. none are critical, all need another program already running as you, or a bad setting.

- shelf: a delete can no longer follow a symlink. if the shelf folder was swapped for a link to, say, Documents, clear would have deleted a file there.
- shelf: a saved list that wont load no longer makes nxtch delete every file it saved. a copied-out file now waits 10 minutes before its delete, not 60 s, so a slow copy can finish.
- clipboard: something copied while a password manager was briefly in front is skipped, as is anything that changed while it was being read. images history lost track of are deleted at launch.
- clipboard: every kind of line break shows in a row's preview, so text after a hidden \r cant sit out of sight.
- saved volumes are range-checked on load. `build.sh` only removes or runs a real Nxtch.app with nxtch's bundle id.
- the shelf's storage is kept out of time machine, like the clipboard's.

## 0.5.1 - 2026-11-10

shelf ticks instead of modifier clicks, two media fixes, a lighter internal wiring, and screenshots.

- shelf: each tile has a circle to tick it for a multi-drag. ⌘-click and ⇧-click are gone. 0.5.0 shipped them broken: in the new grid, a click on a tile also cleared the selection on mouse up.
- media: the play button goes back to the real state if the app ignored the press. the meter beside the closed notch follows a new now-playing app right away, not up to 5 s later.
- cleanup: plain callbacks instead of combine pipelines. several shelf items leaving at once cost one save, and their thumbnails are freed. a copied image is read off the pasteboard once.
- readme: screenshots of the closed notch and all three tabs.

## 0.5.0 - 2026-11-10

no more full xcode, a shelf that grows instead of scrolling, and swiping between tabs.

- builds with the command line tools alone. full xcode isnt needed anymore, for homebrew or by hand. `build.sh` calls `swiftc` directly, since swiftpm in the command line tools fails on recent macos.
- `build.sh` refuses to run with sudo, and wont replace /Applications/Nxtch.app if its a symlink.
- clipboard: the image size check cant overflow, and history writes land in order.
- shelf: a dragged link is only kept if its http, https or mailto.
- shelf: grows down a row at a time, four tiles a row, up to three rows, then scrolls. it used to scroll sideways.
- swipe sideways with two fingers on the open notch to switch tabs.

## 0.4.0 - 2026-11-10

the shelf became a file mover, and the app got a security pass before going public.

- shelf: dragging a file out moves the original. it used to copy. ⌥ copies, ⌘ insists on a move.
- shelf: a file dropped from finder is only referenced, never copied in. select several tiles (⌘-click, ⇧-click, or the check mark) and drag them out together.
- shelf: fixed finder error -8058. nxtch deleted its own copy before finder had moved it.
- clipboard: unpinned items expire after 7 days. pick specific rows to delete. things copied on another device are skipped.
- media: meters take their color from the playing apps' icons. the closed notch shows every app making sound, up to four. a reset button puts every app back to 100%. hold ⇧ to stop a slider sticking at 100%.
- uninstall: `build.sh --uninstall` exists now and leaves nothing behind. the first version of it reset permissions too late and failed silently.
- an app icon, a homebrew formula, and tests for the rules that dont need a notch (`swift test`).
- faster open and close, one shared timer for all meters, clipboard rows built only when visible.

## 0.3.0 - 2026-11-09

- cleanup and security pass: 15 files down to 11, hardened runtime, cleaned file names on the shelf, clipboard history readable by your user only.
- builds with `swift build`. signs with your own certificate when theres one.

## 0.2.0 - 2026-11-09

- notchmixer became nxtch: the shelf and clipboard history joined the mixer.
- fixed the playback buttons doing nothing.

## 0.1.0 - 2026-11-09

- notchmixer: per-app volume, mute and level meters in the notch, with whats playing on top.
