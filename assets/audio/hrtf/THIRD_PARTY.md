# Bundled headphone HRTF data

## MIT KEMAR: normal and large pinnae

HRTF measurements by Bill Gardner and Keith Martin, MIT Media Lab (copyright
1994), used with attribution under the terms in the [original data README].
Reference: Gardner and Martin, *HRTF measurements of a KEMAR*, JASA 97(6), 1995.
The two bundled SOFA conversions are unchanged from [the SOFA archive].

[original data README]: https://sound.media.mit.edu/resources/KEMAR/README
[the SOFA archive]: https://sofacoustics.org/data/database/mit/

## SADIE II D1: Neumann KU100

Copyright 2018 University of York. Licensed under Apache-2.0; see
`SADIE-II-LICENSE.txt`. The source is the 48 kHz / 256-tap `SimpleFreeFieldHRIR`
file inside `D1_HRIR_SOFA.zip` in [SADIE II V2.1].
Archive SHA-256: `366321fa78f211bacc0ec6bea96701625b196a5db54ec16748b0eab0b9705f75`.

AsterTune reduced 8,802 measurements to 938 by retaining the existing directions
whose azimuth and elevation are both multiples of 5 degrees. All retained HRIR
samples and delays are unchanged. The result is written with lossless compression.
To reproduce with Python and `netCDF4`:

```sh
python packages/bloomee_mpv/prepare_ku100_sofa.py D1_HRIR_SOFA.zip assets/audio/hrtf/sadie_ii_ku100.sofa
```

[SADIE II V2.1]: https://zenodo.org/records/12092466
