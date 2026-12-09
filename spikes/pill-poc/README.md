# Pill search proof of concept

Throwaway code for epic #281. It answers one question: given what is
printed on a pill, its colour and its shape, can public data return the
right drug in a short list? Results and limits are in
[docs/spikes/pill-poc.md](../../docs/spikes/pill-poc.md).

Nothing here is used by `wehelpd` or the WeHelp app, and it is not for
clinical use. There are three ways to try it; all start from the same file.

## 1. Get the data

Download RxNorm Current Prescribable Content (about 75 MB, no login) from
<https://www.nlm.nih.gov/research/umls/rxnorm/docs/rxnormfiles.html>, then:

```
./prepare.sh RxNorm_full_prescribe_MMDDYYYY.zip
```

This writes `pills.sqlite` (for Python) and `ios/PillPoC/pills.tsv` (the
on-device index, about 2.5 MB). Neither is committed.

## 2a. Python: command line and web form

Python 3 standard library only.

```
python3 pillsearch.py pills.sqlite "L484" --color white --shape oval
python3 serve.py pills.sqlite            # http://127.0.0.1:8770
python3 evaluate.py pills.sqlite --sample 1000
```

Add `--host 0.0.0.0` to `serve.py` to try it from a phone on the same network.

## 2b. Swift: the same search, as it would run on a phone

`swift/` is a Swift package with no dependencies. It builds on macOS and
Linux, so the search can be tested without Xcode.

```
cd swift
swift test
swift run -c release pillsearch search ../ios/PillPoC/pills.tsv "L484" --color white --shape oval
```

To check that Swift and Python give the same answers:

```
python3 make_parity.py pills.sqlite parity.json
cd swift && swift run -c release pillsearch parity ../ios/PillPoC/pills.tsv ../parity.json
```

## 2c. iPhone app: on-device index with Apple Vision

Needs a Mac with Xcode 15 or later and [xcodegen](https://github.com/yonaskolb/XcodeGen).

```
cd ios
xcodegen generate
open PillPoC.xcodeproj
```

Choose your team under Signing, then run on an iPhone (use the Release
configuration: combining frames is about ten times slower in Debug). One
test is one pill, with a **Front** and a **Back** card (leave the back out
if it is blank). Each side comes from either source:

- **Camera:** the app's own camera, as before: each piece of text Vision
  reads live is boxed over the picture, zoom buttons and pinch, tap to
  focus. The round button takes a photo, read on a square round the pill
  it finds near the guide (the whole frame is kept as `frame.jpg`); the
  red one records while the
  stage turns under a fixed light (focus, exposure and white balance held)
  and combines the frames.
- **Library:** photos or a movie taken with the Camera app, which has
  better focus, exposure and stabilisation. The app finds the pill in them.

"Note this pill" opens the sheet. With both sides read, it also tries each
of the top front readings joined to each of the top back ones (`J;44`),
which is how the index stores two-sided imprints. What the library path
does with what is picked:

- **One or two photos:** the app finds the pill, crops round it, and reads
  each photo with Vision and, with Apple Intelligence on (iOS 27), the
  on-device model, which reads stamped two-line and curved imprints that
  Vision misses.
- **A movie of a few seconds, or three or more photos:** for stamped
  imprints. Keep the phone and lamp still and turn the stage slowly, or
  move a torch round the pill, with graph paper under it. The app lines
  the frames up on the paper and combines them into one picture where a
  stamped imprint shows as bright strokes, then reads that.

Either way a sheet opens with the readings, each ranked by how well it
matches a real imprint (tap one to see its top-ten shortlist), and colour
and shape menus to narrow it. On a Mac,
`swift run -c release pillstack <movie, frames dir or photos> <out dir>`
does the same combining and prints what Vision reads.

A USB camera hung over the stage (an EMEET PIXY) gives a second, still
view of several pills at once, from the Mac:

- `swift/tools/pixygrab-app.sh <out dir> [frames]` builds `pixygrab`,
  wraps it as `PixyGrab.app` (macOS asks for camera access only for an
  app) and saves still frames, 1920x1080 for now. Allow the camera prompt
  the first time and after each rebuild.
- `swift run -c release pixyread ios/PillPoC/pills.tsv <picture> <out dir>
  name:x,y,w,h ...` cuts out each pill box (pixels, top-left), reads it
  at four turns with Vision and the on-device model (macOS 27), and prints
  the best match. The boxes are typed by hand; the stage moves between
  sessions, so check them against the picture.

Tap the right drug (or "Not in the list"), add a
note, and save. Each test is a folder on the phone, `captures/<time>/`,
holding `photo.jpg` (the front), `back.jpg` when there is a back, and
`record.json`: the readings with the side each came from, the shortlist,
the place of the right drug, the note, and per side where the pictures came
from (camera or library) and what was read on it. The list button shows them with a
tally. The folder is in the Files app (On My iPhone, Pill PoC) and in
Finder when the phone is connected, to copy to a Mac. Do not photograph a
patient's medicine, and keep the photos out of the repository.

In the simulator, add test pictures with `xcrun simctl addmedia booted
<file>` and pick them the same way.

**First run on a phone (iPhone 17e, 2026-12-08):** a 200 mg ibuprofen
tablet, orange and round, was read as `29` with no colour or shape set,
and ibuprofen came sixth. That run is why the photo and note step exists.

## 3. Score Apple Vision on labelled photos (Mac)

NLM's C3PI set has about 40,000 consumer-grade pill photos, each with the
true imprint and NLM's rating of how legible it is. This downloads a
balanced sample (240 photos, roughly 400 MB plus 125 MB of metadata) and
scores Vision on it:

```
python3 c3pi_sample.py ~/c3pi-sample --n 240
cd swift
swift run -c release pillread ../ios/PillPoC/pills.tsv ~/c3pi-sample --crop 0.5 --out results.tsv
```

`pillread` prints, per imprint type and rating: exact reads, reads of at
least one part, and how often the true imprint reached the top five after
matching against the index. Try several `--crop` values. **`pillread` compiles
on macOS but has not been run on photos.**

The photos are for evaluation only. Keep them out of the repository.

## Files

| File | Purpose |
|---|---|
| `build_index.py` | RxNorm zip to a SQLite table of solid-form products |
| `pillsearch.py` | The reference search: normalisation, scoring, grouping, the shortlist |
| `evaluate.py` | Ambiguity counts, damaged-imprint tests, a household list |
| `serve.py` | Local web form |
| `compact.py` | Measures how small an on-device index would be |
| `export_index.py` | Writes the on-device index, one row per distinct appearance |
| `make_parity.py` | Writes reference answers for checking the Swift port |
| `prepare.sh` | Runs the build and export steps |
| `c3pi_stats.py` | Counts what the C3PI image set holds and how much of the index it covers |
| `c3pi_sample.py` | Downloads a labelled, balanced sample of consumer-grade pill photos |
| `swift/` | `PillSearch` library, `pillsearch` command, unit tests; `PillVision` library and `pillread` command (macOS) |
| `ios/` | `PillPoC` app: front and back of a pill from its camera or the photo library, combines frames for stamped imprints, and shows a shortlist |

Source: National Library of Medicine (RxNorm, DailyMed).
