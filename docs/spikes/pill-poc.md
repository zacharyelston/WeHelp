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
| Exact | nothing | 1,000 | 85.5% | 98.1% |
| Exact | colour, shape | 1,000 | 95.0% | 99.9% |
| Exact | colour, shape, size | 1,000 | 96.6% | 100.0% |
| One character misread | nothing | 865 | 75.6% | 91.4% |
| One character misread | colour, shape | 865 | 92.5% | 99.9% |
| One character misread | colour, shape, size | 865 | 96.0% | 100.0% |
| One character missing | nothing | 796 | 37.3% | 63.9% |
| One character missing | colour, shape | 796 | 58.5% | 85.8% |
| One character missing | colour, shape, size | 796 | 72.4% | 94.7% |
| One side only | nothing | 329 | 21.6% | 63.8% |
| One side only | colour, shape | 329 | 64.4% | 97.0% |
| One side only | colour, shape, size | 329 | 79.0% | 98.2% |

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

1. Try it on real pills from a medicine cabinet with the web form, and
   record misses.
2. Add the one-month DailyMed comparison (#273).
3. Carry the scoring findings into #275 before it is specified.

How to run: [spikes/pill-poc/README.md](../../spikes/pill-poc/README.md).
Source: National Library of Medicine (RxNorm, DailyMed).
