# Lesezeit

A calm, Apple Books–style EPUB reader for Mac, iPad and iPhone, made for people who can't see well anymore.
It reads the book aloud with the voice from the system's **Accessibility › Spoken Content** settings,
highlights each sentence and word as it is spoken, and turns the pages by itself.

## What it does

- **Library**: loads every EPUB in your books folder (default on the Mac: iCloud Drive › `Bücher`), with covers,
  "Continue Reading", "Recently Added", collections taken from the sub-folders, and search.
- **Refined copies first**: books inside `_Refined/` are the ones that get shown. A raw original is hidden whenever a refined
  version exists (using `_Refined/forge-report.csv`, and otherwise by matching title and author).
- **Reader**: real pages (two pages side by side on wide screens), sliding page turns, tap or click the left or right edge, swipe,
  use the arrow keys or the big ‹ › buttons. Themes (Original, Paper, Calm, Quiet, Night, High Contrast), fonts, text size up to 72 pt,
  line spacing, margins, bold text. Your place is saved automatically.
- **Read aloud (guided reading)**: one big **Read aloud** button (or the space bar). The current sentence is highlighted, the current
  word is marked, and the pages turn by themselves, chapter after chapter. Skip back or ahead a sentence, pause, or stop.
  The screen stays awake while it reads. If you turn the page yourself, reading continues from the new page.
- **Voice**: "System voice" uses the Spoken Content voice. You can also pick any installed voice (Premium/Enhanced/Siri/Personal Voice)
  and set the speed. If the book is in another language than the system voice, a matching voice is picked automatically (this can be switched off).
- The interface is in German when the device language is German, otherwise in English.

## Build on the Mac

```bash
./build-mac.sh
```

This builds a universal app (Apple silicon + Intel) and installs it into `/Applications`.

## Put it on your iPad / iPhone (no App Store needed)

You need: this Mac with Xcode, your iPad/iPhone, and a USB cable (Wi-Fi works after the first time).

1. **Turn on Developer Mode on the device** (only once): Settings › Privacy & Security › Developer Mode › on, then restart the device.
   (The switch only appears after the device has been connected to Xcode once, so do step 2 first if you don't see it.)
2. Connect the device with the cable, unlock it and tap **Trust** on "Trust this computer?".
3. Open `Lesezeit.xcodeproj` in Xcode.
4. Select the **Lesezeit** target › **Signing & Capabilities**. Make sure **Team** shows your Apple ID (Personal Team).
   If Xcode complains that the bundle identifier is taken, change `app.lesezeit.reader` to something unique, for example `app.lesezeit.reader.yourname`.
5. In the bar at the top of the window, choose your iPad or iPhone as the run destination, then press **▶ Run** (⌘R).
6. The first time, the device refuses to open the app. Go to Settings › General › **VPN & Device Management**, tap your Apple ID and choose **Trust**.
7. Open Lesezeit, tap **Choose Books Folder**, go to iCloud Drive and pick the `Bücher` folder. That's it.

> **Free Apple ID:** apps installed this way stop opening after **7 days**. Then connect the device and press ▶ Run in Xcode again
> (your books and reading positions stay). With a paid Apple Developer Program membership the app lasts a year, and you can send it
> through TestFlight to the grandparents' devices without a cable.

Tip for the grandparents' iPad: turn on Settings › Accessibility › Spoken Content and download a good voice under
**Voices** (an "Enhanced" or "Premium" voice sounds much more natural). Lesezeit's "System voice" will then use it.
