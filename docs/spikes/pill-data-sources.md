# Pill identification: data sources, first look

Issues #273 and #274 (epic #281). Date: 2026-12-08. Code:
`spikes/pill-data/probe.py` (throwaway; Python standard library only).

This is a first look, not the full probe #273 asks for. It checks which
public sources carry pill appearance data, how large they are, and on what
terms. Figures marked *measured* come from files downloaded on the date
above; the rest are as stated by the source.

## Summary

- **RxNorm's Current Prescribable Content looks like the better starting
  point than DailyMed bulk labels.** One 75 MB file, no licence or login,
  already carries imprint, colour, shape, size, score, NDC and DEA schedule
  for about 50,000 solid-form products.
- **DailyMed labels carry the same fields** (it is where RxNorm gets them),
  but as about 50 GB of zips for human Rx and OTC, most of it images of
  packaging.
- **Pill photos are the gap.** In the one-day DailyMed sample, 6 of 236
  solid oral labels had a labeler-submitted pill image. The public image
  set (C3PI) has been frozen since 2018.

## Sources to acquire

| Source | What it gives | Size | Updated | Terms | Status |
|---|---|---|---|---|---|
| RxNorm Current Prescribable Content (NLM) | Imprint, colour, shape, size, score, NDC, DEA schedule, labeler, marketing status, SPL set ID, per product | 75 MB zip, 516 MB unpacked | Monthly, with weekly updates | No licence required; public domain, acknowledge NLM | **Acquire first** |
| DailyMed SPL bulk labels (NLM) | The source labels: the same appearance fields, plus label text and images | Human Rx 16.9 GB (55,211 files); OTC 33.2 GB (89,748 files); daily, weekly and monthly update files | Daily | US government work; "Source: National Library of Medicine" | Acquire a monthly file for #273; full set only if RxNorm proves incomplete |
| DailyMed mapping files | SPL set ID to RxNorm concept (469,556 rows); set ID to zip file and title (159,093 labels) | 7 MB each | Daily | As above | Acquire; small |
| openFDA NDC file (FDA) | Product, labeler, dosage form, DEA schedule, marketing dates; no appearance | 27 MB zip, 138,906 products | Daily | CC0 | Acquire as a cross-check on DEA schedule |
| FDA NSDE file | NDC11, dosage form, marketing start and end dates; no appearance, no DEA schedule | 22 MB zip, 674,857 rows | Daily | FDA | Optional: tells whether a product is still marketed |
| NLM C3PI image set | Reference and consumer-grade pill photos with XML metadata | 110 disc folders; total size not measured | Frozen (2018) | ODbL (*unverified* here) | Acquire later, for evaluation only (#278) |
| ePillID benchmark | 13k images, 4,902 pill types | Not measured | Static | *Unverified*: the repository could not be reached from this environment | Later, for evaluation only |
| DEA counterfeit pill reports | Imprints commonly counterfeited | Web pages | Irregular | *Unverified*: the page refused the request | Needed for the warning list in #275 |

## What was measured

### RxNorm Current Prescribable Content, 2026-12-07 release

File `RxNorm_full_prescribe_12072026.zip`; its MD5 matched the published
checksum. Appearance data is in `rrf/RXNSAT.RRF`, source `MTHSPL`.

| Count | Value |
|---|---|
| Product entries with any of the attributes below | 106,434 |
| Of those, with an imprint, shape or size (taken as solid forms) | 50,308 |
| Distinct imprint strings | 15,038 |

Share of the 50,308 solid-form entries carrying each field:

| Field | Entries | Share |
|---|---|---|
| Imprint | 48,966 | 97.3% |
| Colour | 50,058 | 99.5% |
| Shape | 50,197 | 99.8% |
| Size | 49,876 | 99.1% |
| Score | 49,491 | 98.4% |
| NDC | 49,274 | 97.9% |
| DEA schedule | 4,411 | 8.8% |

DEA schedule is expected only on controlled substances, so 8.8% is not a
coverage gap by itself. Imprints with several parts are joined with
semicolons (for example `WATSON;405`), so search needs to normalise them.

NLM describes the subset as an approximation of prescription drugs
currently marketed in the US, plus many over-the-counter drugs.

### DailyMed daily update, 2026-12-07

File `dm_spl_daily_update_12072026.zip`, 570 labels, of which 236 were
human prescription or OTC labels with a tablet or capsule form.

| Field in the label XML | Labels | Share |
|---|---|---|
| Imprint | 232 | 98.3% |
| Colour, shape, size, score | 236 | 100% |
| More than one imprint entry (several strengths on one label) | 71 | 30.1% |
| Labeler-submitted pill image (`SPLIMAGE`) | 6 | 2.5% |

Unpacked, the file is 309 MB, of which 53 MB (17%) is XML and the rest is
images, mostly packaging and label artwork.

### Terms, read at the source

- NLM: US government works on NLM sites may be freely used in the US; NLM
  asks for "Courtesy of the National Library of Medicine" or "Source:
  National Library of Medicine".
- RxNorm: the Current Prescribable Content needs no licence. The full
  RxNorm release needs a free UMLS licence and includes proprietary
  sources; this work does not need it.
- openFDA: CC0. Its own disclaimer says not to rely on it for decisions
  about medical care.

## Limits of this first look

- One day of DailyMed updates is a small sample, weighted towards new and
  revised labels. #273 still needs a monthly file.
- RxNorm's coverage was not compared with DailyMed's product by product.
  Which products DailyMed has that the prescribable subset lacks is the
  main open question.
- "Solid form" was inferred from the presence of shape, size or imprint,
  not from dosage form.
- Counts are of RxNorm entries, which can list one product once per
  labeler.
- Nothing here tests search quality or image usefulness.

## Recommendation

1. Build the first index (#274) from RxNorm Current Prescribable Content.
   At 75 MB it could be loaded on the Back Office directly, which removes
   the need for a central build step and most of the 50 GB concern.
2. Keep DailyMed as the reference and for the label link shown with each
   candidate. In #273, compare one monthly DailyMed file with RxNorm to
   find what RxNorm misses.
3. Use the openFDA NDC file to cross-check DEA schedule.
4. Treat pill photos as something users will have to contribute (#279);
   public sources will not supply them.

## Reproduce

```
curl -L -o dl/rxnorm.zip   https://download.nlm.nih.gov/rxnorm/RxNorm_full_prescribe_12072026.zip
curl -L -o dl/daily.zip    https://dailymed-data.nlm.nih.gov/public-release-files/dm_spl_daily_update_12072026.zip
curl -L -o dl/nsde.zip     https://download.open.fda.gov/Comprehensive_NDC_SPL_Data_Elements_File.zip
curl -L -o dl/dm_rxmap.zip https://dailymed-data.nlm.nih.gov/public-release-files/rxnorm_mappings.zip
curl -L -o dl/dm_meta.zip  https://dailymed-data.nlm.nih.gov/public-release-files/dm_spl_zip_files_meta_data.zip
python3 spikes/pill-data/probe.py dl
```

Dated file names change with each release; take current ones from the
source pages below. Downloads are not committed.

## Sources

- https://www.nlm.nih.gov/research/umls/rxnorm/docs/rxnormfiles.html
- https://www.nlm.nih.gov/research/umls/rxnorm/docs/prescribe.html
- https://www.nlm.nih.gov/research/umls/rxnorm/docs/termsofservice.html
- https://dailymed.nlm.nih.gov/dailymed/spl-resources-all-drug-labels.cfm
- https://dailymed.nlm.nih.gov/dailymed/app-support-mapping-files.cfm
- https://www.nlm.nih.gov/web_policies.html
- https://open.fda.gov/license/
- https://api.fda.gov/download.json
- https://www.fda.gov/industry/structured-product-labeling-resources/nsde
- https://data.lhncbc.nlm.nih.gov/public/Pills/index.html
