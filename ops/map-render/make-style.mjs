// Prints the MapLibre style the map renderer draws with: the look of an old
// printed road atlas. Written from scratch so every colour and width is ours.
//
// Usage (setup.sh runs it): node make-style.mjs local base > styles/atlas-base.json
// "base" is the ground and roads; "labels" is the names and road numbers alone,
// on a see-through background, so the app can draw the route between the two.
// Those two are the printed maps. "web" is everything in one style, for the
// browser's map tiles: Leaflet draws the route above the tiles anyway, so one
// tile per square is enough.
//
// Sizes are in logical pixels; the app asks for 1.5 of them per printed point
// (TileServerFetcher::PIXELS_PER_POINT). A whole-day map is around zoom 8, a
// city close-up 11 to 14.

// "local" names places as their road signs do. A language code instead prefers
// OpenStreetMap's name in that language, where it has one.
const language = process.argv[2] || 'local';
const part = process.argv[3];
if (!['base', 'labels', 'web'].includes(part)) throw new Error('Say which part of the map to draw: base, labels or web');

// What differs between the printed maps and the web map. Everything not listed
// here is shared, so changing a colour or a layer in this file changes both.
// "print" is what the PDFs use: leave it empty and they stay exactly as they are.
// "web" starts the same; change it here without touching the printed maps.
//   labelScale: multiplies every label's text size
//   roadScale:  multiplies the width of the roads (not tracks or ferries) and their dark edges
//   borderScale: [zoom, factor] pairs that multiply the width of country and state borders
//               and their tint, for zooms no printed map is drawn at
//   colors:     replaces entries of the colour table below
// Web: the trip log draws coloured tracks (blue, orange, purple, red) over the roads, so
// the roads are thinner and washed out; saturated orange and red ones hid the tracks.
// The built-up-area tint is paled for the same reason. Parks keep their green.
const TUNING = {
  print: {},
  web: {
    roadScale: 0.6,
    // Thinned when a whole country or the continent is on screen; full width from zoom 8.
    borderScale: [[3, 0.25], [5, 0.45], [8, 1]],
    colors: {
      mainRoad: '#e8b3a8',
      mainRoadEdge: '#b58a80',
      stateRoad: '#f0d0a0',
      stateRoadEdge: '#bfa27a',
      urban: '#f0e2bb', // built-up areas, close to the paper so they only tint it
    },
  },
};
const target = part === 'web' ? 'web' : 'print';
const tuning = { labelScale: 1, roadScale: 1, colors: {}, ...TUNING[target] };

const color = {
  paper: '#f3ead3',
  water: '#bcd7de',
  waterEdge: '#7fa8b6',
  waterText: '#3d6a80',
  urban: '#ecd593',
  green: '#dce1bd',
  airport: '#e4ddcb',
  building: '#dfcfaa',
  mainRoad: '#cc3f2d',
  mainRoadEdge: '#4f1d14',
  stateRoad: '#eb9a35',
  stateRoadEdge: '#7d4a12',
  localRoad: '#9b9486',
  minorRoad: '#b5ad9c',
  footpath: '#8a6f4e',
  ferry: '#33657f',
  countryBorder: '#5a2a5e',
  stateBorder: '#7c4d7e',
  borderTint: '#c79ac4',
  municipioBorder: '#8f7690',
  text: '#2b2418',
  mutedText: '#7a6c58',
};

Object.assign(color, tuning.colors);

const regular = ['Noto Sans Regular'];
const medium = ['Noto Sans Medium'];
const italic = ['Noto Sans Italic'];

const name = language === 'local' ? ['get', 'name'] : ['coalesce', ['get', `name:${language}`], ['get', 'name']];
const get = (key) => ['get', key];
const is = (key, ...values) => ['in', get(key), ['literal', values]];
const all = (...filters) => ['all', ...filters];
const isPolygon = ['==', ['geometry-type'], 'Polygon'];
const isLine = ['==', ['geometry-type'], 'LineString'];
const isLink = ['has', 'link'];

// Widths that grow with zoom, given as [zoom, width] pairs.
const byZoom = (...stops) => ['interpolate', ['exponential', 1.4], ['zoom'], ...stops.flat()];

// One layer drawn from the "protomaps" data, or from our "overlay" of it.
function layer(id, type, source, sourceLayer, rest) {
  return { id, type, source, 'source-layer': sourceLayer, ...rest };
}

function area(id, sourceLayer, kinds, fill, rest = {}) {
  return layer(id, 'fill', 'protomaps', sourceLayer, {
    filter: all(isPolygon, is('kind', ...kinds)),
    paint: { 'fill-color': fill },
    ...rest,
  });
}

