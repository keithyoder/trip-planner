// Picks main roads, ferries, município borders and place names out of the
// detailed map data, so they can be drawn on whole-day maps too: the stock data
// leaves out state roads, villages, most highway numbers and município borders
// until closer zooms.
//
// Also picks spots for the highway numbers on those maps. The roads come in
// pieces too short to hold a number, so a number cannot simply follow its road.
//
// Reads `tippecanoe-decode -c` output (one GeoJSON feature per line) and writes
// the features tippecanoe turns back into tiles (setup.sh runs both).
//
// Usage: node make-overlay.mjs [routes.geojson] < decoded.geojsonl
// With the trip's routes (bin/rails map_render:routes), places along them are
// marked so the style can name them first.
import { createInterface } from 'node:readline';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';

// Road class, and the first tile zoom it is stored at.
const ROAD_CLASSES = {
  motorway: ['main', 4],
  trunk: ['main', 4],
  primary: ['main', 4],
  secondary: ['state', 6],
  tertiary: ['local', 8],
};
const FERRY_ZOOM = 7;
// Ramps are only clutter until a city close-up.
const LINK_ZOOM = 11;
const BORDER_ZOOM = 7;
const LONGEST_LABEL = 8;
// One spot per road number in each square of this size (degrees, about 20 km).
// The map style then drops the spots that would crowd each other.
const NUMBER_SPACING = 0.2;
const NUMBER_ZOOMS = { main: [6, 1], state: [7, 2] }; // [first zoom, priority]
// Zoomed further out (a long day), repeats of a number are further apart:
// [first zoom, square size in degrees]. From the last zoom on, every spot shows.
const REPEAT_SPACING = [[6, 1.6], [7, 0.8]];
const EVERY_SPOT_ZOOM = 8;
// Added to a road's repeats, so that every road is offered its number once
// before any road is offered it again. Lower priorities are placed first.
const REPEAT = 10;
// The kinds of place named on the map, and the first tile zoom of each.
const PLACE_ZOOMS = { city: 4, town: 6, village: 8, hamlet: 8 };
// How close (km) a route has to come for a place to be on it.
const ON_ROUTE_KM = { city: 3, town: 1.5, village: 0.7 };
const KM_PER_DEGREE = 111.2;

// The routes' points, filed by square so that each place is compared only with
// the points around it.
const SQUARE = 0.05; // degrees: more than the longest reach
const routeSquares = new Map();
const squareOf = (value) => Math.floor(value / SQUARE);

function loadRoutes(path) {
  const { coordinates } = JSON.parse(readFileSync(path, 'utf8'));
  for (const line of coordinates) {
    for (const [lon, lat] of line) {
      const key = `${squareOf(lon)} ${squareOf(lat)}`;
      if (!routeSquares.has(key)) routeSquares.set(key, []);
      routeSquares.get(key).push([lon, lat]);
    }
  }
}

function onRoute([lon, lat], reach) {
  const shrink = Math.cos((lat * Math.PI) / 180);
  for (const x of [-1, 0, 1]) {
    for (const y of [-1, 0, 1]) {
      const points = routeSquares.get(`${squareOf(lon) + x} ${squareOf(lat) + y}`) ?? [];
      if (points.some(([a, b]) => Math.hypot((a - lon) * shrink, b - lat) * KM_PER_DEGREE <= reach)) return true;
    }
  }
  return false;
}

if (process.argv[2]) loadRoutes(process.argv[2]);
else console.error('no routes file: places along the routes get no priority');

function road(properties) {
  if (properties.kind === 'ferry') return [{ class: 'ferry' }, FERRY_ZOOM];
  if (properties.kind !== 'highway' && properties.kind !== 'major_road') return null;

  const detail = String(properties.kind_detail ?? '').replace(/_link$/, '');
  const entry = ROAD_CLASSES[detail];
  if (!entry) return null;

  const [roadClass, zoom] = entry;
  const output = { class: roadClass };
  // A way shared by several highways lists them all ("BR-101;BR-316").
  const label = String(properties.ref ?? '').split(';')[0].trim();
  if (label && label.length <= LONGEST_LABEL) output.label = label;
  if (properties.is_link) return [{ ...output, link: 1 }, LINK_ZOOM];

  return [output, zoom];
}

// "county" and "locality" are every level below the state; a município edge is
// always one of them, unless it is also a state or country border.
function border(properties) {
  if (properties.kind !== 'county' && properties.kind !== 'locality') return null;

  return [{}, BORDER_ZOOM];
}

