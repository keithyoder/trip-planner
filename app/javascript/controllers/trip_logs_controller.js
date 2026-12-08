import { Controller } from "@hotwired/stimulus"
import L from "leaflet"
import { MapManager } from "../utils/map_manager"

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
      const colors = ['#3388ff', '#e07800', '#7b2d8b', '#00aacc', '#e53935']
      tripLogs.forEach((tripLog, i) => {
        const line = this.mapManager.addPolyline(tripLog.coordinates, { color: colors[i % colors.length], weight: 4, opacity: 0.8 })
        this.attachPointHover(line, tripLog.id)
        line.bindPopup(this.readoutContent(tripLog.summary.title, tripLog.summary.rows), { className: 'trip-summary-popup' })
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

    stops.forEach(stop => {
      const marker = this.mapManager.addWaypointMarker(stop.lat, stop.lon, stop.stop_type, stop.name)
      marker.bindPopup(`
        <div style="text-align: center;">
          <strong>${stop.name}</strong><br>
          <small class="text-muted">${stop.duration_minutes} min</small><br>
          <a href="${stop.edit_url}">Edit</a>
        </div>
      `)
    })

    this.mapManager.fitPolylineBounds()
  }

  // Hovering a trip shows what was recorded at that spot: the time, speed, how we were
  // moving, and every other reading in the nearest log. The line carries no per-point
  // data, so the server looks the spot up. Clicking opens the trip's own summary instead.
  attachPointHover(line, tripLogId) {
    line.on('mousemove', event => this.queuePointLookup(tripLogId, event.latlng))
    line.on('mouseout popupopen', () => this.hidePoint())
  }

  // Waits a moment after the mouse moves, and only asks about where it ended up, so a
  // sweep along the line does not send a request for every pixel.
  queuePointLookup(tripLogId, latlng) {
    this.pendingPoint = { tripLogId, latlng }
    if (this.pointTimer) return

    this.pointTimer = setTimeout(() => {
      this.pointTimer = null
      this.fetchPoint(this.pendingPoint)
    }, 100)
  }

  async fetchPoint({ tripLogId, latlng }) {
    this.lookup?.abort()
    this.lookup = new AbortController()
    const request = ++this.lookupCount

    try {
      const response = await fetch(`/trip_logs/${tripLogId}/point?lat=${latlng.lat}&lon=${latlng.lng}`, {
        headers: { Accept: 'application/json' },
        signal: this.lookup.signal
      })
      if (!response.ok) throw new Error(`Looking up the trip point failed: HTTP ${response.status}`)

      const point = await response.json()
      // The mouse may have moved on or left while this was on its way.
      if (request === this.lookupCount) this.showPoint(point)
    } catch (error) {
      if (error.name !== 'AbortError') throw error
    }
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
    this.pointDot?.remove()
    this.pointTooltip?.remove()
  }

  disconnect() {
    this.hidePoint()
    this.mapManager?.destroy()
  }
}