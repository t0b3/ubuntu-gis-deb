"""Added by the package build; not part of GDAL.

Programs such as QGIS from the UbuntuGIS PPA load an older libgdal. The dynamic linker would then
connect these bindings to that library, because both export the same symbol names. If another
libgdal is loaded, import the extension modules with RTLD_DEEPBIND, so that they use their own.
"""
import importlib
import os
import sys

_OWN = "libgdal.so.@ABI@"


def _other_libgdal_loaded():
    try:
        with open("/proc/self/maps") as maps:
            names = {os.path.basename(line.split()[-1]) for line in maps if "/libgdal.so." in line}
    except OSError:
        return False
    return any(name != _OWN and not name.startswith(_OWN + ".") for name in names)


if _other_libgdal_loaded():
    _flags = sys.getdlopenflags()
    sys.setdlopenflags(_flags | os.RTLD_DEEPBIND)
    try:
        for _name in ("_gdal", "_gdalconst", "_osr", "_ogr", "_gnm", "_gdal_array"):
            try:
                importlib.import_module("osgeo." + _name)
            except ImportError:  # for example _gdal_array without numpy
                pass
    finally:
        sys.setdlopenflags(_flags)
