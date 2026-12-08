#!/usr/bin/env bash
# Sets up the map renderer used for printed day plans: OpenStreetMap data from
# Protomaps, drawn by TileServer GL, listening only on this server.
#
# Run on the server, from any directory: bash ~/map-render/setup.sh
# Safe to run again: map data is downloaded only when the wanted area changes.
# Delete data/area.txt to fetch fresh data for the same area.
#
# The area is region.geojson (the trip's route pages, written by
# bin/rails map_render:routes) when that file is here, otherwise BBOX.
# DRY_RUN=1 only reports how big the download would be.
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

# Without region.geojson: Maceió to Aracaju (min lon, min lat, max lon, max lat).
BBOX="${BBOX:--37.8,-11.6,-35.0,-9.0}"
LABEL_LANGUAGE="${LABEL_LANGUAGE:-local}"
PORT=8080

PMTILES_IMAGE=protomaps/go-pmtiles:v1.31.2
TILESERVER_IMAGE=maptiler/tileserver-gl:v5.7.0
# Built here from its source: the project publishes no image of its own.
TIPPECANOE_VERSION=2.79.0
TIPPECANOE_IMAGE=tippecanoe:$TIPPECANOE_VERSION

DOCKER=docker
docker info >/dev/null 2>&1 || DOCKER="sudo docker"

mkdir -p data styles

echo "== 1/6 map data"
if [ -f region.geojson ]; then
  area=(--region=/area/region.geojson)
  mounts=(-v "$PWD/region.geojson:/area/region.geojson:ro")
  wanted="region $(sha256sum region.geojson | cut -d' ' -f1)"
else
  area=(--bbox="$BBOX")
  mounts=()
  wanted="bbox $BBOX"
fi

if [ -z "${DRY_RUN:-}" ] && [ -f data/protomaps.pmtiles ] && [ "$(cat data/area.txt 2>/dev/null)" = "$wanted" ]; then
  echo "keeping data/protomaps.pmtiles"
else
  # Only the last week of daily builds stays online, so ask for the newest.
  build=$(curl -4 -fsS --retry 3 https://build-metadata.protomaps.dev/builds.json |
    node -e 'let json = ""; process.stdin.on("data", (d) => (json += d)).on("end", () =>
      console.log(JSON.parse(json).map((b) => b.key).filter((k) => /^\d{8}\.pmtiles$/.test(k)).sort().pop() ?? ""))')
  [ -n "$build" ] || { echo "no map build found" >&2; exit 1; }
  echo "extracting from $build: ${wanted%% *}"
  extract() {
    $DOCKER run --rm --user "$(id -u):$(id -g)" -v "$PWD/data:/data" "${mounts[@]}" "$PMTILES_IMAGE" \
      extract "https://build.protomaps.com/$build" /data/partial.pmtiles "${area[@]}" "$@"
  }
  if [ -n "${DRY_RUN:-}" ]; then
    extract --dry-run
    df -h data
    exit 0
  fi
  # Written under a temporary name so a failed download is not mistaken for data,
  # and the old data stays in use until the new is complete.
  extract
  mv data/partial.pmtiles data/protomaps.pmtiles
  echo "$wanted" > data/area.txt
fi

echo "== 2/6 fonts and icons"
if [ -d fonts ] && [ -f sprites/v4/light.json ]; then
  echo "keeping fonts and sprites"
else
  curl -4 -fL --retry 3 -o assets.tar.gz \
    https://github.com/protomaps/basemaps-assets/archive/refs/heads/main.tar.gz
  tar -xzf assets.tar.gz --strip-components=1 --wildcards '*/fonts/*' '*/sprites/v4/*'
  rm assets.tar.gz
fi

echo "== 3/6 roads, borders and place names for whole-day maps"
overlay=data/overlay.pmtiles
# The trip's routes, copied from the app (bin/rails map_render:routes).
routes=()
[ -f routes.geojson ] && routes=(routes.geojson)
if [ -f "$overlay" ] && [ ! data/protomaps.pmtiles -nt "$overlay" ] && [ ! make-overlay.mjs -nt "$overlay" ] &&
  [ ! routes.geojson -nt "$overlay" ]; then
  echo "keeping $overlay"