function line(id, source, sourceLayer, filter, paint, rest = {}) {
  return layer(id, 'line', source, sourceLayer, {
    filter,
    ...rest,
    layout: { 'line-cap': 'round', 'line-join': 'round', ...rest.layout },
    paint,
  });
}

// Dashes need flat ends, or round caps close the gaps.
function dashed(id, source, sourceLayer, filter, paint, rest = {}) {
  return line(id, source, sourceLayer, filter, paint, { ...rest, layout: { 'line-cap': 'butt' } });
}

// ---- roads -----------------------------------------------------------------

const roadWidth = {
  main: [[5, 1.2], [8, 2.6], [11, 4], [14, 8], [17, 18]],
  state: [[5, 0.7], [8, 1.7], [11, 3], [14, 6.5], [17, 15]],
  local: [[8, 0.6], [11, 1.4], [14, 4], [17, 11]],
};
const NUMBERS_FOLLOW_ROADS = 11;
const villageLayout = { 'icon-size': 0.55, 'text-radial-offset': 0.45, 'text-padding': 1 };
const villagePaint = { 'text-halo-width': 0.8 };

// Extra width of the dark edge, both sides together.
const EDGE = 1.4;

const roadClass = (value) => all(['==', get('class'), value]);

function road(id, value, paint) {
  return line(id, 'overlay', 'roads', roadClass(value), paint, {
    layout: { 'line-sort-key': ['case', isLink, 0, 1] },
  });
}

const edge = (value, edgeColor) =>
  road(`${value}-road-edge`, value, {
    'line-color': edgeColor,
    'line-width': byZoom(...roadWidth[value].map(([zoom, width]) => [zoom, width + EDGE])),
  });

const fill = (value, fillColor) =>
  road(`${value}-road`, value, { 'line-color': fillColor, 'line-width': byZoom(...roadWidth[value]) });

// ---- labels ----------------------------------------------------------------

function label(id, source, sourceLayer, filter, { layout, paint, ...rest }) {
  return layer(id, 'symbol', source, sourceLayer, {
    filter,
    ...rest,
    layout: { 'text-field': name, 'text-font': regular, ...layout },
    // A halo wide for its type size fills a box behind the whole name, which shows
    // over forest and water: small names set a narrower one.
    paint: { 'text-color': color.text, 'text-halo-color': color.paper, 'text-halo-width': 1.1, ...paint },
  });
}

// A highway number in a white shield.
function roadNumber(id, sourceLayer, { layout, ...rest }) {
  return label(id, 'overlay', sourceLayer, rest.filter, {
    ...rest,
    layout: {
      'text-field': get('label'),
      'text-font': medium,
      'text-size': 7.5,
      // The blank shield stretches to fit numbers of any length.
      'icon-image': 'generic_shield-5char',
      'icon-text-fit': 'both',
      'icon-text-fit-padding': [0, 1.5, 0, 1.5],
      ...layout,
    },
    paint: { 'text-halo-width': 0 },
  });
}

// A town or village: dot and name, with the name moved to whichever side has
// room. Where there is no room at all, the place is left off.
function town(id, ranks, font, size, { layout, paint, filter, ...rest } = {}) {
  return label(id, 'overlay', 'places', filter ? all(is('rank', ...ranks), filter) : is('rank', ...ranks), {
    ...rest,
    layout: {
      'icon-image': ['case', ['==', get('capital'), 'yes'], 'capital', 'townspot'],
      'icon-size': 0.75,
      'text-font': font,
      'text-size': byZoom(...size),
      'text-variable-anchor': ['left', 'right', 'bottom', 'top'],
      'text-radial-offset': 0.55,
      'text-justify': 'auto',
      'symbol-sort-key': get('sort_key'),
      ...layout,
    },
    paint,
  });
}

// An area's name in spaced capitals.
function region(id, kinds, size, textColor, rest) {
  return label(id, 'protomaps', 'places', is('kind', ...kinds), {
    ...rest,
    layout: {
      'text-font': medium,
      'text-size': size,
      'text-transform': 'uppercase',
      'text-letter-spacing': 0.3,
    },
    paint: { 'text-color': textColor, 'text-opacity': 0.75 },
  });
}

