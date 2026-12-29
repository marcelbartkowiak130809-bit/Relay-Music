#!/bin/bash
set -eu
cd "$(dirname "$0")"
cp ../src/en/web/icon.png Assets.xcassets/RelayMark.imageset/Mark.png
sips -z 1024 1024 ../src/en/web/icon.png --out Assets.xcassets/AppIcon.appiconset/Relay.png
