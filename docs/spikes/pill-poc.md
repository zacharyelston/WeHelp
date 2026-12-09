# Pill identification: search proof of concept

Epic #281; informs #274 (index) and #275 (search). Date: 2026-12-08. Code:
`spikes/pill-poc/` (throwaway; Python standard library only).

## Verdict: **Yes, for typed-in appearance**

Given what is printed on an over-the-counter pill, plus its colour and
shape, public data returns the right drug in a five-item shortlist almost
every time, including when one character is misread. It works from one
75 MB public file, builds in 3 seconds and needs no server.

This tests search against the index. It does not test photos, and it was
not run on physical pills.

## What was built

| Piece | What it does |
|---|---|
| `build_index.py` | Reads RxNorm Current Prescribable Content and writes an 11 MB SQLite table of 50,308 solid-form products (10,214 over-the-counter, 39,866 prescription) |
| `pillsearch.py` | Normalises the imprint, scores candidates, groups them by ingredient and strength, and declines when the best score is low |
| `serve.py` | A one-page local web form, usable from a phone on the same network |
| `evaluate.py` | The measurements below |

Scoring: trigram similarity on the imprint (the idea behind `pg_trgm`),
plus edit distance, plus a pass that treats look-alike characters as equal
(O and 0, I and 1, S and 5). Sides may be entered in either order, or one
side only. Colour, shape and size adjust the score; they do not filter.

## Results

Index: the 2026-12-07 release. Sample: 1,000 over-the-counter products
drawn at random (seed 1).

### How distinctive is a pill's appearance?

Share of distinct appearances that point to exactly one ingredient and
strength:

| Known | Over-the-counter | All products |
|---|---|---|
| Imprint alone | 89.0% | 88.2% |
| Imprint, colour and shape | 94.5% | 95.8% |
| Imprint, colour, shape and size | 96.2% | 97.9% |

So a shortlist is required even with perfect input, and size earns its
place. Two cases found by hand:

- `I 2`, brown, round is ibuprofen 200 mg (10 mm) and also amitriptyline
  25 mg (7 mm).
- `M 30`, blue, round is oxycodone 30 mg (6 mm) and also clorazepate
  3.75 mg (7 mm).

### Does the right drug make the shortlist?

The imprint of each sampled product was entered as described, and the
right ingredient and strength was looked for in the results.

| Imprint entered | Also given | Products | First | In top five |
|---|---|---|---|---|
| Exact | nothing | 1,000 | 85.7% | 98.0% |
| Exact | colour, shape | 1,000 | 95.0% | 99.9% |
| Exact | colour, shape, size | 1,000 | 96.5% | 100.0% |
| One character misread | nothing | 865 | 75.8% | 91.4% |
| One character misread | colour, shape | 865 | 92.5% | 99.9% |
| One character misread | colour, shape, size | 865 | 96.2% | 100.0% |
| One character missing | nothing | 796 | 36.9% | 63.8% |
| One character missing | colour, shape | 796 | 58.2% | 85.8% |
| One character missing | colour, shape, size | 796 | 72.0% | 94.7% |
| One side only | nothing | 329 | 21.9% | 64.1% |
| One side only | colour, shape | 329 | 64.1% | 96.7% |
| One side only | colour, shape, size | 329 | 78.7% | 98.2% |

"Misread" swaps one look-alike character. Rows have fewer products where
the damage does not apply (no look-alike character, an imprint too short
to shorten, or a one-sided imprint).

### Household list

25 common over-the-counter imprints (Tylenol, Advil, Aleve, Bayer,
Claritin, Zyrtec, store-brand codes such as `L484` and `44 329`): the
expected drug came first for all 25.

This list is weak evidence. 21 entries came from general knowledge. The
other 4 replaced guesses that were wrong: those brands do not print their
name on the tablet (Sudafed is `SU`, for example), and the correct
imprints were taken from the index, so those four are not independent.

## What it shows

