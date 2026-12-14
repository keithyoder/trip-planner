// Following the car and drawing the drive on the live view. The map is created
// in two places (the view's inline script and dashboard_channel.js), so what
// both need lives here.
import L from "leaflet"

// Zoom used on the first fix, and by the button when the map is far out.
const STREET_ZOOM = 17
const NEAR_ENOUGH_ZOOM = 13

// Keeps the car in the middle until the viewer moves or zooms the map, then
// stays put until the button is tapped.
export function followCar(map, latLng) {
  map.carFollower ||= createFollower(map)
  map.carFollower.moveTo(latLng)
}

function createFollower(map) {
  const button = document.getElementById("recenter")
  let following = true
  let ours = false // a zoom we asked for is not the viewer's
  let last = null

  const centre = (zoom) => {
    ours = true
    // A change of zoom is not animated, so that its event fires while `ours` is set.
    map.setView(last, zoom, zoom === map.getZoom() ? {} : { animate: false })
    ours = false
  }
  const follow = (on) => {
    following = on
    if (button) button.hidden = on
  }

  map.on("dragstart autopanstart", () => follow(false))
  map.on("zoomstart", () => { if (!ours) follow(false) })
  map.on("keydown", (event) => { if (event.originalEvent.key.startsWith("Arrow")) follow(false) })

  if (button) {
    button.hidden = true
    button.onclick = () => {
      follow(true)
      centre(map.getZoom() < NEAR_ENOUGH_ZOOM ? STREET_ZOOM : map.getZoom())
    }
  }

  return {
    moveTo(latLng) {
      const first = last === null
      last = latLng
      if (!following) return

      centre(first && map.getZoom() < NEAR_ENOUGH_ZOOM ? STREET_ZOOM : map.getZoom())
    }
  }
}

// Magenta and purple stand apart from the map's parks, roads and water; the
// white edge keeps them readable over all three.
const LINES = {
  current: { color: "#e6007e", weight: 6 },
  earlier: { color: "#5b2a86", weight: 5 },
  // Ferries and trains: dashed, being neither our driving nor our walking.
  carried: { color: "#e6007e", weight: 5, dashArray: "6 10" }
}

export function tripLine(points, kind) {
  const style = LINES[kind]

  return L.featureGroup([
    // Unbroken under a dashed line, so that a tap between the dashes still lands.
    L.polyline(points, { color: "#ffffff", weight: style.weight + 3, opacity: 1 }),
    L.polyline(points, { ...style, opacity: 1 })
  ])
}
