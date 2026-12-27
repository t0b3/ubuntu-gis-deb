#!/usr/bin/env bash
# Test the installed packages. Usage: smoke-test.sh [DIR_WITH_DEBS]
set -euo pipefail
echo "== packages"
if [ $# -gt 0 ]; then
  for deb in "$1"/*.deb; do
    pkg=$(dpkg-deb -f "$deb" Package)
    want=$(dpkg-deb -f "$deb" Version)
    have=$(dpkg-query -W -f '${Version}' "$pkg")
    [ "$have" = "$want" ] || { echo "$pkg is $have, not $want"; exit 1; }
    echo "$pkg $have"
  done
fi

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
cd "$T"

echo "== shared libraries"
# Only the QGIS packages of this version: libraries of the version before may still be installed.
mapfile -t qgis_packages < <(dpkg-query -W -f '${db:Status-Abbrev} ${Package} ${Version}\n' '*qgis*' |
  awk -v "v=$(dpkg-query -W -f '${Version}' qgis)" '$1 == "ii" && $3 == v {print $2}')
bad=0
while IFS= read -r f; do
  [ -f "$f" ] && [ "$(head -c4 "$f" | tr -d '\0')" = $'\x7fELF' ] || continue
  libs=$(LD_LIBRARY_PATH=$(echo /usr/lib/grass8*/lib) ldd "$f" 2>/dev/null || true)
  if grep 'not found' <<<"$libs"; then echo "  needed by $f"; bad=1; fi
  if [ "$(grep -oE 'libgdal\.so\.[0-9]+ ' <<<"$libs" | sort -u | wc -l)" -gt 1 ]; then
    echo "$f loads two GDAL versions"
    bad=1
  fi
done < <(dpkg -L gdal-bin python3-gdal pdal libpdal-plugins grass-core libgdal-plugin-grass "${qgis_packages[@]}")
[ $bad = 0 ]

echo "== GDAL"
gdalinfo --version
gdal_create -of GTiff -outsize 20 10 -bands 1 -burn 7 -a_srs EPSG:4326 -a_ullr 0 10 20 0 in.tif
gdalwarp -q -t_srs EPSG:3857 in.tif warped.tif
gdal_calc.py --quiet -A in.tif --calc='A*6' --outfile=calc.tif
python3 - <<'PY'
from osgeo import gdal, ogr, osr
gdal.UseExceptions()
v = gdal.Open("calc.tif").ReadAsArray()
assert v.shape == (10, 20) and (v == 42).all(), v
missing = [d for d in ("GTiff", "COG", "netCDF", "HDF5", "JP2OpenJPEG", "GPKG", "PostgreSQL",
                       "MySQL", "SQLite", "PDF", "WEBP") if not gdal.GetDriverByName(d)]
assert not missing, missing
print("Python bindings", gdal.__version__, "drivers", gdal.GetDriverCount())
PY
printf 'id,WKT\n1,"POLYGON((1 1,5 1,5 5,1 5,1 1))"\n' >p.csv
ogr2ogr -q -a_srs EPSG:4326 p.gpkg p.csv

echo "== PDAL"
pdal --version | grep "^pdal"
cat >las.json <<'JSON'
[{"type":"readers.faux","bounds":"([0,10],[0,10],[0,10])","count":1000,"mode":"random"},
 {"type":"writers.las","filename":"p.las","a_srs":"EPSG:32632"}]
JSON
pdal pipeline las.json
grep -q '"num_points": 1000' <<<"$(pdal info --summary p.las)"
pdal translate p.las p.e57
pdal translate p.las p.tif --writer writers.gdal --writers.gdal.resolution=1
pdal --drivers | grep -E 'readers.(e57|hdf|pgpointcloud|draco)|writers.draco'

echo "== GRASS"
cat >job.sh <<'JOB'
set -eu
g.version -e
r.in.gdal input=calc.tif output=r --q
g.region raster=r
r.mapcalc "x = r / 2" --q
eval "$(r.univar -g x)"
[ "$mean" = 21 ] || { echo "mean is $mean"; exit 1; }
v.in.ogr input=p.gpkg output=v --q
v.info -t v | grep -x areas=1
v.buffer input=v output=b distance=1 --q
r.out.gdal input=x output=out.tif type=Byte --q
r.in.pdal -o input=p.las output=n method=n resolution=5 --q
r.info -r n
t.create type=strds output=s title=t description=d --q
eval "$(g.gisenv)"
M=$GISDBASE/$LOCATION_NAME/$MAPSET
gdalinfo "$M/cellhd/x" | grep "Driver: GRASS"
ogrinfo -so "$M/vector/v/head" p | grep "Feature Count: 1"
"$GRASS_PYTHON" -c 'import grass.script as gs, grass.pygrass.raster; print(gs.raster_info("x")["max"])'
JOB
grass --tmp-project EPSG:4326 --exec sh job.sh
gdalinfo -stats out.tif | grep 'STATISTICS_MEAN=21'

echo "== QGIS"
export QT_QPA_PLATFORM=offscreen XDG_RUNTIME_DIR=$T HOME=$T
qgis_process --version | grep -E '^(QGIS|GDAL|PDAL|GRASS)'
qgis_process run native:buffer --INPUT="$T/p.gpkg" --DISTANCE=1 --OUTPUT="$T/buffer.gpkg" >/dev/null
qgis_process run gdal:warpreproject --INPUT="$T/in.tif" --TARGET_CRS=EPSG:3857 --OUTPUT="$T/w.tif" >/dev/null
qgis_process plugins enable grassprovider >/dev/null
qgis_process run grass:r.neighbors --input="$T/in.tif" --output="$T/n.tif" >/dev/null
test -s buffer.gpkg
test -s w.tif
test -s n.tif
# A GRASS project that stays, for the QGIS GRASS providers.
grass -c EPSG:4326 "$T/project" --exec sh -c 'r.in.gdal input=calc.tif output=r --q; v.in.ogr input=p.gpkg output=v --q'
cat >qgis_test.py <<'PY'
import os
from qgis.core import (QgsApplication, QgsPointCloudLayer, QgsProviderRegistry, QgsRasterLayer,
                       QgsVectorLayer)
app = QgsApplication([], False)
app.initQgis()
from osgeo import gdal
print("providers", *QgsProviderRegistry.instance().providerList())
m = os.path.abspath("project/PERMANENT")
layers = {
    "gdal": QgsRasterLayer("calc.tif"),
    "ogr": QgsVectorLayer("p.gpkg"),
    "pdal": QgsPointCloudLayer("p.las", "p", "pdal"),
    "grass vector": QgsVectorLayer(m + "/v/1_polygon", "v", "grass"),
    "grass raster": QgsRasterLayer(m + "/cellhd/r", "r", "grassraster"),
}
bad = [name for name, layer in layers.items() if not layer.isValid()]
assert not bad, bad
assert layers["grass vector"].featureCount() == 1
libs = {line.split()[-1] for line in open("/proc/self/maps") if "/libgdal.so" in line}
assert len(libs) == 1, libs
print("QGIS opened", ", ".join(layers), "layers with", *libs, flush=True)
os._exit(0)
PY
# The qgis launcher sets the same library path.
LD_LIBRARY_PATH=$(grass --config path)/lib python3 qgis_test.py
if python3 -c 'import wx' 2>/dev/null; then echo "wxPython available for the GUI"; fi
echo "All tests passed"
