# What's new content

The app shows these notes once after an update, and keeps them in
Settings → About → What's new so people can watch them again. Android only for
now. The format is plain JSON so the iOS app can reuse it.

## Adding a release

1. Create `whats-new/<version>.json`. `<version>` must equal `version:` in
   `pubspec.yaml` without the build number, for example `2.2.0`.
2. Add the version to `index.json`. You can do this before the release ships:
   the app hides index entries newer than its own version, so people on older
   versions never see them, while a pre-release build (`2.2.0-dev`) already
   counts as `2.2.0` and shows those notes. A file for a version newer than
   `pubspec.yaml` is a draft and stays out of the index (a test checks this).
   (What's New first shipped in 2.1.2, so no older build reads this list.)
3. Put pictures and GIFs in `whats-new/media/`.
4. Merge to `main`. The app reads the files straight from `main`, so a release
   can be corrected afterwards without a new build.

Do this before the release goes out. If a version has no file the app stays
quiet and never asks again for that version.

## Format

```json
{
  "version": "2.2.0",
  "date": "2026-12-20",
  "headline": { "hu": "Egy mondat az egészről.", "en": "One sentence about the whole thing." },
  "slides": [
    {
      "title": { "hu": "Cím", "en": "Title" },
      "body": { "hu": "Leírás.", "en": "Description." },
      "icon": "calendar",
      "media": {
        "url": "https://raw.githubusercontent.com/Bali0531-RC/NHNK/main/whats-new/media/timetable.gif",
        "type": "gif",
        "aspect": 1.78
      }
    }
  ]
}
```

- `title` is required on every slide, everything else is optional. Text is a
  language map, with `en` as the fallback.
- `media.url` must point into `whats-new/` of this repository, anything else is
  ignored. `aspect` is width divided by height and reserves the space while the
  picture loads.
- Without `media` the slide shows its `icon`: `sparkle`, `calendar`, `grades`,
  `bell`, `share`, `lock`, `mail`, `palette`, `speed`, `fix`, `widget`, `money`.
- At most 12 slides. Keep each picture under 8 MB, ideally under 2 MB.
- Invalid slides are skipped, an entry with no valid slide is not shown.