1. **RxNorm is enough to start.** The index needs no central build step
   and is small enough for a Back Office (#274).
2. **Trigram similarity alone is not enough** (#275). With trigrams only,
   a dropped character put the right drug in the top five 26% to 35% of
   the time on a 300-product run. Adding edit distance raised that to 64%
   to 95% (table above). Imprints are short, so one character is a large
   share of the string. `pg_trgm` needs edit distance beside it;
   Postgres's `fuzzystrmatch` provides `levenshtein`.
3. **Colour, shape and size matter most when the imprint is imperfect.**
   They lift "one side only" from 64% to 98% in the top five. This
   supports measuring size from a printed card (OCRX's AprilTag idea).
4. **Declining is not solved.** The score threshold stopped a nonsense
   imprint (`XQZ99`), but it never triggered on damaged real imprints,
   because a damaged imprint is usually a near match to something. The
   tool cannot yet tell "close to the right pill" from "close to a
   different pill".

## Could the index live on the phone?

Proposed 2026-12-08: keep the index in the app and use Apple Vision to
read the imprint, so search works offline and nothing leaves the phone.
Measured with `compact.py`, which keeps one row per distinct appearance
and drops the per-labeler rows:

| Index | Rows | On disk | Compressed |
|---|---|---|---|
| Proof of concept (one row per labeler's product) | 50,308 | 11.2 MB | not measured |
| One row per appearance, with a label link | 18,751 | 1.5 MB | 0.6 MB |
| One row per appearance, no label link | 18,751 | 0.8 MB | 0.3 MB |

At about 1.5 MB the index is small enough to bundle with the app or
download once. 18,751 rows can be scored in memory, so the phone needs no
database extension. Not measured: search time on a phone, and the Swift
port of the scoring.

How the index and Apple Vision help each other:

- Apple's documentation says `customWords` is ignored when language
  correction is off, and OCRX showed that correction must be off for
  imprints. So Vision cannot be given the list of valid imprints; the app
  applies it afterwards by matching what Vision read against the index.
  That is the search already built here.
- Vision's readings are shown over the pill with their matches, and the
  nurse confirms against the pill. The lit review called for a suggestion
  the nurse corrects; the camera screen has no field to correct yet, so a
  wrong read can only be fixed by moving the pill or changing the light.

What this changes, to settle in the issues:

- **Search moves to the phone** (#275 becomes Swift, or stays on the Back
  Office for the staff web only). Recording a confirmed identification
  still goes to the Back Office (#276).
- **`tenant_id`.** The decision that every table carries it was about
  Back Office tables. A reference file inside the app has no tenant;
  recorded identifications still do.
- **Data on the phone.** MOBILE_CLIENT.md §9 forbids patient data at
  rest. The index is public reference data, so it does not conflict, but
  it would be the first data file the app keeps. The session list of
  identified pills stays in memory.
- **Refresh.** RxNorm updates monthly. A bundled index is only as fresh
  as the last app release; a downloaded one needs a path, and today the
  phone reaches only its Back Office. Show the data date either way.
- **Subscription** (#282). A bundled index reaches every install, so the
  switch would hide the tool, not withhold the data. The existing
  `features` map in MOBILE_CLIENT.md §12 is the natural place for it.

## Swift port and iPhone app

Written 2026-12-09 to test the on-device idea.

| Piece | What it does | Status |
|---|---|---|
| `swift/` `PillSearch` library | The same search in plain Swift, over an in-memory index loaded from a tab-separated file. No database and no dependencies | Built and tested on Linux with Swift 6.0.3 |
| `swift/` `pillsearch` command | Search, timing, and a check against the Python answers | Built and run |
| `swift/` `PillVision` library and `pillread` command | The Vision reading shared by the app and a Mac command that scores it on labelled photos | **Compiles on macOS** (Xcode 27.2); not run on photos. On Linux they build to an empty module and a "needs macOS" message |
| `ios/` `PillPoC` app | Front and back of one pill, each from the app's camera (live readings, photo, record) or from photos or a movie picked from the library: finds the pill, combines frames for stamped imprints, reads with Apple Vision and the on-device model, joins front and back readings, ranks each reading by how well it matches a real imprint, and shows the shortlist | Camera runs on an iPhone 17e; library and front/back run in the simulator and are installed on the phone |

Measured for the library:

- **Same answers as Python:** 411 of 411 queries (exact, damaged, one
  side, with and without colour, shape, size and kind) gave the same top
  five groups and scores.
- **Unit tests:** 9 pass.
- **Speed:** 2.5 ms per search and about 0.2 s to load the index, on a
  Linux x86 server. A phone was not measured.
- **Index file:** 18,777 rows, 2.5 MB as text, 0.6 MB compressed.

Checked on a Mac (Apple M3, macOS 27.2, Xcode 27.2, Swift 6.4.2), from the
same 2026-12-07 RxNorm release:

- **Build:** the package needed one fix. The `pillsearch` command's folder
  had the same name as `PillSearch` on a disk that ignores case, so its
  target is now `PillSearchCLI`. After that the package, `PillVision`,
  `pillread` and the `PillPoC` app all compile without warnings.
- **Same answers as Python:** 411 of 411 queries, as on Linux.
- **Unit tests:** 9 pass.
- **Speed:** 1.3 ms per search (`pillsearch bench`).
- **App in the iPhone simulator:** loads the bundled index. The first
  version, a typed form, showed acetaminophen 500 mg first for `L484`,
  white, oval (score 1.00), with the same five results and scores as the
  command line. The camera version below read a synthetic photo of a
  white oval printed `L484`, boxed the text in the right place, and gave
  the same shortlist. That shows the screen works, not that Vision reads
  real pills.
- **First real pill (iPhone 17e):** a 200 mg ibuprofen tablet, orange and
  round, under room light. Live reading gave `29`; with no colour or shape
  set, ibuprofen was sixth. One pill is not a result, but it is the case
  the shortlist exists for, and it led to the photo-and-note step below.
  The imprint is `44` over `291`. Live, Vision read one line per frame
  (`291`, or `44` misread as `1L`), never both, and the pill filled a
  small part of the frame. Searched as `44291` (either order), ibuprofen
  200 mg comes first even with colour set to red; RxNorm calls it brown.
  Hence the pooling of pieces across frames and the 2x zoom below.
- **Not yet checked:** Vision on a set of real pills (the notes below
  will record it), `pillread` on C3PI photos, and timing on a real iPhone
  (#287).

How the app uses Vision (changed 2026-12-08 from a typed form to a
camera screen with the readings drawn over it):

- One screen, the live back camera, no typing. A camera that switches to
  macro on its own is used where the phone has one, with focus kept near.
- About four frames a second go to Vision: language correction off, no
  lighting flatten. (`pillread` and the older photo path also try a grey
  high-contrast copy; the live path does not, to stay fast.) The camera
  starts at 2x the main camera, so the pill fills more of the frame from a
  distance it can focus at.
- Only text whose centre is inside the dashed square counts, so labels and
  packaging around the pill are ignored. The square stands in for a pill
  detector.
- Each piece of text is boxed and labelled over the picture with Vision's
  reading (of its top three) that best matches a real imprint: green when
  it clears the confidence threshold, yellow when not. Pieces are also
  tried joined, for imprints on two lines: pieces seen in the same frame,
  and every pair of pieces seen in the last two seconds, since Vision often
  reads one line per frame. On a tie the longer reading wins. Pooling
  takes each line's other candidates too, not only its best.
- The panel keeps a reading for five seconds after the last frame that
  supported it, instead of clearing when a frame misses.
- Second phone run: still one line at a time on `44`/`291`. Readings came
  and went faster than the shutter could be pressed, and the note sheet
  would not save with no reading. Now the sheet also lists the readings
  the camera saw in the ten seconds before the shutter (marked live; tap
  one to see its shortlist), Save works with no reading or choice, and a
  failed or slow still falls back to the last live frame.

Third phone run: six saved photos, read again on the Mac (2026-12-08).
The photos are sharp; the reader is the problem. Apple's text readers
(`VNRecognizeTextRequest`, the newer `RecognizeTextRequest` and
`RecognizeDocumentsRequest`) read one line of a stamped imprint at best,
whatever the crop, zoom, rotation or filter (contrast, unsharp, high-pass,
edges):

| Pill | Vision | On-device model (iOS/macOS 27) |
|---|---|---|
| `L484` (two photos) | `1484`, `184`, `484` | `L484`, `L484` |
| `44` over `291` (two photos) | `291`, nothing | `44;291`, `4 4;291` |
| `J` over `44` | nothing, `21 21` | `J;4 4` |
| `MINOXIDIL` round the edge, `2½` | nothing | `AMOXICILLIN 250 MG` (made up); tighter crop `NOXID;2 1/2` |

Apple's on-device foundation model takes images from iOS 27
(`Attachment(cgImage)` in a `LanguageModelSession`). Asked only to report
the marks, it read five of six in about a second each on the Mac, and its
readings put the right drug first (`44;291` → ibuprofen 200 mg; `J;44` →
trazodone 100 mg or fexofenadine 180 mg, which differ in shape and
colour). It also invented a drug name once, so it is one more candidate
matched against the index, never the answer on its own.

The app now asks the model about the photo (the guide square and its
middle) when the shutter is pressed, and about one live frame every two
seconds. Readings in the note sheet are marked model, photo or live. It
runs on the phone; nothing leaves it. Needs Apple Intelligence on; the
sheet says when the model was not used. Not yet timed on the phone.

Light from several directions (added 2026-12-08). A stamped imprint shows
only as shading, so one picture under one light loses strokes that face
the light. A hand-held 8 s video with a torch moved round an `L484`
tablet, combined on the Mac:

- Frames are aligned on the paper with Vision's homographic registration,
  neighbour to neighbour and chained to the middle frame, then once more
  straight to it. Registering far-apart frames directly fails on grid
  paper (it repeats, so frames snap to the wrong square), and registering
  on the pill's square alone drifted; the full width of the frame round the
  square works.
- Per pixel, the spread (85th minus 15th percentile) of each frame's local
  relief (frame minus its blur). Stroke walls are lit in some frames and in
  shadow in others; flat surface is not. Min and max, and uncalibrated
  photometric stereo (principal components of the shading), were worse.
- The spread image reads `L484` with Vision and with the model; 117 frames
  take 5.5 s on the Mac. `L484` was already readable in single frames, so
  this is not yet a test on the pills Vision fails.
- Prior art (docs/LIT_REVIEW.md): several lights are the known way to read
  stamped imprints in fixed pharmacy and factory machines, and a moving
  phone flash is used to image paintings; no handheld pill reader found.

Pictures from the library as well as the app's camera, front and back
(2026-12-08). On a stage of 1/4 inch graph paper on a tuna can, turned by
hand, the stage jiggled and white balance was hard to manage with the
app's camera, and the built-in Camera app already does focus, exposure,
zoom and stabilisation better. The app's camera stays (live readings,
zoom, focus, photo and record buttons); the library is a second source.
One test is now one pill with a front and a back, each from either
source. With both sides read, the note sheet also tries each of the top
three front readings joined to each of the top three back ones
(`front;back`), the form the index stores two-sided imprints in. Each
reading in the sheet and the record says which side it came from. The
record keeps `photo.jpg` (front) and `back.jpg`, and per side where the
pictures came from (`camera` or `library`), the camera settings, frames,
turn angles and readings. Tested in the simulator with two saved photos:
both sides read, the joined readings listed and saved.

Library pictures:

- The pill is found with Vision's objectness saliency on the middle frame
  (boxes over half the picture are dropped; the one nearest the centre is
  kept), standing in for the dashed square. It centred the pill in all six
  saved photos and in frames of the `L484` video.
- One or two photos: each is read on a square 1.4 times the pill, with
  Vision and the model (the model also on a tight square).
- A movie (ten frames a second, at most 90, longer side 1920) or three or
  more photos: frames are aligned on a band 3.5 times the pill (the paper
  round it is what registration needs), combined as above, and the relief,
  its inverse and a colour still are read with Vision; the relief, the
  aligned average and the still with the model. Frames whose turn jumps
  more than 4° from their neighbours' median are dropped (jiggle).
- The combining was rewritten to count values per pixel instead of
  sorting: the `L484` movie takes 3.8 s on the Mac in release and reads
  `L484`, 64 of 77 frames used. A debug build is about ten times slower,
  so phone builds use Release.
- In the simulator, picking the `L484` movie opened the note sheet with
  the relief; the model read `L484` and also `L43` (a real imprint, so it
  scored 1.00 too). On a tie the longer reading now comes first.
- Each record saves `angles` (each frame's turn from the middle frame,
  from the alignment), `media` (photo or movie, how many, pixel size),
  `photo.jpg` (the relief or the photo) and `mean.jpg`/`still.jpg` or
  `photo2.jpg`. With the phone and light still, the turn is the direction
  of the light relative to the pill, which a later calibrated photometric
  stereo could use.
- ARKit was not added: its pose is the phone's in the room; here the phone
  is still and the stage turns, and the turn comes from the paper anyway.
  The iPhone 17e has no LiDAR.
- Not yet run on the phone with the person's own Camera-app movies.

Camera froze after a match (reported 2026-12-08): the live picture
stopped and stayed stopped until the camera screen was closed. Likely
cause, found in the code: the camera screen's model started a camera
session in its initialiser, and SwiftUI builds that screen's view again
each time the screen under it redraws (keeping only the first model), so
each rebuild opened another session on the same camera and took it from
the one on screen. The camera now starts when the screen appears, once.
It also restarts itself after an interruption or error and shows why it
stopped (another session, heat, background). Confirmed on the
phone: no freeze after a match.

Overhead USB camera (2026-12-08): an EMEET PIXY webcam hangs straight
down over the stage, which now holds four pills and a printed square
marker. `pixygrab` saves its frames on the Mac; `pixyread` reads each pill
in them. Frames are 1920x1080 (the camera offers 4K; not yet reached from
AVFoundation), so a pill is 130 to 300 pixels across.

- Brown round `44` over `291`: the model read `44; 291` → ibuprofen
  200 mg, brown, round (1.00). Right.
- White oblong `L484`: the model read `1484` (L as 1) → acetaminophen
  500 mg (0.95) in the first frame; in the second, readings of noise
  scored higher. Not reliable.
- White round `J` over `44`: `1; 44` and `44`, which match other drugs.
- Small white `par 25x`: nothing usable.

Short readings (`44`, `25`) match many imprints at 1.00, so `pixyread`
prefers the longer reading on a tie, as the app does; they still beat
longer partial readings. The model reader moved into `PillVision` so the
app and the Mac tools share it. Next: 4K frames, finding the pills in
the frame instead of typed boxes, and the PIXY's pan: pointing straight
down, panning turns the picture round the stage like turning the stage,
without the jiggle (USB camera controls, not in AVFoundation). A USB
LED ring round the stage, lit one segment at a time, would move the light
instead (options gathered, nothing bought).

Fourth phone run, with the app's camera (four tests, 2026-12-08):

- `J` over `44`, photo: the model read `J; 44`; trazodone 100 mg, the
  right drug, was second to fexofenadine 180 mg (same imprint; colour and
  shape were not set).
- Recording with the stage turned about ±30°: lining up failed (the
  aligned average shows the grid at many angles). Graph paper repeats, so
  a large turn lets frames snap to the wrong square. Recordings now
  advise about 20° either way; registering on whole frames, or marks on
  the stage that do not repeat, would allow more.
- A smaller turn of the same pill: strokes show in the relief but were
  not read.
- `MINOXIDIL` round the edge, `2½`, photo at 5x: nothing read in the
  camera's fixed square; the same photo through the library path (square
  round the pill it finds) gave `NOXID; 2½` from the model, which matches
  no imprint well (0.45).
- So the camera's photo now uses the pill finder too: it looks in the
  guide square grown 1.8 times, then reads a square 1.4 times the pill
  (Vision and the model) and a tight one (model), plus the model on the
  guide square as before. The note shows the pill square; the whole frame
  is saved as `frame.jpg`. On the Mac, the same crop found the pill in all
  nine camera photos saved so far, the 5x `MINOXIDIL` one included.
  Not yet tried on the phone.

Recording tests (added 2026-12-08, for the 20 real pills #287 asks for):

- A sheet shows what Vision read, colour and shape pickers, and a top-ten
  shortlist (the live panel shows five). The person taps the right drug or
  "Not in the list" and writes a note: what the pill is, the light,
  anything odd.
- Saved on the phone only, in the app's Documents folder, one folder per
  test with `photo.jpg` and `record.json` (readings and scores, shortlist
  with DailyMed set IDs, the place of the right drug, the note, the index
  file). Visible in the Files app and Finder for copying to a Mac. The list
  in the app tallies first place, top five, and not in the list.
- These are test photos of the tester's own pills, not patient data.
- The app carries no safety notice or Poison Control number: it is a
  proof of concept for the team, not for the public.

Whether Vision reads real imprints at all is still the open question
(#278). This app is the tool for answering it.

## Are there images to train or test with?

Yes for testing how well imprints can be read; not enough for training a
model that recognises today's pills by sight. Measured 2026-12-09 from the
metadata of NLM's C3PI image set (`c3pi_stats.py`; 125 MB of XML, the
photos themselves were not downloaded):

| What | Count |
|---|---|
| Images in total | 133,774, of 4,824 products, taken 2009 to 2018 |
| Consumer-grade photos (phones and cheap cameras, mixed lighting) | 43,544, of which 40,882 are JPEGs (117 GB) |
| Products with consumer-grade photos | 2,362, with a median of 16 photos each |
| Reference photos (studio, segmented) | 41,330 PNGs (139 GB), plus 10,334 camera raw files |
| NIH challenge set | 4,408 JPEGs (2.2 GB) |

Every image carries the true imprint, whether it is printed or debossed,
colour, shape and size. The consumer-grade photos also carry NLM's own
rating of how legible the imprint is:

| Rating | Photos |
|---|---|
| Clear | 13,040 |
| Partial | 16,595 |
| Cannot identify | 9,049 |
| Not rated | 4,860 |

78% of the consumer-grade photos are of debossed imprints, the hard case.

How much of today's index the images cover:

| Of the current RxNorm index | Has a C3PI image |
|---|---|
| Distinct appearances | 1,885 of 18,409 (10.2%) |
| Ingredient-and-strength groups | 1,099 of 3,717 (29.6%) |
| Over-the-counter groups | 18 of 356 (5.1%) |
| C3PI products still listed today | 1,923 of 4,824 (39.9%) |

What follows:

- **Reading imprints can be tested now, without physical pills.** A photo
  of a 2012 tablet tests text recognition as well as a photo of a current
  one. `c3pi_sample.py` downloads a sample balanced across printed and
  debossed and across NLM's three ratings; `pillread` (macOS) runs Apple
  Vision over it and reports exact reads, partial reads and whether the
  true imprint reaches the top five after matching against the index. The
  ratings give a human baseline: a photo NLM rated "cannot identify" is
  not a fair failure.
- **A model that recognises pills by sight would miss most of today's
  products**, above all over-the-counter ones (5%). That supports the
  design here: read the imprint, then look it up in current data.
- **The gap is where contributed photos have value** (#279): current
  products, over-the-counter pills, and counterfeits.
- Licence terms for C3PI are still *unverified*; treat the photos as for
  evaluation only and do not redistribute them.

In the one photo viewed, the pill fills about a sixth of the frame width,
so `pillread` has a `--crop` option to keep the centre of the picture.

## Can the data be used in a free app?

Read at the source on 2026-12-09. This is a reading of NLM's published
terms, not legal advice; NLM itself says it gives none.

The app (named Pill-Z from 2026-12-09) bundles one thing: an index built
from RxNorm Current Prescribable Content.

| Question | What NLM says |
|---|---|
| Is a licence needed? | No. "The National Library of Medicine provides this subset without any licensing restrictions." "No license required; public domain." |
| What is in it? | RxNorm's own names and codes, and the FDA structured product label data (`MTHSPL`), which is where imprint, colour, shape and size come from. No proprietary sources; those are only in the full release, which needs a UMLS licence and is not used here |
| May it be redistributed in a product? | Yes. "Public domain information may be freely distributed and copied within and outside the U.S." Nothing in the terms separates free from paid products |

What NLM asks in return (RxNorm Terms of Service):

- Carry this statement: "This product uses publicly available data
  courtesy of the U.S. National Library of Medicine (NLM), National
  Institutes of Health, Department of Health and Human Services; NLM is
  not responsible for the product and does not endorse or recommend this
  or any other product." It is now on the app's first screen.
- Do not use the NLM name or logo with the app, or imply that NLM
  endorses it.
- Keep the redistributed data current, or "make known in a clear and
  conspicuous manner" that it may not be the most current. The app says
  so; it should also show the release date of its index, and be rebuilt
  when RxNorm updates (monthly).

Points the terms do not settle:

- **Label content comes from manufacturers.** NLM's copyright page warns
  that its sites also hold non-government material that may be
  copyrighted. The app uses facts from the labels (imprint, colour,
  shape, size, strength, labeler), not label text or pictures, and links
  to DailyMed for the label itself. Do not copy label text or images
  into the app without checking further.
- **Brand names are trade marks.** Showing "Tylenol" as the name of a
  product is ordinary reference use. Do not use brand names or logos in
  the app's icon, name or store listing.
- **Accuracy is not warranted.** DailyMed notes that "in use" labelling
  "may not have been verified by FDA" and that NLM does not review label
  content. The app needs its own notice that appearance does not confirm
  contents.
- **C3PI photos are not covered by any of this.** Their licence is still
  unverified; they are used for testing only and are not in the app.
- **An online reader for older phones** (proposed 2026-12-09, for phones
  without the on-device model) is a different question: it is about the
  service's terms and about a photo leaving the phone, not about this
  data.

Sources: <https://www.nlm.nih.gov/research/umls/rxnorm/docs/prescribe.html>,
<https://www.nlm.nih.gov/research/umls/rxnorm/docs/termsofservice.html>,
<https://www.nlm.nih.gov/web_policies.html>,
<https://dailymed.nlm.nih.gov/dailymed/about-dailymed.cfm>.

## Limits

- No physical pills and no photos. The damaged imprints are simulated; how
  people and text recognition really misread imprints is not measured
  (#278).
- The tests draw from the index, so they cannot show what the index is
  missing. Coverage against DailyMed is still open (#273).
- Dietary supplements and vitamins are almost absent (228 "other"
  products), and they are common in a household.
- The colour and shape entered in the tests are the label's own values. A
  person may call a caplet "oval" where the label says "capsule"; the
  search treats near shapes as close, but that is not measured.
- Appearance does not confirm contents. Counterfeits imitate real
  imprints.
- Proof of concept code: no tests, no error handling to speak of.

## Next

1. Build the iPhone app on a Mac, fix what does not compile, and try it on
   real pills from a medicine cabinet. Record what Vision reads and what
   the shortlist shows, including misses.
2. Add the one-month DailyMed comparison (#273).
3. Carry the scoring findings into #275 before it is specified.

How to run: [spikes/pill-poc/README.md](../../spikes/pill-poc/README.md).
Source: National Library of Medicine (RxNorm, DailyMed).
