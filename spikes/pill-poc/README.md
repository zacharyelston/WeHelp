# Pill search proof of concept

Throwaway code for epic #281. It answers one question: given what is
printed on a pill, its colour and its shape, can public data return the
right drug in a short list? Results and limits are in
[docs/spikes/pill-poc.md](../../docs/spikes/pill-poc.md).

Python 3 standard library only. Nothing here is used by `wehelpd` or the
app, and it is not for clinical use.

## Run it

1. Download RxNorm Current Prescribable Content (about 75 MB, no login)
   from <https://www.nlm.nih.gov/research/umls/rxnorm/docs/rxnormfiles.html>.
2. Build the index (about 3 seconds, 11 MB):

   ```
   python3 build_index.py RxNorm_full_prescribe_MMDDYYYY.zip pills.sqlite
   ```

3. Search from the command line:

   ```
   python3 pillsearch.py pills.sqlite "L484" --color white --shape oval
   ```

4. Or use the one-page form at <http://127.0.0.1:8770>:

   ```
   python3 serve.py pills.sqlite
   ```

   Add `--host 0.0.0.0` to try it from a phone on the same network.

5. Reproduce the evaluation (about 2 minutes for 1,000 products):

   ```
   python3 evaluate.py pills.sqlite --sample 1000
   ```

## Files

| File | Purpose |
|---|---|
| `build_index.py` | RxNorm zip to a SQLite table of solid-form products |
| `pillsearch.py` | Imprint normalisation, similarity scoring, grouping, the shortlist |
| `evaluate.py` | Ambiguity counts, damaged-imprint tests, a household list |
| `serve.py` | Local web form |
| `compact.py` | Measures how small an on-device index would be (`compact.py pills.sqlite compact.sqlite`) |

Source: National Library of Medicine (RxNorm, DailyMed).
