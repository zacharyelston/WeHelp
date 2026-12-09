# Lit review — prior art per feature

Every `needs-spec` issue starts here: survey what exists before designing.
Verdicts: **adopt** (depend on it), **reference** (steal the design),
**skip** (hand-roll — nothing good exists).

## V1 specification completion (owner-approved direction, 2026-11-16)

These are implementation targets, not claims that the controls already ship.
The linked GitHub issues carry acceptance criteria and verification. New
specifications go through `spec-review` before `agent-ready`.

| Prior art | Verdict and application |
|---|---|
| [Apple App Attest validation](https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server) | **adopt** for new field enrollments (#11). The phone obtains attestation; the Back Office validates it against Apple's root and its own one-time challenge. Existing enrolled devices do not depend on Apple being reachable for ordinary sessions. Apple's optional fraud-metric request is separate. No third-party Go verifier is selected by this spec; dependency review must precede adopting one. |
| [Apple associated domains](https://developer.apple.com/documentation/xcode/supporting-associated-domains) | **adopt** for company-owned practice hostnames (#5). Requires both AASA and app entitlements/URL handling. Public URLs navigate only; they cannot install office keys or enroll a device. |
| [Apple Keychain user presence](https://developer.apple.com/documentation/localauthentication/accessing-keychain-items-with-face-id-or-touch-id) | **adopt** for device credentials (#163). Use passcode-required device-only accessibility and user presence, with a bounded authentication context rather than an interactive prompt for every HTTP request. Store no patient names in account preferences (#164). |
| [NIST SP 800-63B-4](https://pages.nist.gov/800-63-4/sp800-63b.html) | **reference** for local staff/console lifecycle (#162): a local common/compromised-password blocklist, no arbitrary periodic password changes, documented operator-assisted recovery and session revocation. This is not a claim of a certified authentication assurance level. No external identity service or per-password network query in V1. |
| [RFC 5425 section 6.3](https://www.rfc-editor.org/rfc/rfc5425.html#section-6.3), [OTLP delivery semantics](https://opentelemetry.io/docs/specs/otlp/) | **reference** for #56. Syslog/TLS has no application acknowledgment; OTLP retries can duplicate and partial acceptance needs explicit handling. Separate privacy-safe event export, source-chain anchors, durable destination receipts and verification guarantees. Do not describe an identifier-only projection as full recomputation of the source hash: the current hash includes canonical detail. |
| [Alloy Docker deployment](https://grafana.com/docs/alloy/latest/set-up/install/docker/), [Unix exporter](https://grafana.com/docs/alloy/latest/reference/components/prometheus/prometheus.exporter.unix/) | **adopt** existing Alloy/OTel direction (#53–#57, #63), with native macOS host measurements distinguished from Linux VM/container measurements. No new monitoring platform. #58's corporate multi-tenant PoC is deferred beyond V1. |
| Existing Flyway migrations, demo seed, backup/restore and `doctor` | **reference/reuse** for #190, #169 and #45–#47. Rebuild only a positively identified demo database; re-pair demo phones; retain office keys/Registry enrollment. FileVault already has a host-side doctor check; continuous status is a separate target. No mutation of applied migrations or append-only audit rows. |

Primary references above were checked on 2026-11-16. No new library version is
selected here. When an implementation adds or upgrades a dependency, record
its release/activity, advisory and licence review in the implementing PR.

## Messaging / memos / check-ins (#2, #10)

| Candidate | Verdict |
|---|---|
| Open mHealth (IEEE 1752 schemas) | **reference** — align `messages.metadata` schema names to OMH for check-ins (weight, BP, diet); makes FHIR Observation mapping near-free later |
| Medplum (TS, headless EHR) | **reference** — architecture patterns: resource-based API, subscriptions for notifications |
| Go messaging libs | **skip** — none fit; it's CRUD + our audit tx, hand-roll is correct |

## Scheduling + reminders (#7, #8)

| Candidate | Verdict |
|---|---|
| **riverqueue/river** | **adopt** — Postgres-backed job queue, pgx driver, *transactional enqueue* (job inserts inside our existing tx, alongside `audit.Record`), scheduled + periodic + unique jobs, active (v0.44, 2026). Kills the "polling goroutine" plan for reminders — enqueue a scheduled job per reminder instead. MPL-2.0. **Not used for #19:** River brings its own schema migrations next to Flyway, and at ~500 patients a one-minute poll with an idempotency key (`reminders_sent`), written in the same transaction as the message and audit event, gives the same guarantees. Revisit if jobs outgrow reminders. |
| emersion/go-webdav | **note only** — CalDAV if we ever sync clinic calendars |

## Auth → SSO (#18)

| Candidate | Verdict |
|---|---|
| coreos/go-oidc/v3 | **adopt** — the maintained OIDC client lib for verifying IdP tokens |
| **zitadel/zitadel** | **reference/adopt** — open-source IdP written in Go + Postgres. Option for on-prem installs with no corporate IdP, and a self-host answer to "who is the IdP" |
| keycloak/authentik | reference — non-Go but the standard self-host IdPs; we interoperate via OIDC regardless |

## Ledger / accounting (#12, M4)

| Candidate | Verdict |
|---|---|
| formancehq/ledger | **reference** — production open-source double-entry ledger in Go; study its posting model and commit conventions |
| tigerbeetle | **reference** — safety-first accounting DB (Zig); its correctness docs are the bar for our ledger tests |
| immudb | **reference** — Go immutable DB with Merkle proofs; if our hash chain ever needs to graduate to cryptographic proofs, this is the path |

## Audit trail (#13)

| Candidate | Verdict |
|---|---|
| immudb, google/trillian | **reference** — both prove we chose the right family of design (append-only + chained hashes); ours stays hand-rolled until scale demands otherwise |

## Push notifications (#9, now sent by the Relay: #7)

| Candidate | Verdict |
|---|---|
| sideshow/apns2 | **reference; prefer hand-rolling** (spike S3, docs/spikes/S3.md). It works, but the last release is Oct 2024 and it pins a 2022 `golang.org/x/net` with known vulnerabilities, so using it means dependency overrides. A hand-rolled HTTP/2 POST with an ES256 JWT is ~100 lines with no extra dependencies |
| Firebase/Expo push | skip — third-party PHI routing, no |

## FHIR (#16)

| Candidate | Verdict |
|---|---|
| samply/golang-fhir-models | **dead** — v0.3.2 Dec 2022 |
| google/fhir Go module | **dead** — v0.7.4 Aug 2022; CMSgov/bcda-app removed it over Snyk vuln flags |
| hand-rolled R4 structs | **adopt** — minimal Patient/Observation/Appointment structs + `encoding/json`; the bcda-app precedent. Re-evaluate libs if resource surface grows |

## API contract (#4)

| Candidate | Verdict |
|---|---|
| oapi-codegen/oapi-codegen | **evaluate** — spec-first codegen for chi; alternatively keep hand-written handlers + spec as documentation, generate the Swift client from the spec later |

## V1 secure channel: Back Office ↔ Relay ↔ phone (V1-M1, V1-M2)

Requirement: the Relay connects phones to their office without being able to
read or impersonate it. The office opens only outbound connections. See
ARCHITECTURE.md, "Connections".

| Candidate | Verdict |
|---|---|
| golang.org/x/crypto/ssh | **adopt**: office ↔ Relay transport. Key auth, host-key pinning and custom channel types are all in the standard Go extended library, with no new protocol to invent or audit |
| iOS 17 `ProxyConfiguration` (HTTP `CONNECT`, Network framework) | **adopt** (confirmed by spike S1, docs/spikes/S1.md): `URLSession` reaches the Relay as a TLS `CONNECT` proxy with a pinned relay key; the inner TLS stays end to end |
| `URLSession` delegate key pinning | **adopt**, with a scoped ATS exception: S1 showed default ATS rejects a pinned self-signed office cert even when the delegate anchors trust. V1 keeps one exception for the reserved `*.wehelp.invalid` office names (TLS 1.3 still required; the pin still fails closed). Network.framework for the inner TLS is the fallback if audit challenges it |
| Tailscale Funnel | **reference**: an edge that routes without terminating TLS. Same principle |
| frp, yamux, SNI-passthrough routing | **superseded** by SSH + `CONNECT` (fewer moving parts; no public DNS or certificates per office) |
| Cloudflare Tunnel, ngrok default edges | **skip**: they terminate TLS at a third party, which would see PHI |
| modernc.org/sqlite | **adopt** for push tokens (#7), pure Go, single file. Not needed for the office list: the Relay caches the signed envelope as one file and re-verifies it on load (#4) |

## Registry: control plane for practices and Relays (V1-M2, V1-M3)

| Candidate | Verdict |
|---|---|
| Tailscale coordination server | **reference**: a control plane that hands out signed peer lists while the data plane never depends on it being up. That's the same split as Registry and Relay |
| The Update Framework (TUF) | **reference**: signed metadata with version numbers to block rollback and freeze attacks. We borrow the rules (signature, monotonic version, cache last good), not the full framework |
| `crypto/ed25519` (Go standard library) | **adopt**: signs office lists; no dependency |
| SSH certificates (Registry as an SSH CA for office keys) | **evaluate later**: would replace key lists with signed certs, but revocation still needs a list, so V1 keeps the signed list |
| Hardware-backed signing (cloud KMS or a YubiHSM) | **evaluate before multi-practice field use**: keeps the signing key off disk |

## V1 identity and staff auth (V1-M2)

| Candidate | Verdict |
|---|---|
| CryptoKit `SecureEnclave.P256` | **adopt** (built in the PoC): the device key is the patient credential |
| `LocalAuthentication` (Face ID or passcode) | **adopt**: unlocks the app; patients have no password in V1 |
| rsc.io/qr | **adopt** (#37): QR code PNGs for Pair phone, generated by the Back Office. Tiny, pure Go, no dependencies, stable API |
| VisionKit `DataScannerViewController` | **adopt** (#37): the app's QR scanner, built into iOS 16+ with no third-party code |
| pquerna/otp | **adopt**: TOTP for staff sign-in. Small, widely used |
| Apple App Attest | **evaluate** (#11): proves the genuine app at enrollment |
| A local breached-password list (HIBP-style hashes) | **evaluate**: staff password screening without an outbound call |
| Staff invites (#100): admin issues a set-up link, the person sets their own password | **adopt, built in-house**. This is the usual pattern (GitLab, Grafana and Keycloak "required actions"; OWASP ASVS V2.5 and NIST SP 800-63B §6 on initial secrets): a random, single-use, short-lived token, stored hashed, never a password the admin chooses. Our own: 32 random bytes in the URL fragment (kept out of logs and Referer), SHA-256 stored, 24 h, one live invite per account. It leads into the existing TOTP enrollment (#38). A library (Keycloak, Ory Kratos) would be new infrastructure for one form |

## V1 telehealth (V1-M4)

| Candidate | Verdict |
|---|---|
| WebRTC 1:1, DTLS-SRTP end to end | **adopt**: for two parties, peer-to-peer media through TURN is already end-to-end encrypted; no SFU needed |
| pion/turn | **adopt** (confirmed in S2): relay-only 1:1 calls worked, and two calls cost about 6% of one core and 14 MB. Add a quota, a peer `PermissionHandler` and TURN over TLS on 443. See [spikes/S2.md](spikes/S2.md) |
| WebRTC iOS framework (Google's build via a SwiftPM package) | **adopt** (S2): `stasel/WebRTC` 157.0.0, BSD-3, about 12 MB installed and 5.5 MB to download, roughly monthly releases. Pin it, mirror it, and update every quarter. See [spikes/S2.md](spikes/S2.md) |
| LiveKit, SFU + SFrame | **reference**: only needed for group visits, which are post-V1 |

## Practice website, library and store (V1-M5, #5, #97)

Requirement: staff build a small public site in the Back Office (about us,
bios, services, how to get the app and join, a library of podcast links and
PDFs, and a supply catalogue) and the Relay serves it. Patients order
supplies in the app. Orders are patient data, so they stay in the Back
Office and never pass through the public site.

| Candidate | Verdict |
|---|---|
| Go `html/template` + `embed` | **adopt**: renders the pages in the Back Office with contextual escaping; no build step, no dependency |
| `archive/tar` streamed over a new SSH channel type (`wehelp-site`) | **adopt**: the bundle rides the office's existing authenticated connection, so the Relay binds it to the office ID with no extra signing scheme. SSH global requests are capped at one 256 KB packet, too small for PDFs, so a channel is used instead |
| Hugo, Jekyll, other static site generators | **reference**: the right shape (templates plus content to static files), but a second toolchain for a site of five pages |
| Hosted site builders (Squarespace, Wix), WordPress | **skip**: a third party or a dynamic CMS per practice, with logins and plugins to secure |
| Content-Security-Policy `default-src 'none'` with no scripts | **adopt**: the Relay serves every site file with it, and refuses HTML with `<script`, so a site can't run code or call out |
| Shopify, WooCommerce, Stripe Checkout | **skip for V1**: payment is out of scope ("pay at pickup or by invoice"), and an order is patient data that must stay in the Back Office |
| Podcast RSS feeds and embedded players | **skip**: plain external links. Embedding a player means third-party scripts and trackers on the practice site |
| iOS QuickLook (`quickLookPreview`) | **adopt**: shows library PDFs that the app fetched through its pinned tunnel |
| Blog posts in Hugo/Jekyll (front matter with a date, drafts, future posts held back) | **adopt the model** for the practice blog (#121): title, plain-text body, optional image, a publish time, and a draft flag. Rendered by the same `html/template` pages. No Markdown or HTML in posts, so nothing needs sanitising |
| WordPress or Ghost scheduled publishing | **reference**: "future" posts go live by themselves. Ours: a once-a-minute check in the Back Office republishes the static site when a scheduled post comes due |
| RSS/Atom feed for the blog | **skip for now**: easy to add later as one more static file; nothing asks for it yet |

## V1 operations (V1-M6)

| Candidate | Verdict |
|---|---|
| filippo.io/age | **adopt**: encrypted nightly backups to the practice owner's key |
| govulncheck, staticcheck | **adopt**: CI security and correctness checks |
| OWASP ASVS 4.0 L2, MASVS L2 | **adopt** as the audit checklists (SECURITY.md) |

## Observability and audit export (OBSERVABILITY.md)

| Candidate | Verdict |
|---|---|
| Grafana Alloy | **adopt**: the per-host collector. Already used in the owner's hydra-aks and hydra-host projects, including a syslog listener and Loki pipelines with low-cardinality labels and structured metadata |
| Grafana + Loki + Prometheus | **adopt** for dashboards (optional profile). Each is a single container; Loki takes logs and Prometheus metrics |
| Mimir, Tempo | **skip for V1**: Mimir is sized for far more metrics than an office; traces are optional and can be added later through Alloy without app changes |
| go.opentelemetry.io/otel (SDK + otelhttp) | **adopt**: metrics and traces from `wehelpd` and `wehelp-relay` over OTLP to the local Alloy |
| Syslog RFC 5424 over TLS (RFC 5425) | **adopt** for audit export to SIEMs. Confirm in the PoC whether Alloy's `otelcol.exporter.syslog` covers it, or whether the Back Office writes syslog itself |
| Grafana Cloud | **evaluate** in the Cloud Dashboards PoC against a self-run VPS stack: cost per office, tenancy, retention, BAA availability |
| Docker Compose profiles and resource limits | **adopt**: dashboards are an opt-in profile with CPU and memory caps |

## Local model runtimes (post-V1 agent, #83)

Requirement: run a language model on the Back Office (Apple silicon, macOS)
with no network path, no telemetry, a local socket API, and structured
output, so patient data never leaves the box. See
[LOCAL_AGENT.md](LOCAL_AGENT.md). Verdicts are provisional until #83.

| Candidate | Verdict |
|---|---|
| llama.cpp (`llama-server`) | **evaluate first**: C/C++, MIT, Metal acceleration, GGUF quantised models, an HTTP server that can bind to a Unix socket or loopback, and grammar or JSON-schema constrained output for typed tool calls. Few dependencies, so it is easy to pin and audit. Fast-moving: pin a release and update on a schedule |
| MLX / `mlx-lm` (Apple) | **evaluate**: MIT, built for Apple silicon's unified memory, often the fastest on Macs. Python runtime and dependencies to pin; its server is simpler than llama.cpp's |
| Ollama | **reference, likely skip**: convenient wrapper around llama.cpp, but by default it listens on TCP and pulls models from its own registry. Usable only with both locked down, which removes most of its value |
| Apple Foundation Models framework | **evaluate for small tasks**: Apple's on-device model, no network, Swift API. Small model, so suited to classification and short drafts, not long reasoning; needs a Swift helper beside `wehelpd` |
| LM Studio | **skip**: desktop GUI app, closed source |
| vLLM, TGI | **skip**: built for NVIDIA GPU servers, not Apple silicon |
| llamafile | **reference**: single-file packaging of llama.cpp and weights; an option for shipping a pinned runtime |
| Open-weight models (Llama, Qwen, Mistral, Gemma families) | **evaluate in #83**: pick by quality at a size that fits the box, and by licence terms for a commercial clinical setting. Pin by file hash |
| Hosted model APIs | **skip**: sending PHI to a third party is what this design exists to avoid |

## Practice types, message switches and care teams (post-V1, PRACTICE_TYPES.md)

Requirement: serve practices beyond naturopaths (therapists and
psychologists, other allied health, and non-clinical services such as hair
salons). Let a practice or a provider turn messaging off. Let a patient
choose a group of providers who all see their messages, for continuity of
care. Verdicts are provisional until the work issues are specified.

| Candidate | Verdict |
|---|---|
| HIPAA treatment disclosures (45 CFR 164.506) | **reference**: providers may share PHI with each other for treatment without the patient’s authorization. Asking the patient before adding someone to their care team is therefore a product choice, stricter than the rule, and it suits therapy practices |
| HIPAA psychotherapy notes (45 CFR 164.501, 164.508(a)(2)) | **reference**: a therapist’s separate session notes need specific authorization to disclose. Messages are not psychotherapy notes, but therapy practices expect messaging to be off or private by default |
| 42 CFR Part 2 (substance use disorder records) | **reference**: stricter consent for SUD treatment records. A therapy preset must be able to keep every thread private to one provider. Legal review before marketing to SUD programs |
| FHIR R4 `CareTeam` resource | **adopt the shape**: a patient-scoped list of participants with roles and a period. Our `care_team_members` maps onto it for FHIR later (#26) |
| Shared-inbox “message pools” in patient portals (e.g. Epic MyChart) | **reference**: a team or front desk answers a practice inbox, and a clinician can be out of the pool. That is the practice inbox and the provider message switch here |
| Therapy practice software with client portals (e.g. SimplePractice, TherapyNotes) | **reference** to study: client portals, secure messaging that can be turned off, and “not for emergencies” notices |
| Salon booking apps (e.g. Square Appointments, Vagaro, Fresha) | **reference** to study: booking, reminders, a client list, retail and a staff picker. Salons are not HIPAA covered entities; they need the same app with plainer words and no clinical features |
| Feature-flag services (LaunchDarkly and similar) | **skip**: a few practice and provider switches stored in the Back Office are enough; no new infrastructure |

## Questionnaires and kiosk content (post-V1, #82)

| Candidate | Verdict |
|---|---|
| Interventionaire (in-house; legacy AdonisJS + MySQL + AngularJS, being renewed as an iOS app) | **reference, and possibly the authoring tool**: the kiosk copies its design (booklets, sections, pages, branches, element types, style books, proctored runs) and follows the renewal. Content may arrive as a signed JSON bundle. Never run in the practice; its `eval` branching and answer storage are not carried over. See [onboarding/KIOSK_DEMO.md](onboarding/KIOSK_DEMO.md) |
| FHIR R4 `Questionnaire` / `QuestionnaireResponse` | **evaluate in #82**: the standard shape; `enableWhen` covers simple branching. Maps onto #26 later |
| SurveyJS (JSON form schema) | **reference**: a mature JSON schema for branching forms, with a declarative expression language |
| Apple ResearchKit | **reference**: native iOS survey steps and navigation rules; may suit the kiosk walker |

## Pill identification (post-V1, epic #281)

Requirement: an emergency department nurse asked for a way to photograph a
pill and have it identified. Mostly these are patients' unlabelled home
medications; sometimes pills found on overdose patients, or loose pills. A
ranked shortlist that the nurse confirms is acceptable; a single answer is
not required. The proposal is a first entry in a new "Tools" section of the
provider view.

Reviewed December 2026 from web research. The work is tracked in epic #281
(#272 to #280 and #282, all `needs-spec`), and verdicts are provisional until those
are specified. Decisions left open are tabled in the shared wiki issue
(#279) and the regulatory and legal review (#280). Items marked *unverified* were not
checked at the source and must be confirmed before the matching issue becomes
`agent-ready`. **evaluate** here means "test before deciding".

Reference data (what a pill looks like):

| Candidate | Verdict |
|---|---|
| **DailyMed SPL bulk downloads** (NLM) | **adopt**: the only current public source found for imprint, color, shape, size and score. Full sets plus daily, weekly and monthly update zips. Human Rx is about 17 GB and OTC about 33 GB, so parsing belongs in a central build, not on the Back Office. US government work; NLM asks for attribution. DailyMed-specific reuse terms *unverified* |
| DailyMed v2 web API | **skip** for search: no query by imprint, color or shape. Useful for fetching one label by SET ID |
| NLM Pillbox final dataset | **reference**: retired January 2021; NLM states it should not be used for identification. Its schema (`SPLIMPRINT`, `SPLCOLOR`, `SPLSHAPE`) is the model for ours |
| Pillbox source scripts (HHS, GitHub) | **reference**: Python scripts that turn SPL files into a pill-focused view. Read before writing a parser. Activity and license *unverified* |
| RxNorm `getNDCProperties` | **reference**: returns imprint and color for a known NDC; a cross-check on parsed data, not a search |
| openFDA NDC endpoint | **evaluate**: no appearance fields at top level; a possible source for DEA schedule and marketing status if SPL parsing does not give them cleanly |
| NLM RxImage API | **dead**: shut down December 2021 |
| Commercial identifiers (Drugs.com and similar) | **skip**: licensing terms unknown; would add an outside dependency to a clinical path |

Images (for evaluation and, later, a model):

| Candidate | Verdict |
|---|---|
| Labeler-submitted SPLIMAGE files in DailyMed zips | **evaluate**: the spec defines 1024x768 JPEGs shipped beside the label XML. Coverage across labels is *unverified*; measure it in the first data probe |
| NLM C3PI image set | **adopt for evaluation only**: about 4,000 reference and 133,000 consumer-grade images per the catalog; frozen since 2018; ODbL. Counts differ between sources |
| ePillID benchmark | **reference**: 13k images, 4,902 pill types, mostly one image per class. The standard low-shot benchmark |
| MEDISEG (2026) | **reference**: 32 pill types, multi-pill scenes. Relevant to detecting several pills in one photo, not to identification at scale |

Reading the imprint from a photo:

| Candidate | Verdict |
|---|---|
| Apple Vision on-device text recognition | **evaluate**: keeps photos on the phone, but no published measurement on pill imprints was found. Test on real debossed tablets before specifying a photo step |
| Specialised imprint pipelines (e.g. GO-PILL 2025, YOLO + text-spotting) | **reference**: the literature reports that conventional OCR degrades on engraved, curved or low-contrast imprints; these add straightening and contrast enhancement |
| General multimodal models | **evaluate later**: one small study reported 88% on high-quality photos, with errors dominated by misread imprints. Sending images to an outside service needs a policy decision even when no patient is in frame |
| `pill-id` (PyPI) | **evaluate**: open-source identifier combining vision models with an embedded database and an imprint search. Activity, license and data source *unverified* |
| OCRX (in-house; `zacharyelston/OCRX`, private when reviewed, to be made public) | **reference, and the test bench for #278**: a macOS desk scanner in Python that reads pages with the same Apple Vision text recognition the iOS app would use. Not a dependency: macOS-only, no licence file yet and no automated tests. Read from the code on 2026-12-08, not run |

What OCRX shows for a pill photo step (#278):

- **Carries over:** checks before capture (sharpness, glare, motion,
  brightness) that gate a "ready" state; physical size in millimetres from
  an AprilTag beside the subject, which would supply the pill size that
  DailyMed labels list and a phone photo lacks; a colour-balance reading,
  which a printed card with a white patch would turn into a colour
  reference; and per-line text, confidence and box, which fits showing the
  imprint as read.
- **Works against pills as written:** language correction is on, which
  would "correct" imprints such as "L484"; the lighting flatten and the
  light-evenness target remove shading, and shading is the only signal in
  a debossed imprint; page detection looks for a large bright
  quadrilateral, so a pill needs its own detector and crop; and its target
  of 150 DPI is far too low. As an estimate, a 2 mm character is about 12
  pixels tall at 150 DPI, so pills need a close-up at several hundred DPI.
- **Use:** measure imprint reads on a Mac with a "pill mode" (language
  correction off, pill crop, no flatten, directional light) before writing
  any Swift, so the spike is repeatable.

Search:

| Candidate | Verdict |
|---|---|
| Postgres `pg_trgm` | **adopt**: trigram similarity on a normalised imprint column covers partial and misread imprints with no new infrastructure. It is a Postgres contrib extension the migrations do not enable yet (they enable `citext` and `pgcrypto`) |
| Dedicated search engine | **skip**: new infrastructure beyond what ARCHITECTURE.md lists, and unnecessary at this data size |

What the evidence says about accuracy (figures as reported by the sources
below; none reproduced here):

- Research benchmarks: about 94% top-5 on the NIH challenge data.
- Consumer photos: 78% top-1 (a 2023 system); 51% top-1 and 78% top-5 at
  best in a smartphone study.
- Clinical datasets: 21% to 90% depending on dataset and platform (JMIR
  Medical Informatics, 2026).
- Published accuracy evaluations of pill identification apps are close to
  absent (systematic review).

Design consequence: return a ranked shortlist, show the imprint as read, let
the nurse correct it, and decline when confidence is low.

Regulatory and safety context:

- **21 CFR 206** requires a code imprint on solid oral drug products; the
  imprint with size and shape must identify the product. Dietary supplements
  appear to fall outside it (*unverified*), so unmarked pills are expected.
- **FDA clinical decision support guidance (January 2026)** excludes software
  that analyses medical images from the non-device category. Whether a pill
  photo is a "medical image" was not addressed in the sources found. This
  needs a regulatory opinion before clinical use.
- **Counterfeits:** appearance identifies what a pill imitates, not its
  contents. CDC reports about 115 million counterfeit pills seized in 2023,
  most imitating M-30 oxycodone.

Shared identification database (direction set 2026-12-08):

The intended long-term value is a database built from what every user of
the tool contributes (photos, imprints as read, confirmed identifications),
shared between providers for public health findings. This is a goal, not a
design. A second search round covered who already pools this kind of data:

| Candidate | Verdict |
|---|---|
| StreetCheck (Brandeis, with the Massachusetts Department of Public Health) | **reference, the closest model**: a web and mobile platform that pools community drug-checking samples across sites, with roles (collector, operator, administrator), groups for programs and tenants for states, and public trends from limited anonymous sample data. Its samples are lab-tested, not identified by appearance |
| Massachusetts Drug Supply Data Stream | **reference**: the statewide program StreetCheck serves; results reviewed with the state health department and used for cross-site alerts |
| Washington (ADAI) drug checking data | **reference**: public reporting of pills sold as M30 |
| DEA counterfeit pill imprint reports | **reference**: counterfeit rates by imprint from seizures |
| DrugsData (Erowid Center) | **reference; do not import**: mailed samples tested by GC/MS, each published with a photo and physical description. Its terms require written permission to copy data into a shared database. Intake appeared paused in 2024 (*unverified* whether it has resumed) |
| National Poison Data System | **reference**: poison centers upload de-identified cases every few minutes, with automated anomaly detection reviewed by toxicologists and CDC. A likely partner or recipient; its data is not openly reusable |
| CDC NSSP and DOSE | **reference**: about 85% of US emergency departments already send de-identified visit data through health departments, usually within 24 hours. This covers overdose visits, not what a pill looked like |
| NDEWS and DAWN | **reference**: sentinel sites and hospital record review for emerging substances, with weekly briefings. How sentinel emergency departments report was not found (*unverified*) |
| Crowd labelling studies in medical imaging | **reference**: filtered, aggregated crowd labels approached expert agreement in one ultrasound study, using contributor track record and about seven opinions per item. A single confirmation per pill is weaker than that |

No system was found that pools pill appearance sightings from emergency
departments. That is the gap this would fill, and it also means there is no
precedent to copy for the appearance-only case.

Decided (2026-12-08): the shared database is a wiki, and the app uses it.
A wiki gives what the direction above needs: one page per pill, every
change versioned and attributed, and review of edits. It is a separate,
web-based host that the apps use as a shared resource. It is not a public
website and not a social network for clinicians: no public pages, sign-up,
profiles or feeds, and people reach it only through the apps. It is
private and Git-backed. Tools may be subscription-based: an installation
buys a tool as a separate service, and that grants access to its shared
resource (#282). The Registry records one subscription status per practice
today and has no per-tool entitlements; prior art for entitlements has not
been reviewed yet. Which wiki software is not decided (#279). A third search round covered the options and how
existing wikis keep contributed medical content trustworthy:

| Candidate | Verdict |
|---|---|
| Wikibase (the software behind Wikidata), self-hosted | **evaluate**: a structured-data wiki, so imprint, color and shape are queryable fields, not prose. The suite asks for a public Linux server with at least 8 GB of memory and a domain, which is a service WeHelp would run centrally, not on a Back Office. Its edit API and federation were not confirmed (*unverified*) |
| Wikidata itself | **evaluate later**: a possible place to link pill pages to existing drug items. Whether it has properties for imprint or pill images, and its licence terms for this use, were not confirmed (*unverified*) |
| Git-backed wikis (Gollum, MIT; Wiki.js, AGPL) | **evaluate**: pages are files in a Git repository, readable and writable through Git as well as an API. This matches the V2 direction of patient Git records (#212, #222), so the project would run one storage model, not two. Current maintenance of both is *unverified* |
| The GitHub wiki on this repository | **skip** for data: enabled, but it has no structured fields, no review step and needs GitHub accounts. Suitable for a prototype of page layout only |
| WikEM (emergency medicine wiki) | **reference** for review: anonymous edits are removed, every edit is flagged for patrol by an editorial board, and its mobile app delays new edits in case they are wrong |
| Radiopaedia | **reference** for review: registered users edit freely, an editorial board reviews every edit, and reviewers may not moderate their own |
| iNaturalist | **reference** for the contribution model: a photo observation becomes "Research Grade" when the community agrees on an identification, and only those records are exported for research. Critics note that two agreeing people is a low bar and that it has no reputation system |

How a wiki fits the rules already in place:

- **The wiki holds pages about pills, not about patients.** A page is an
  appearance (imprint, color, shape, photos), what it has been identified
  as, and at what evidence level. The identification a nurse records for a
  visit stays in the Back Office with `tenant_id` and `audit.Record`. This
  keeps the wiki outside patient data, provided contributions are stripped
  of visit details before they leave.
- **Contribution is a deliberate, reviewed step.** A provider chooses to
  contribute; an edit is held until reviewed, as on WikEM. The page shows
  the contributing practice only as the sharing rule (open question above)
  allows.
- **The app needs a path to the wiki.** Today a phone reaches only its Back
  Office through the Relay, and the Back Office reaches only the Relay and
  the Registry. Either the Back Office fetches and caches wiki pages, or
  the app calls the host directly. Because the host is not public, it must
  know a caller is a WeHelp provider; the Registry's signed office list is
  one way to do that without separate accounts. ARCHITECTURE.md needs to
  say which.
- **Seeding.** The DailyMed index becomes the wiki's starting content, so a
  page exists for each labelled product before anyone contributes.

What the research implies for the design:

- **Record from the first release** (decided 2026-12-08, #276). Value depends on accumulated data, so
  an identification should be stored when it is confirmed (with
  `audit.Record` and `tenant_id`), not added later.
- **A confirmed sighting is an opinion, not a result.** Appearance shows
  what a pill imitates. Each record needs its evidence level: matched by
  imprint, confirmed by the patient or a pharmacy label, or confirmed by a
  toxicology or drug-checking result. Findings should weight these
  differently.
- **Photos may be the scarcest asset.** The public consumer-grade image set
  has been frozen since 2018. Real photos with a confirmed label would
  support the later photo step.
- **The wiki is a new central service.** Today patient data lives only in
  the Back Office, and the Relay and Registry hold none. The wiki is new
  infrastructure and needs issue-level justification, an ARCHITECTURE.md
  change and a SECURITY.md threat model entry.
- **A sighting can identify a patient even with no name.** A rare pill, a
  date and a small facility may be enough. HIPAA de-identification (45 CFR
  164.514(b)) is by Safe Harbor or Expert Determination; Safe Harbor is
  generally summarised as removing dates more specific than a year and
  geography below state level, with a limited ZIP code allowance (*unverified*
  at the source: the HHS page could not be fetched). Photos need a rule
  that nothing but the pill is in frame.
- **Sharing between providers and reporting to a health authority are
  different legal paths.** 45 CFR 164.512(b) permits disclosure to a public
  health authority without authorization. Sharing with other providers for
  general findings is not covered by that and would rest on de-identification
  or another basis. This needs legal review, alongside the FDA question
  above.
- **Volume.** One department produces little. Findings need many
  contributing sites, or a partner (a poison center or health department)
  that already aggregates.

Decided (2026-12-08): every table this work adds carries `tenant_id`, as
ARCHITECTURE.md invariant 4 requires; no exception for reference data. A
provider takes the picture, so a tenant always exists. On a recorded
identification the tenant is also the source metadata for the later sharing
feature.

Open questions against the current design (to settle in spec review):

- What a shared sighting may say about its source. `tenant_id` names the
  practice, not a patient, but a feed described as de-identified has to
  state whether the practice is disclosed, coarsened (to a region, say) or
  withheld.
- The Back Office opens outbound connections only to its Relay and the
  Registry. How a centrally built index file reaches it is not designed.
- The V1 practice is a naturopath office, and the provider view is reached
  by a device paired to a practice. An emergency department is a different
  deployment; who runs the Back Office for it is undecided.

Sources:

- https://www.nlm.nih.gov/pubs/techbull/ja20/ja20_pillbox_discontinue.html
- https://www.nlm.nih.gov/pubs/techbull/so21/so21_rximage_api.html
- https://dailymed.nlm.nih.gov/dailymed/spl-resources-all-drug-labels.cfm
- https://dailymed.nlm.nih.gov/dailymed/app-support-web-services.cfm
- https://dailymed.nlm.nih.gov/dailymed/splimage-guidelines.cfm
- https://www.nlm.nih.gov/web_policies.html
- https://github.com/HHS/pillbox_docs/wiki/Pillbox-API-documentation
- https://lhncbc.nlm.nih.gov/RxNav/APIs/api-RxNorm.getNDCProperties.html
- https://open.fda.gov/apis/drug/ndc/searchable-fields/
- https://catalog.data.gov/dataset/computational-photography-project-for-pill-identification-c3pi
- https://arxiv.org/pdf/2005.14288
- https://arxiv.org/abs/2603.10825
- https://pypi.org/project/pill-id/
- https://www.mdpi.com/2227-7390/14/2/356
- https://link.springer.com/10.1038/s41746-019-0086-0
- https://www.ncbi.nlm.nih.gov/pmc/articles/PMC9883737/
- https://pmc.ncbi.nlm.nih.gov/articles/PMC8367115
- https://medinform.jmir.org/2026/1/e79160/PDF
- https://www.ncbi.nlm.nih.gov/pmc/articles/PMC11391868/
- https://pmc.ncbi.nlm.nih.gov/articles/PMC7861418
- https://www.ecfr.gov/current/title-21/chapter-I/subchapter-C/part-206/section-206.10
- https://www.fda.gov/regulatory-information/search-fda-guidance-documents/clinical-decision-support-software
- https://www.cdc.gov/mmwr/volumes/73/wr/mm7329a2.htm
- https://pmc.ncbi.nlm.nih.gov/articles/PMC9531987
- https://adai.uw.edu/wadata/drugchecking/index.html
- https://www.dea.gov/counterfeit-pills
- https://heller.brandeis.edu/opioid-policy/community-resources/street-check/index.html
- https://heller.brandeis.edu/opioid-policy/pdfs/la_green_july10-1.pdf
- https://drugsdata.org/faq
- https://poisoncenters.org/national-poison-data-system
- https://pmc.ncbi.nlm.nih.gov/articles/PMC7483106
- https://www.cdc.gov/nssp/php/about/
- https://nida.nih.gov/related-topics/trends-statistics/national-drug-early-warning-system-ndews
- https://www.hhs.gov/hipaa/for-professionals/special-topics/de-identification/index.html
- https://www.hhs.gov/guidance/document/disclosures-public-health-activities
- https://www.ecfr.gov/current/title-45/subtitle-A/subchapter-C/part-164/subpart-E/section-164.512
- https://jmir.org/2024/1/e51397/PDF
- https://www.mediawiki.org/wiki/Wikibase/Suite
- https://wikiba.se/install
- https://github.com/gollum/gollum
- https://en.wikipedia.org/wiki/Wiki.js
- https://blog.wikem.org/the-wiki-review-process/
- https://radiopaedia.org/articles/getting-started-for-new-editors
- https://radiopaedia.org/peer-review-policy
- https://help.inaturalist.org/support/solutions/articles/151000169936
- https://forum.inaturalist.org/t/does-research-grade-actually-mean-anything/37293

## Non-Go prior art worth knowing

OpenEMR (PHP), GNU Health (Python), HAPI FHIR (Java), Medplum (TS) — all
monoliths around EHR/FHIR data models. We deliberately are not one: we're a
communication-and-scheduling layer that maps onto standards, not an EHR.