const seenPlaces = new Set();

// A name near a tile's edge is stored in the neighbouring tiles as well.
function place(properties, feature) {
  const rank = properties.kind_detail;
  if (properties.kind !== 'locality' || !PLACE_ZOOMS[rank] || !properties.name) return null;

  const key = feature.id ?? `${properties.name} ${feature.geometry.coordinates.map((value) => value.toFixed(3))}`;
  if (seenPlaces.has(key)) return null;
  seenPlaces.add(key);

  // The name in every language, and what the style orders and marks towns by.
  const kept = Object.entries(properties).filter(([field]) => /^(name(:\w+)?|capital|sort_key)$/.test(field));
  const output = { ...Object.fromEntries(kept), rank };
  // The data's own order puts a village with a recorded population behind those
  // without one. Larger first instead (lower keys are placed first).
  if (rank === 'village' || rank === 'hamlet') output.sort_key = -(properties.population ?? 0);
  if (ON_ROUTE_KM[rank] && onRoute(feature.geometry.coordinates, ON_ROUTE_KM[rank])) output.route = 1;

  return [output, PLACE_ZOOMS[rank]];
}

function length(points) {
  return points.slice(1).reduce((sum, [x, y], i) => sum + Math.hypot(x - points[i][0], y - points[i][1]), 0);
}

// Keeps, for each road number and square, the middle of the longest piece.
const spots = new Map();

function rememberSpot({ class: roadClass, label, link }, geometry) {
  if (!label || link || !NUMBER_ZOOMS[roadClass]) return;

  const pieces = geometry.type === 'MultiLineString' ? geometry.coordinates : [geometry.coordinates];
  for (const points of pieces) {
    const point = points[Math.floor(points.length / 2)];
    const square = point.map((value) => Math.floor(value / NUMBER_SPACING));
    const key = `${label} ${square}`;
    const size = length(points);
    if (!spots.has(key) || size > spots.get(key).size) spots.set(key, { size, point, roadClass, label });
  }
}

const converters = { roads: road, boundaries: border, places: place };
const layerNames = { roads: 'roads', boundaries: 'borders', places: 'places' };
const counts = { roads: 0, borders: 0, places: 0 };

async function write(layer, minzoom, properties, geometry) {
  const feature = { type: 'Feature', tippecanoe: { layer, minzoom }, properties, geometry };
  if (!process.stdout.write(`${JSON.stringify(feature)}\n`)) await once(process.stdout, 'drain');
}

for await (const line of createInterface({ input: process.stdin, crlfDelay: Infinity })) {
  const text = line.trim().replace(/,$/, '');
  if (!text) continue;

  const feature = JSON.parse(text);
  const source = feature.tippecanoe?.layer;
  const converted = converters[source]?.(feature.properties, feature);
  if (!converted) continue;

  const [properties, minzoom] = converted;
  const layer = layerNames[source];
  counts[layer] += 1;
  if (layer === 'roads') rememberSpot(properties, feature.geometry);
  await write(layer, minzoom, properties, feature.geometry);
}

const numbered = new Set();
const filled = new Set();

// The widest spacing at which this spot is still the first of its number in its
// square decides how far out it shows. It then fills its square at every spacing.
function spotZoom(label, point) {
  const squares = REPEAT_SPACING.map(([zoom, size]) => `${label} ${zoom} ${point.map((v) => Math.floor(v / size))}`);
  const free = squares.findIndex((square) => !filled.has(square));
  squares.forEach((square) => filled.add(square));
  return free < 0 ? EVERY_SPOT_ZOOM : REPEAT_SPACING[free][0];
}

for (const { roadClass, label, point } of [...spots.values()].sort((a, b) => b.size - a.size)) {
  const [classZoom, priority] = NUMBER_ZOOMS[roadClass];
  const properties = { label, priority: numbered.has(label) ? priority + REPEAT : priority };
  numbered.add(label);
  const minzoom = Math.max(classZoom, spotZoom(label, point));
  await write('numbers', minzoom, properties, { type: 'Point', coordinates: point });
}

console.error(
  `roads: ${counts.roads}, border lines: ${counts.borders}, places: ${counts.places}, number spots: ${spots.size}`,
);
if (Object.values(counts).includes(0)) {
  console.error('A layer came out empty: has the map data format changed?');
  process.exitCode = 1;
}