const style = {
  version: 8,
  // Relative paths: TileServer GL reads fonts and sprites from its own folders.
  glyphs: '{fontstack}/{range}.pbf',
  sprite: 'v4/light',
  sources: {
    // The "protomaps" and "overlay" entries under "data" in config.json.
    protomaps: { type: 'vector', url: 'pmtiles://{protomaps}', attribution: '© OpenStreetMap' },
    overlay: { type: 'vector', url: 'pmtiles://{overlay}', attribution: '© OpenStreetMap' },
  },
  layers: [
    { id: 'sea', type: 'background', paint: { 'background-color': color.water } },
    area('land', 'earth', ['earth', 'island'], color.paper),
    area('urban-overview', 'landcover', ['urban_area'], color.urban),
    area('green', 'landuse', ['forest', 'wood', 'park', 'national_park', 'nature_reserve'], color.green),
    area('urban', 'landuse', ['residential', 'commercial', 'industrial'], color.urban),
    area('airport', 'landuse', ['aerodrome'], color.airport),

    layer('water', 'fill', 'protomaps', 'water', {
      filter: isPolygon,
      paint: { 'fill-color': color.water },
    }),
    line('water-edge', 'protomaps', 'water', isPolygon, { 'line-color': color.waterEdge, 'line-width': 0.6 }),
    line('river', 'protomaps', 'water', all(isLine, is('kind', 'river', 'canal')), {
      'line-color': color.waterEdge,
      'line-width': byZoom([8, 0.7], [14, 2.5]),
    }),
    line('stream', 'protomaps', 'water', all(isLine, is('kind', 'stream')), {
      'line-color': color.waterEdge,
      'line-width': 0.6,
    }, { minzoom: 12 }),

    area('building', 'buildings', ['building', 'building_part'], color.building, { minzoom: 14 }),

    // Borders go under the roads, so a road along a border stays readable.
    dashed('municipio-border', 'overlay', 'borders', all(isLine), {
      'line-color': color.municipioBorder,
      'line-width': byZoom([7, 0.6], [10, 1], [14, 1.5]),
      'line-dasharray': [3, 2],
    }),
    line('state-border-tint', 'protomaps', 'boundaries', all(['==', get('kind'), 'region']), {
      'line-color': color.borderTint,
      'line-width': 7,
      'line-opacity': 0.35,
    }),
    line('country-border-tint', 'protomaps', 'boundaries', all(['==', get('kind'), 'country']), {
      'line-color': color.borderTint,
      'line-width': 12,
      'line-opacity': 0.45,
    }),
    dashed('state-border', 'protomaps', 'boundaries', all(['==', get('kind'), 'region']), {
      'line-color': color.stateBorder,
      'line-width': 1.6,
      'line-dasharray': [5, 2, 1, 2],
    }),
    dashed('country-border', 'protomaps', 'boundaries', all(['==', get('kind'), 'country']), {
      'line-color': color.countryBorder,
      'line-width': 2.6,
      'line-dasharray': [6, 2, 1, 2],
    }),

    dashed('ferry', 'overlay', 'roads', roadClass('ferry'), {
      'line-color': color.ferry,
      'line-width': 1.4,
      'line-dasharray': [4, 3],
    }),
    dashed('track', 'protomaps', 'roads', all(['==', get('kind'), 'path'], ['==', get('kind_detail'), 'track']), {
      'line-color': color.minorRoad,
      'line-width': byZoom([12, 0.6], [16, 1.8]),
      'line-dasharray': [3, 2],
    }, { minzoom: 12 }),
    line('service-road', 'protomaps', 'roads',
      all(['==', get('kind'), 'minor_road'], ['==', get('kind_detail'), 'service']),
      { 'line-color': color.minorRoad, 'line-width': byZoom([14, 0.6], [17, 4]) }, { minzoom: 14 }),
    line('minor-road', 'protomaps', 'roads',
      all(['==', get('kind'), 'minor_road'], ['!=', get('kind_detail'), 'service']),
      { 'line-color': color.minorRoad, 'line-width': byZoom([12, 0.6], [14, 2], [17, 7]) }, { minzoom: 12 }),

    // Footways, steps, cycleways and paths through parks: the trip log is walked as much
    // as driven, and a walking track needs the path it follows. Left off the printed
    // maps, where they would only clutter a day-sized page.
    ...(target === 'web'
      ? [dashed('footpath', 'protomaps', 'roads',
        all(['==', get('kind'), 'path'], ['!=', get('kind_detail'), 'track']),
        { 'line-color': color.footpath, 'line-width': byZoom([14, 0.5], [17, 1.6]), 'line-dasharray': [2, 1.5] },
        { minzoom: 14 })]
      : []),

    // All edges before all fills, so crossings join cleanly.
    edge('state', color.stateRoadEdge),
    edge('main', color.mainRoadEdge),
    fill('local', color.localRoad),
    fill('state', color.stateRoad),
    fill('main', color.mainRoad),

    // Labels: where two collide, the layer further down this list wins.
    label('river-name', 'protomaps', 'water', all(isLine, is('kind', 'river')), {
      layout: { 'symbol-placement': 'line', 'text-font': italic, 'text-size': 10.5 },
      paint: { 'text-color': color.waterText },
    }),
    label('water-name', 'protomaps', 'water', ['==', ['geometry-type'], 'Point'], {
      layout: { 'text-font': italic, 'text-size': 12, 'text-letter-spacing': 0.1, 'text-max-width': 6 },
      paint: { 'text-color': color.waterText, 'text-halo-color': color.water },
    }),
    label('street-name', 'protomaps', 'roads', is('kind', 'major_road', 'minor_road'), {
      minzoom: 13,
      layout: { 'symbol-placement': 'line', 'text-size': 10 },
    }),
    // The smallest names only fill the room left by everything below. Raise a
    // minzoom to thin them out: a whole-day map is drawn around zoom 8.
    // icon-padding is the empty space a place needs around its dot: more of it
    // thins out crowded country and changes little where places are far apart.
    // (text-padding would also push each name away from its dot.)
    town('hamlet', ['hamlet'], regular, [[8, 8], [12, 10.5]], {
      minzoom: 8,
      layout: { 'icon-size': 0.45, 'text-radial-offset': 0.4, 'text-padding': 1, 'icon-padding': 12 },
      paint: { 'text-color': color.mutedText, 'text-halo-width': 0.7 },
    }),
    town('village', ['village'], regular, [[8, 9], [12, 12]], {
      minzoom: 7.8,
      filter: ['!', ['has', 'route']],
      layout: { ...villageLayout, 'icon-padding': 5 },
      paint: villagePaint,
    }),
    region('neighbourhood', ['neighbourhood', 'macrohood'], 10, color.mutedText, { minzoom: 12 }),
    // Close up, numbers follow their road; further out they sit on chosen spots
    // (see make-overlay.mjs).
    roadNumber('road-number-close', 'roads', {
      filter: all(['has', 'label'], ['!', isLink], is('class', 'main', 'state')),
      minzoom: NUMBERS_FOLLOW_ROADS,
      layout: {
        'symbol-placement': 'line',
        'symbol-spacing': 350,
        'text-rotation-alignment': 'viewport',
        'icon-rotation-alignment': 'viewport',
        // Room around each shield keeps a long road from filling up with them.
        'icon-padding': 12,
        'text-padding': 12,
      },
    }),
    roadNumber('road-number', 'numbers', {
      filter: ['has', 'label'],
      maxzoom: NUMBERS_FOLLOW_ROADS,
      layout: { 'icon-padding': 5, 'text-padding': 3, 'symbol-sort-key': get('priority') },
    }),
    // Villages the trip passes through are named ahead of road numbers and other
    // villages, and on longer days too.
    town('route-village', ['village'], regular, [[8, 9], [12, 12]], {
      minzoom: 7,
      filter: ['has', 'route'],
      layout: { ...villageLayout, 'text-variable-anchor': ['left', 'right', 'bottom', 'top', 'bottom-left',
        'bottom-right', 'top-left', 'top-right'] },
      paint: villagePaint,
    }),
    region('state-name', ['region'], 13, color.stateBorder, { maxzoom: 10 }),
    region('country-name', ['country'], 16, color.countryBorder, { maxzoom: 7 }),
    town('town', ['town'], medium, [[5, 9], [8, 11.5], [12, 15]]),
    town('city', ['city'], medium, [[5, 11], [8, 15], [12, 20]]),
  ],
};

