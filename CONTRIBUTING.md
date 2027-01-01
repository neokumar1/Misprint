# Contributing

You need a Mac with Apple silicon, macOS 26 or later and Apple's command line tools (`xcode-select --install`). Xcode isn't necessary.

```
make try        # opens a separate copy with settings of its own
make test       # builds and runs every test
make pictures   # prints the README's pictures again
```

## Where things are

| Folder | What it does |
|---|---|
| `Sources/MisprintPress` | Inks, splitting a photo into them, the GPU press, titles, cutting out the subject, camera details, and the files. No windows |
| `Sources/Misprint` | The app: the print, the ink bar, looks and menus |
| `Sources/MisprintRender` | For developers: prints, timings, the README's pictures, the icon and the installer's background |

## How a print is made

1. **Split.** A compute shader works out, for every pixel, how much of each ink comes closest to the photo's colour on this paper. `Separation.swift` does the same on the CPU and explains the steps. It's also what picks the inks.
2. **Print.** A fragment shader lays the inks on the paper, one after the other, each with its own pattern and its own offset. It only reads what step 1 left behind, so dragging an ink doesn't wait for anything.

Every style is a program of its own, made from the same shader, so a new one can't slow down the others. Linocut needs one more step before the first print: it works out which way the shapes in the photo run and carves its strokes along them.

Three rules keep it honest:

- **Everything is measured against the paper**, whose long side is 1. Nothing is measured in pixels, so a saved file looks like the preview.
- **The preview and the files use the same shader**, the lettering included.
- **The shaders are a string** in `Shaders.swift`, compiled when the app starts. Compiling them ahead of time would take Xcode. `Job.swift` has to match the structs in there.

`MisprintRender time <photo>` measures every step. On an M1 Max, printing takes less than 3 ms of GPU time at the size of its screen. Please keep it there, because a basic M1 is about four times slower.

## Adding an ink, a paper or a look

Add a line to `Ink.all`, `Paper.all` or `NamedLook.included`. The tests check that there are no two with the same name and that words can still be read on them. Inks get plain names, not those of a manufacturer.

## Adding a style

1. Add a case to `Texture` in `Look.swift`, with a title, a range for the slider and the next free `program` number. Names are saved in people's settings, so they can't change later.
2. Add its function to `Shaders.swift`. It gets a place on the paper and says how much ink is there.
3. Run `make test`. The tests go through every style, and print one that's about half covered to see if it is.

A style should be a real way of printing, and it has to work with one ink as well as with four.

## Releasing

Change the version in `Support/Info.plist` and describe it in `CHANGELOG.md`. Pushing a tag such as `v1.1.0` makes a draft release on GitHub.
