# Visit Proof — geo-tagged visit proof app for field technicians

An offline-first Android and iOS app for technicians on AMC and warranty visits. The
technician captures **geo-tagged, time-stamped before and after photos** and the
**customer's e-signature**, completes the visit, and the phone builds a **sealed
service-report PDF** that is shared when the technician is back in signal. It answers
"the technician never came" and "nothing was done" with evidence.

Explainer site: **https://sreenivas-sadhu-prabhakara.github.io/geo-tagged-visit-proof/** ·
part of [Open MSME](https://sreenivas-sadhu-prabhakara.github.io/openmsme/) (MSME-050).

## What it does

- **Guided visit.** Check in → before photos → work done → after photos → customer
  signature → complete → share. One screen, in the order the work happens.
- **Stamped photos.** Camera only, never the gallery. Each photo records the phone time
  (UTC, shown with the local offset), a GPS fix with its accuracy and mock-location flag,
  and the SHA-256 of the exact JPEG bytes.
- **Proof checks.** Distance of every photo from the site, GPS accuracy and freshness,
  mock locations, before-then-after ordering, photo-before-check-in, signed-before-work.
  Missing essentials block completion; everything else is printed on the report as a
  warning for the reader to weigh.
- **Customer e-signature.** Finger-drawn under a fixed acceptance statement, with the
  signer's name, time and location; stored as normalised strokes and drawn as vectors in
  the PDF.
- **Sealing.** Completing a visit freezes it — every later edit is refused — and stores a
  SHA-256 **evidence digest** over the whole record, including every photo hash.
- **Service-report PDF built on the phone** by a small PDF 1.4 writer in pure Dart: job
  details, every photo embedded byte-for-byte (EXIF orientation honoured), coordinates,
  distance from site, the check results, the signature, the digest on every page.
- **Record file** (`.json`) shared with the PDF, holding the exact text that was hashed,
  so anyone can recompute the digest:
  `jq -j .evidence <file>.json | shasum -a 256`.
- **Outbox instead of a server.** Completed visits wait on the home screen under
  "Completed - waiting to send" until shared through the system share sheet; a visit is
  marked sent when the platform confirms the share (or by hand when it cannot say).

## Who it's for

Field technicians and small service firms doing AMC (annual maintenance contract) and
warranty visits — air-conditioners, water purifiers, inverters and solar, lifts,
generators, CCTV, office equipment — in India and the Philippines. Built for one hand on a
doorstep or a terrace, in sunlight, often with no signal.

## The rules it implements

The catalog lists no regulation for this tool, and the app does not claim compliance with
any law. The rules are its own, and the numeric limits are settings, not legal thresholds:

| Rule | Kind | Default | Where |
| --- | --- | --- | --- |
| Customer name, work done, ≥1 before photo, ≥1 after photo | Required to complete | — | `domain/proof_check.dart` |
| Signature at least 0.6 pad-widths of ink, signer named | Required to complete | 0.6 | `domain/proof_check.dart` |
| Photo / check-in within radius of the site | Warning | 150 m (setting) | `domain/proof_check.dart` |
| GPS accuracy no worse than | Warning | 50 m (setting) | `domain/proof_check.dart` |
| GPS fix taken within this time of its photo | Warning | 10 min (setting) | `domain/proof_check.dart` |
| No mock location (Android `isMocked`) | Warning | — | `domain/proof_check.dart` |
| After photos after before photos; photos after check-in; signature after last after photo | Warning | — | `domain/proof_check.dart` |
| Site = office coordinates, else check-in, else first located before photo | Reference point | — | `siteReference()` |
| Sealed visits refuse every change; digest = SHA-256 of the evidence JSON | Integrity | — | `domain/visit_book.dart` |
| Distance by haversine on a 6 371 008.8 m sphere | Geometry | — | `domain/geo.dart` |

## Install and run

Flutter 3.44 or newer (Dart 3.12).

```sh
flutter pub get
flutter run                 # on a connected phone or emulator

flutter test                # proof checks, sealing, PDF writer, app flow
flutter analyze

flutter build apk --release # Android
flutter build ios --release # iOS, on a Mac with Xcode
```

Permissions: camera, and location while the app is in use. The merged release Android manifest
requests no internet permission (location only; the camera is reached through the
system camera app). Refuse location and photos are still kept, flagged "no location".

### Where the data lives

In the app's private documents folder: `visit_proof/book.json` (visits and settings,
written to a temp file and renamed so a crash never leaves half a file),
`visit_proof/photos/*.jpg` (as the camera returned them), `visit_proof/outgoing/` (PDF and
record files you generated). A book that cannot be read is renamed aside, never
overwritten.

### Code layout

```
lib/
  domain/   pure Dart, no Flutter or plugins (a test enforces it)
    geo.dart            fixes, haversine, coordinate parsing
    stamps.dart         time formatting with offsets, PDF dates
    visit.dart          visit, photo evidence, signature, JSON
    proof_check.dart    the rules above
    visit_book.dart     open / edit / complete (seal + digest) / hand-off, settings
    jpeg.dart           JPEG size + EXIF orientation reader
    pdf.dart            minimal PDF 1.4 writer, Helvetica metrics, word wrap
    service_report.dart report layout, record file, share text
  data/     file storage, camera + GPS, share sheet, the store
  ui/       screens
test/       unit tests per domain file + widget test of the full visit flow
docs/       explainer site (GitHub Pages)
```

### Dependencies, and why

| Package | Why |
| --- | --- |
| `image_picker` | The platform camera. Set to re-encode to JPEG so iOS HEIC never reaches the PDF. |
| `geolocator` | GPS fix with accuracy, timestamp and Android's mock-location flag. |
| `path_provider` | The app's private documents folder. |
| `share_plus` | The system share sheet — the app's only way out to the world. |
| `crypto` | SHA-256 (Dart team package, pure Dart). |

No PDF, signature, state-management, HTTP or analytics package: the PDF writer and the
signature pad are small and tested here.

## Scope and accuracy — what it does NOT do

- **It records what the phone says.** Time is the phone clock; location is the phone's
  location service. A changed clock or an undetected location spoofer can still produce a
  plausible report. The checks make that harder and visible, not impossible.
- **The digest proves no edit after completion**, nothing more. It is not a trusted
  timestamp (RFC 3161) and not a legal digital signature.
- **The e-signature is a drawn signature**, a record of acceptance — not Aadhaar eSign or a
  certificate-based digital signature. Whether it suffices for a given contract or dispute
  is for the firm and its lawyer.
- **No server and no automatic sync.** The brief asked for reports that "sync when back
  online"; this is implemented as an outbox plus the system share sheet, because the app
  makes no network calls by design. Visits live on one phone; lose it before sharing and
  the visits are lost.
- **Fonts:** the PDF uses built-in Helvetica (WinAnsi). Devanagari, Tamil and other
  scripts print as "?" — the report says so and the record file keeps the original. ₹ and
  ₱ print as "Rs." and "PHP".
- **No maps** in the report (they would need a map service); coordinates are printed.
- Mirrored EXIF orientations (front camera) are drawn unmirrored; the app uses the rear
  camera only.
- Interface in English only. Not a job scheduler, invoicing/GST/BIR tool, parts tracker or
  live technician tracker.
- Tested by unit and widget tests and a release Android build; not yet field-tested on a
  range of real phones.

MIT licensed. Part of Open MSME.