// Multiplies a number, or the values of a zoom-interpolated number: stops are
// [zoom, value, zoom, value...] after the three leading elements.
function scaled(value, factor) {
  if (typeof value === 'number') return value * factor;
  if (Array.isArray(value) && value[0] === 'interpolate') {
    return value.map((item, index) => (index > 3 && index % 2 === 0 ? item * factor : item));
  }
  return value;
}

const isBorder = (item) => item.type === 'line' && /^(country|state)-border(-tint)?$/.test(item.id);
const isRoad = (item) => item.type === 'line' && item['source-layer'] === 'roads' && /-road(-edge)?$/.test(item.id);
for (const item of style.layers) {
  if (tuning.labelScale !== 1 && item.type === 'symbol') {
    item.layout['text-size'] = scaled(item.layout['text-size'], tuning.labelScale);
  }
  if (tuning.borderScale && isBorder(item)) {
    const width = item.paint['line-width'];
    item.paint['line-width'] = ['interpolate', ['linear'], ['zoom'],
      ...tuning.borderScale.flatMap(([zoom, factor]) => [zoom, width * factor])];
  }
  if (tuning.roadScale !== 1 && isRoad(item)) {
    item.paint['line-width'] = scaled(item.paint['line-width'], tuning.roadScale);
  }
}

// Names collide only with each other, so leaving the rest out moves none of them.
const isLabel = (item) => item.type === 'symbol';
if (part !== 'web') style.layers = style.layers.filter((item) => isLabel(item) === (part === 'labels'));

process.stdout.write(JSON.stringify(style));
