#!/usr/bin/env bash
# Add the UbuntuGIS PPA. UBUNTUGIS_PPA may be set to ubuntugis/ubuntugis-unstable.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates gnupg software-properties-common
add-apt-repository -y "ppa:${UBUNTUGIS_PPA:-ubuntugis/ppa}"
apt-get update
apt-cache policy libgdal-dev libproj-dev libgeos-dev
