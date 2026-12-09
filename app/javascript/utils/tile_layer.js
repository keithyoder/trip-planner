// Our own tile server when `localTileUrl` is given, with OpenStreetMap as the fallback.
// The local server is only reachable while the production app is up and its map data
// covers just the route corridor, so if it is down the tiles error out and, after a few
// failures, we swap to OSM instead of leaving grey. Blank tiles outside the downloaded
// area are not errors, so they do not trigger the swap.
import L from "leaflet"

const MAX_TILE_ERRORS = 3;

export const OSM_TILE_URL = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
export const OSM_ATTRIBUTION = '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors';

export function addTileLayer(map, {
    localTileUrl = null,
    maxZoom = 19,
    tileLayerUrl = OSM_TILE_URL,
    attribution = OSM_ATTRIBUTION
} = {}) {
    const osm = () => L.tileLayer(tileLayerUrl, { maxZoom, attribution });

    if (!localTileUrl) {
        return osm().addTo(map);
    }

    const local = L.tileLayer(localTileUrl, { maxZoom, attribution }).addTo(map);

    let errors = 0;
    local.on('tileerror', () => {
        errors += 1;
        if (errors < MAX_TILE_ERRORS) return;
        console.warn('Local tile server failing, falling back to OpenStreetMap');
        local.off('tileerror');
        map.removeLayer(local);
        osm().addTo(map);
    });

    return local;
}
