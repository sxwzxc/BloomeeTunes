# AsterTune branding

The original artwork is [`assets/branding/astertune.jpeg`](../assets/branding/astertune.jpeg).
The checked-in app artwork, launcher icons, tray icons, website icons, and store
graphics are generated from that file. From the repository root, run:

```sh
python -m pip install Pillow==12.3.0
python tools/generate_brand_icons.py
python tools/generate_brand_icons.py --check
```

The generator supplies opaque Apple mobile and store icons, artwork with room
for Android and PWA masks, and tighter artwork for small desktop icons. The
Android status notification uses a separate monochrome drawable.

The display name is AsterTune. Existing app IDs, signing and Store identities,
desktop executable names, registration keys, storage locations, and import and
backup formats are intentionally unchanged. Windows retains its legacy
`CompanyName` and `ProductName` resource values because they determine its
application support directory; `FileDescription` is the new display name.
Upstream links still refer to the
original BloomeeTunes project; a branding update does not move those services or
rename a listing on an external store.
