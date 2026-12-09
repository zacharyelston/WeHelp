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

Choose your team under Signing, then run on an iPhone (the simulator has no
camera, but "Choose a photo" works there). Type an imprint, or take a photo
and move and scale it until the pill fills the square. The app suggests what
Vision read; correct it against the pill.

**The app has not been compiled or run.** It was written without a Mac.
The search library it uses is tested (2b); the screens and the Vision code
are not. Expect to fix small build errors.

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
matching against the index. Try several `--crop` values. **`pillread` has
not been compiled or run**; it needs macOS.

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
| `ios/` | `PillPoC` app: form, photo input, Vision reading |

Source: National Library of Medicine (RxNorm, DailyMed).
