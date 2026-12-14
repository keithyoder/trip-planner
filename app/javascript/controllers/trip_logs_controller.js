import { Controller } from "@hotwired/stimulus"
import L from "leaflet"
import { MapManager } from "../utils/map_manager"
import { tripLine } from "../utils/live_map"

export default class extends Controller {
  static targets = ["container"]

  lookupCount = 0

  connect() {
    const tripLogs = JSON.parse(this.containerTarget.dataset.tripLogs || '[]')
    const stops = JSON.parse(this.containerTarget.dataset.stops || '[]')

    this.mapManager = new MapManager(this.containerTarget, {
      center: [0, 0],
      zoom: 12,
      localTileUrl: this.containerTarget.dataset.tileUrl || null
    })

    if (tripLogs.length === 0) {
      console.warn("No trip logs for this day")
    } else {
      // One colour for the whole day: the pins say where one trip ends and the next begins.
      tripLogs.forEach(tripLog => {
        const kind = ['ferry', 'train'].includes(tripLog.mode) ? 'carried' : 'current'
        const line = tripLine(tripLog.coordinates, kind).addTo(this.mapManager.map)
        this.mapManager.polylines.push(line)
        this.attachPointHover(line, tripLog)
        line.bindPopup(this.tripContent(tripLog), { className: 'trip-summary-popup' })
      })

      // A trip ends where the car stopped moving and the next begins where it moved
      // again, so there is a short gap at every stop. Bridge it with a dashed line to
      // show the route is continuous and that the link is not recorded track.
      for (let i = 1; i < tripLogs.length; i++) {
        const previous = tripLogs[i - 1].coordinates
        const next = tripLogs[i].coordinates
        if (previous.length === 0 || next.length === 0) continue

        this.mapManager.addPolyline([previous[previous.length - 1], next[0]],
          { color: '#6c757d', weight: 3, opacity: 0.9, dashArray: '4 6' })
      }
    }

    stops.forEach(stop => this.addStop(stop))

    if (tripLogs.length > 0) {
      this.mapManager.fitPolylineBounds()
    } else {
      this.showParkedCar()
    }
  }

  // The trip's summary, with a choice of what it was for when that was detected wrong.
  tripContent(tripLog) {
    const box = this.readoutContent(tripLog.summary.title, tripLog.summary.rows)
    const { modes, modeLabel, detectedLabel } = this.containerTarget.dataset

    const form = document.createElement('form')
    form.method = 'post'
    form.action = `/trip_logs/${tripLog.id}`
    const hidden = (name, value) => {
      const input = Object.assign(document.createElement('input'), { type: 'hidden', name, value })
      form.append(input)
    }
    hidden('_method', 'patch')
    hidden('authenticity_token', document.querySelector('meta[name="csrf-token"]')?.content || '')

    const select = document.createElement('select')
    select.name = 'trip_log[chosen_mode]'
    select.className = 'form-select form-select-sm mt-2'
    select.setAttribute('aria-label', modeLabel)
    select.add(new Option(detectedLabel, ''))
    JSON.parse(modes).forEach(([value, label]) => select.add(new Option(label, value)))
    select.value = tripLog.chosen_mode || ''
    select.addEventListener('change', () => form.requestSubmit())

    form.append(select)
    box.append(form)
    return box
  }

  // A numbered pin, or the stop's own icon once someone has said what kind it was.
  addStop(stop) {
    const content = document.createElement('div')
    stop.visits.forEach(visit => {
      const box = this.readoutContent(visit.title, visit.rows)
      if (visit.edit_url) {
        const link = document.createElement('a')
        link.href = visit.edit_url
        link.textContent = this.containerTarget.dataset.editLabel
        box.append(link)
      }
      content.append(box)
    })

    this.stopMarker(stop).bindPopup(content, { className: 'trip-summary-popup' })
  }

  stopMarker(stop) {
    if (stop.stop_type) return this.mapManager.addWaypointMarker(stop.lat, stop.lon, stop.stop_type)

    const icon = L.divIcon({ className: 'stop-pin', html: `<span>${stop.label}</span>`, iconSize: [30, 30], iconAnchor: [15, 36], popupAnchor: [0, -34] })
    return this.mapManager.addMarker(stop.lat, stop.lon, { icon, alt: stop.visits[0].title })
  }

  // A day without a drive: the map goes to the car, or to its stops when we have
  // no position for it, rather than staying on the empty ocean at 0,0.
  showParkedCar() {
    const data = this.containerTarget.dataset.parkedCar
    if (!data) {
      this.mapManager.fitAllBounds()
      return
    }

    const car = JSON.parse(data)
    const icon = L.icon({ iconUrl: this.containerTarget.dataset.carIcon, iconSize: [40, 40], iconAnchor: [20, 20] })
    const label = document.createElement('div')
    label.textContent = car.label
    this.mapManager.addMarker(car.lat, car.lon, { icon, alt: car.label }).bindPopup(label).openPopup()
    this.mapManager.setView(car.lat, car.lon, 15)
  }

