# GDAL, PDAL, GRASS and QGIS debs from GitHub sources

One GitHub workflow, `gis-debs.yml`, compiles GDAL, PDAL, GRASS, the GDAL driver for GRASS
data and QGIS, in that order, from their GitHub repositories. The packages have the same names as those in the
[UbuntuGIS PPA](https://launchpad.net/~ubuntugis/+archive/ubuntu/ppa) and replace them on Ubuntu
24.04 (noble), amd64. Other dependencies, such as PROJ and GEOS, come from Ubuntu and the PPA.

It runs by hand and on Sundays at 03:17 UTC, and builds the newest commit of each project. For QGIS
that is the newest commit of `release-3_44`: QGIS 4 needs Qt 6.6 and Ubuntu 24.04 has 6.4. In a
manual run you can enter a branch, a tag, a full commit SHA or `latest-release` for each instead.
The debs are attached to the run. Tick **release** to also publish them as a GitHub prerelease.

## Install

```sh
sudo add-apt-repository ppa:ubuntugis/ppa
sudo apt install ./*.deb
```

Use all debs from one run together: the packages are tied to the exact GDAL and PDAL build.

| Source | Packages |
| --- | --- |
| GDAL | `gdal-bin`, `python3-gdal`, `libgdal40`, `libgdal-dev`, `gdal-data`, `gdal-plugins` |
| PDAL | `pdal`, `libpdal20`, `libpdal-plugins`, `libpdal-dev` |
| GRASS | `grass`, `grass-core`, `grass-gui`, `grass-dev`, `grass-doc` |
| GDAL driver for GRASS | `libgdal-plugin-grass`, which also replaces `libgdal-grass` |
| QGIS | `qgis`, `python3-qgis`, `qgis-plugin-grass`, `qgis-server`, `libqgis-dev` and the packages they use |

The numbers in `libgdal40` and `libpdal20` follow the library version and change with it.

## What stays from the PPA

Other programs in the PPA that use GDAL still need its `libgdal37`, for example MapServer, SAGA, Orfeo
ToolBox, PostGIS, `python3-rasterio` and `python3-fiona`. That library has another file name and stays
installed next to `libgdal40` as long as one of them needs it. The GRASS driver is in a folder that only
the new GDAL reads, and a small module in `osgeo` (`scripts/osgeo_own_libgdal.py`) keeps the Python
bindings on the new library in programs that load the old one.

After installing, `sudo apt autoremove` removes old libraries that nothing needs any more.

## Go back to the PPA packages

Give the PPA priority for one upgrade, even where its versions are older. `--force-overwrite` is needed
because a few QGIS files are in differently named packages there:

```sh
printf 'Package: *\nPin: release o=LP-PPA-ubuntugis\nPin-Priority: 1001\n' |
  sudo tee /etc/apt/preferences.d/back-to-ubuntugis
sudo apt -o Dpkg::Options::=--force-overwrite full-upgrade
sudo rm /etc/apt/preferences.d/back-to-ubuntugis
```

## Build locally

On Ubuntu 24.04, as root. This installs the new packages on that machine, because each project is
built against the one before it.

```sh
scripts/add-ubuntugis.sh
scripts/build-gdal-debs.sh            # optional argument: branch, tag, SHA or latest-release
apt-get install ./dist/*.deb
scripts/build-pdal-debs.sh
apt-get install ./dist/*.deb
scripts/build-grass-debs.sh
apt-get install ./dist/*.deb
scripts/build-gdal-grass-debs.sh
scripts/build-qgis-debs.sh           # takes hours without a cache
apt-get install ./dist/*.deb
scripts/smoke-test.sh dist
```

Set `DEB_MAINTAINER="Name <mail>"` to change the maintainer and `DEB_REVISION` to repackage the same
commit.

## License

Copyright (C) 2026 t0b3

The workflow, scripts and documentation in this repository are free software: you can redistribute
them and/or modify them under the terms of the GNU General Public License as published by the Free
Software Foundation, either version 2 of the License, or (at your option) any later version. See
[LICENSE](LICENSE).

The packages built by the workflow keep the licenses of their upstream projects.