else
  $DOCKER image inspect "$TIPPECANOE_IMAGE" >/dev/null 2>&1 || {
    echo "building $TIPPECANOE_IMAGE (once, takes a few minutes)"
    $DOCKER build -t "$TIPPECANOE_IMAGE" "https://github.com/felt/tippecanoe.git#$TIPPECANOE_VERSION"
  }
  decode() {
    $DOCKER run --rm -v "$PWD/data:/data:ro" "$TIPPECANOE_IMAGE" \
      tippecanoe-decode -c "$@" /data/protomaps.pmtiles
  }
  {
    # Zoom 11 is the first with the state road numbers.
    decode -Z11 -z11 -l roads -l boundaries
    # Closer tiles keep more names: zoom 12 has the villages and hamlets.
    decode -Z12 -z12 -l places
  } | node make-overlay.mjs "${routes[@]}" > data/overlay.geojsonl
  $DOCKER run --rm --user "$(id -u):$(id -g)" -v "$PWD/data:/data" "$TIPPECANOE_IMAGE" \
    tippecanoe --force -o /data/partial-overlay.pmtiles -Z4 -z11 --reorder --coalesce \
    --no-tile-size-limit --no-feature-limit --drop-rate=1 /data/overlay.geojsonl
  mv data/partial-overlay.pmtiles "$overlay"
  rm data/overlay.geojsonl
fi

echo "== 4/6 map style"
# base and labels are the printed maps; web is the browser's, all in one style.
for part in base labels web; do
  node make-style.mjs "$LABEL_LANGUAGE" "$part" > "styles/atlas-$part.json"
done

# maxSize is the longest image side in pixels, scale included. The default of
# 2048 is too small for a printed page.
# The pool sizes keep a few renderers per style instead of dozens: one person
# prints maps, and the server has other work to do.
cat > config.json <<'JSON'
{
  "options": {
    "paths": {
      "root": "",
      "fonts": "fonts",
      "sprites": "sprites",
      "styles": "styles",
      "pmtiles": "data"
    },
    "maxSize": 4096,
    "minRendererPoolSizes": [1, 1, 1],
    "maxRendererPoolSizes": [2, 2, 2]
  },
  "styles": {
    "atlas-base": { "style": "atlas-base.json" },
    "atlas-labels": { "style": "atlas-labels.json" },
    "atlas-web": { "style": "atlas-web.json" }
  },
  "data": {
    "protomaps": { "pmtiles": "protomaps.pmtiles" },
    "overlay": { "pmtiles": "overlay.pmtiles" }
  }
}
JSON

echo "== 5/6 server"
$DOCKER rm -f map-render >/dev/null 2>&1 || true
# Bound to 127.0.0.1 on purpose: Docker's published ports bypass the firewall.
# The memory limit protects the app, PostgreSQL and RabbitMQ on the same box.
$DOCKER run -d --name map-render --restart unless-stopped --memory 2g \
  -p "127.0.0.1:$PORT:8080" -v "$PWD:/data:ro" "$TILESERVER_IMAGE" -c /data/config.json

echo "== 6/6 test image"
curl -fsS --retry 30 --retry-delay 2 --retry-all-errors -o /dev/null "http://127.0.0.1:$PORT/health" || {
  echo "the server did not start; its log:" >&2
  $DOCKER logs --tail 40 map-render >&2
  exit 1
}
for part in base labels web; do
  curl -fsS -m 120 -o "test-$part.png" \
    "http://127.0.0.1:$PORT/styles/atlas-$part/static/-36.4,-10.3,9/600x800@2x.png" || {
    echo "the server could not draw the $part test image; its log:" >&2
    $DOCKER logs --tail 40 map-render >&2
    exit 1
  }
  file "test-$part.png"
done
du -h data/protomaps.pmtiles
echo "Done."