  // Hovering a trip shows what was recorded at that point: the time, speed, how we were
  // moving, and every other reading in the log. The line carries no per-point data, so
  // the server is asked. Each vertex of the drawn line is one recorded log, so we say
  // which vertex the mouse is nearest and the server finds the log; a trip saved before
  // that was kept is looked up by position instead. Clicking opens the trip's own
  // summary.
  attachPointHover(line, tripLog) {
    line.on('mousemove', event => this.queuePointLookup(tripLog, event.latlng))
    line.on('mouseout popupopen', () => this.hidePoint())
  }

  // Waits a moment after the mouse moves, and only asks about where it ended up, so a
  // sweep along the line does not send a request for every pixel.
  queuePointLookup(tripLog, latlng) {
    this.pendingPoint = { tripLog, latlng }
    if (this.pointTimer) return

    this.pointTimer = setTimeout(() => {
      this.pointTimer = null
      this.fetchPoint(this.pendingPoint)
    }, 100)
  }

  async fetchPoint({ tripLog, latlng }) {
    const vertex = tripLog.indexed ? this.nearestVertex(tripLog.coordinates, latlng) : null
    if (vertex !== null && vertex === this.shownVertex && tripLog.id === this.shownTrip) return

    this.lookup?.abort()
    this.lookup = new AbortController()
    const request = ++this.lookupCount
    const query = vertex === null ? `lat=${latlng.lat}&lon=${latlng.lng}` : `index=${vertex}`

    try {
      const response = await fetch(`/trip_logs/${tripLog.id}/point?${query}`, {
        headers: { Accept: 'application/json' },
        signal: this.lookup.signal
      })
      if (!response.ok) throw new Error(`Looking up the trip point failed: HTTP ${response.status}`)

      const point = await response.json()
      // The mouse may have moved on or left while this was on its way.
      if (request !== this.lookupCount) return

      // The dot goes on the line as it is drawn, which may be the matched line.
      if (vertex !== null) [point.lat, point.lon] = tripLog.coordinates[vertex]
      this.shownVertex = vertex
      this.shownTrip = tripLog.id
      this.showPoint(point)
    } catch (error) {
      if (error.name !== 'AbortError') throw error
    }
  }

  // The index of the vertex nearest the mouse. Flat distances, longitude scaled by
  // latitude: plenty for choosing between neighbouring vertices.
  nearestVertex(coordinates, latlng) {
    const scale = Math.cos(latlng.lat * Math.PI / 180)
    let best = 0
    let bestDistance = Infinity
    coordinates.forEach(([lat, lon], index) => {
      const distance = (lat - latlng.lat) ** 2 + ((lon - latlng.lng) * scale) ** 2
      if (distance < bestDistance) {
        bestDistance = distance
        best = index
      }
    })
    return best
  }

  showPoint(point) {
    const map = this.mapManager.map
    const position = [point.lat, point.lon]

    this.pointDot ??= L.circleMarker(position, {
      radius: 6, weight: 2, color: '#ffffff', fillColor: '#212529', fillOpacity: 1, interactive: false
    })
    this.pointTooltip ??= L.tooltip({ direction: 'top', offset: [0, -8], opacity: 0.96, className: 'trip-point-tooltip' })

    this.pointDot.setLatLng(position).addTo(map)
    this.pointTooltip.setLatLng(position).setContent(this.pointContent(point)).addTo(map)
  }

  pointContent(point) {
    return this.readoutContent(point.time, point.rows)
  }

  // A title over a table of label/value rows, for the hover readout and the trip summary.
  // Built from DOM nodes with textContent: the values are readings from the logs, and
  // they should never be parsed as HTML.
  readoutContent(titleText, rows) {
    const box = document.createElement('div')
    const title = document.createElement('strong')
    title.textContent = titleText
    box.append(title)

    const table = document.createElement('table')
    rows.forEach(({ label, value }) => {
      const row = table.insertRow()
      row.insertCell().textContent = label
      row.insertCell().textContent = value
    })
    box.append(table)
    return box
  }

  hidePoint() {
    clearTimeout(this.pointTimer)
    this.pointTimer = null
    this.lookup?.abort()
    this.lookupCount = (this.lookupCount || 0) + 1
    this.shownVertex = null
    this.pointDot?.remove()
    this.pointTooltip?.remove()
  }

  disconnect() {
    this.hidePoint()
    this.mapManager?.destroy()
  }
}