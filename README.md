# Misprint

<img src="docs/pictures/window-empty.jpg" width="900" alt="The empty window: the word Misprint, huge, in blue and pink ink that don't quite line up. Below it is a button that says Open a Photo.">

Misprint prints your photos with real inks, a little out of line, the way a riso machine does. Drop in a photo, grab an ink and drag it out of place, and watch the colours mix where they overlap. Then post it as a picture or as a loop that moves.

**[Download Misprint](https://github.com/neokumar1/Misprint/releases/latest)** for Macs with Apple silicon and macOS 26 or later. It's free and open source. macOS will warn you the first time you open it: [here's why, and what to do](#install).

<img src="docs/pictures/drag.gif" width="640" alt="A print of an orange, a lemon and a plum in blue, pink and yellow ink. The pink ink slides to the right, so the fruit falls apart into its colours, and slides back.">

## What it does

- **Picks the inks.** Misprint chooses inks that suit your photo and prints it straight away. Change them whenever you like: one to four of 27.
- **Lets you grab an ink.** Click one, then drag the print. The arrow keys move it in tiny steps, and a double-click puts it back.
- **Moves.** Press Space, and the print is made again and again, never quite the same, like hand-printed animation.
- **Shows how the photo was taken**, if you want: the camera and its settings, as a line below the photo or a card on it. That works on plain photos, too.
- **Fits where you post:** square, 4:5, story or wide. Save a PNG, an MP4 or a GIF, copy it, or drag it straight into another app.
- **Remembers your look.** The next photo starts with your last one, and you can keep looks under a name.

<img src="docs/pictures/window.jpg" width="900" alt="The window in dark mode. The print is in the middle, and below it is a glass bar with the inks Blue, Hot Pink and Yellow, the paper, the texture and a play button.">

There are three textures, from very fine to very coarse.

| Grain | Dots | Dither |
|---|---|---|
| <img src="docs/pictures/grain.jpg" alt="The fruit, printed in fine irregular specks."> | <img src="docs/pictures/dots.jpg" alt="The fruit, printed in rows of round dots."> | <img src="docs/pictures/dither.jpg" alt="The fruit, printed in small squares."> |

## Camera details

Choose **Photo** to leave a photo as it is, pick a paper to put behind it, and click the **Details** button. It works on prints, too.

| Centered | Sides | Card |
|---|---|---|
| <img src="docs/pictures/details-centered.jpg" alt="The fruit on white paper with a thin border. Centered below it: Shot on Any Camera, and in gray 50mm, f/2.8, 1/125s, ISO100."> | <img src="docs/pictures/details-line.jpg" alt="The fruit on white paper. Below it on the left: Any Camera, shot by Your Name, Your Town. On the right: ISO 100, 50 mm, f/2.8, 1/125 s."> | <img src="docs/pictures/details-card.jpg" alt="The fruit on black paper. A dark, see-through card in the corner lists the same details below each other."> |

<img src="docs/pictures/window-details.jpg" width="900" alt="The window with the Details open: four layouts, eight fonts, and a check mark and a text field for every detail.">

- **It fills itself in** from the photo's file, and your choices stay for the next photo.
- **You choose what's shown,** from the camera to the place, in one of eight fonts.
- **You can type all of it.** Screenshots and pictures from chat apps usually don't say how they were taken. Bare numbers get their unit, so 2.8 becomes f/2.8. Clear a field to get the photo's own value back.
- **The place is never read from the file.** You type it, if you want people to know.

## Install

1. **Download** [Misprint.dmg](https://github.com/neokumar1/Misprint/releases/latest) and open it.
2. **Drag Misprint onto the Applications folder.**
3. **Open Misprint from your Applications folder.** macOS says it can't check it. Click **Done**.
4. **Tell macOS it's fine.** Open **System Settings > Privacy & Security**, scroll down to Security, click **Open Anyway** next to Misprint, and enter your password. You do this once for each version.

macOS warns you because Misprint isn't signed with a paid Apple developer account, so Apple can't say who made it or whether it's safe. Only continue if you trust this page. You can also build it yourself, which avoids the warning.

<details>
<summary>Build it yourself</summary>

You don't need Xcode, only Apple's free command line tools. If you don't have them, run `xcode-select --install` first.

```
git clone https://github.com/neokumar1/Misprint
cd Misprint
make install
```
</details>

<details>
<summary>Check your download</summary>

GitHub builds every release from the source here and signs a statement about it. With [GitHub's command line tool](https://cli.github.com), this checks yours:

```
gh attestation verify Misprint.dmg --repo neokumar1/Misprint
```
</details>

## Privacy

Your photos stay on your Mac. Misprint runs in macOS's sandbox without internet access, so it couldn't send anything if it wanted to, and it can only open the files you give it. There's no account and no tracking.

Your original is never changed. What you save is made from new pixels, so the hidden data in your photo, such as where you took it, doesn't come along. Only what you can see on the print is in there.

## Good to know

- **A few inks can't reach every colour.** That's the charm. If something looks odd, try another ink, or click the magic wand to have Misprint choose again.
- **Pasted photos often lose their camera details** on the way through the clipboard. Open or drop the file instead.
- **Prints use sRGB**, the colours every app understands. The extra-bright look of HDR photos gets lost.
- I've only tried it on an M1 Max. If it's slow on your Mac, please [tell me](https://github.com/neokumar1/Misprint/issues).
- To remove Misprint, drag it to the Trash.

### Keys

| Key | What it does |
|---|---|
| 1 to 4 | Pick an ink. Esc lets go, and then you move the photo |
| Arrows | Move it a little, with Shift ten times as far |
| + and − | Zoom the photo |
| Space | Play or stop |
| ⌘S, ⇧⌘S, ⌥⌘S | Save a picture, a video or a GIF |
| ⌘C, ⌘V | Copy the print, paste a photo |

## Thanks

The way Misprint splits a photo into inks comes from [Overprint](https://github.com/chuwd19/overprint) by chuwd19, which does it in the browser. I rebuilt it for the Mac's graphics processor. The even grain uses the void-and-cluster method by Robert Ulichney.

Misprint is riso-style. It isn't connected to RISO Kagaku, and neither are the names of its inks.

## Contributing

Misprint is written in Swift and has no dependencies. [CONTRIBUTING.md](CONTRIBUTING.md) shows how it works and how to add an ink or a look.

It's available under the [MIT licence](LICENSE). [THIRD-PARTY.txt](THIRD-PARTY.txt) has the one for Overprint.
