"""Create the compact KU100 asset from York's SADIE II D1 HRIR SOFA ZIP."""

import argparse
from pathlib import Path
from zipfile import ZipFile

from netCDF4 import Dataset
import numpy as np


ENTRY = 'D1_HRIR_SOFA/D1_48K_24bit_256tap_FIR_SOFA.sofa'


def prepare(archive, target):
    with ZipFile(archive) as source, Dataset('ku100', memory=source.read(ENTRY)) as original:
        angles = original['SourcePosition'][:, :2]
        # Preserve the full sphere and the measured HRIRs; thin only the
        # directions. Keep both poles and the available rings on the 5-degree grid.
        grid = np.flatnonzero(np.all(np.abs(angles / 5 - np.rint(angles / 5)) < 1e-4, axis=1))
        if len(grid) != 938 or original.SOFAConventions != 'SimpleFreeFieldHRIR':
            raise ValueError('Unexpected SADIE II D1 source dataset')
        with Dataset(target, 'w', format='NETCDF4') as compact:
            compact.setncatts({key: original.getncattr(key) for key in original.ncattrs()})
            compact.History = (getattr(original, 'History', '') +
                               '\nAsterTune: kept 938 measured directions on the 5-degree grid; '
                               'HRIR samples unchanged.').strip()
            for name, dimension in original.dimensions.items():
                compact.createDimension(name, len(grid) if name == 'M' else len(dimension))
            for name, variable in original.variables.items():
                attributes = {key: variable.getncattr(key) for key in variable.ncattrs()}
                fill = attributes.pop('_FillValue', None)
                copy = compact.createVariable(name, variable.datatype, variable.dimensions,
                                              zlib=name == 'Data.IR', complevel=9,
                                              fill_value=fill)
                copy.setncatts(attributes)
                copy[:] = (np.take(variable[:], grid, axis=variable.dimensions.index('M'))
                           if 'M' in variable.dimensions else variable[:])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    parser.add_argument('target', type=Path)
    args = parser.parse_args()
    prepare(args.archive, args.target)
