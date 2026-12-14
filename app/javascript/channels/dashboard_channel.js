import consumer from "./consumer"
import { addTileLayer } from "../utils/tile_layer"
import { followCar, tripLine } from "../utils/live_map"

const DISTANCE_UNIT = document.querySelector('meta[name="distance-unit"]')?.content || 'km'

// Rails' bare "pt" locale means Brazilian Portuguese in this app, not
// European Portuguese -- Intl needs the region to pick the right
// thousands/decimal separator convention (pt-BR uses '.' for thousands,
// ',' for decimals; pt-PT differs).
const RAW_LOCALE = document.querySelector('meta[name="app-locale"]')?.content || 'en'
const APP_LOCALE = RAW_LOCALE === 'pt' ? 'pt-BR' : RAW_LOCALE

function formatNumber(value) {
  return new Intl.NumberFormat(APP_LOCALE).format(value)
}

// Glyph per on-foot activity. A log with no situation (stationary, unknown) says
// nothing about how we are moving, so it keeps whatever icon is showing instead of
// flipping back to the car.
const MARKER_KINDS = {
  automotive: 'car',
  driving: 'car',
  walking: 'bi-person-walking',
  running: 'bi-person-running',
  cycling: 'bi-bicycle'
}

// The server's `situation` decides taxi vs our own car, which the phone's
// "automotive" cannot (see Dashboard::Situation). On foot, the phone's own
// activity picks walking/running/cycling.
function markerKindFor(data) {
  if (data.situation === 'taxi') return 'bi-taxi-front'
  if (data.situation === 'driving') return 'car'
  if (data.situation === 'on_foot') return MARKER_KINDS[data.transport_mode]
  return undefined
}

// The car is an image that rotates with the heading. People and bikes are glyphs in a
// round badge that never rotates: a walking figure turned to a compass heading looks wrong.
function markerIcon(kind) {
  const html = kind === 'car'
    ? `<div class="car-icon-container"><img src="${window.car_icon_path}" alt="car" /></div>`
    : `<div class="person-icon-container"><i class="bi ${kind}"></i></div>`

  return L.divIcon({ html, className: 'car-marker', iconSize: [32, 32], iconAnchor: [16, 16] })
}

// Dashboard Data Fetcher class
class DashboardDataFetcher {
  constructor() {
    this.isInitialized = false
  }

  async initialize() {
    if (this.isInitialized) {
      console.log("ℹ️ Dashboard already initialized")
      return
    }

    try {
      const data = await this.fetchDashboardData()
      if (data) {
        this.updateDashboard(data)
        this.isInitialized = true
      }
    } catch (error) {
      console.error("❌ Failed to fetch initial dashboard data:", error)
    }
  }

  async fetchDashboardData() {
    try {
      const response = await fetch('/dashboard.json')
      if (!response.ok) {
        throw new Error(`HTTP error! status: ${response.status}`)
      }
      const data = await response.json()
      console.log("📦 Fetched dashboard data:", data)
      return data
    } catch (error) {
      console.error("❌ Error fetching dashboard data:", error)
      return null
    }
  }

  updateDashboard(data) {
    // Store data globally for map initialization
    window.initialDashboardData = data
    
    // Update all dashboard widgets with initial data
    if (window.dashboardChannel) {
      window.dashboardChannel.updateDashboardWidgets(data)
    }
    
    // If map already initialized, update it
    if (window.mapInitialized && window.updateMapWithData) {
      window.updateMapWithData(data)
    } else {
      // Initialize map if not yet done
      if (window.dashboardChannel) {
        window.dashboardChannel.initializeMap()
      }
    }
  }
}

// Only initialize dashboard channel if we're on the dashboard page
function isDashboardPage() {
  return document.getElementById('dashboard-container') !== null
}

// Initialize dashboard only on dashboard pages
function initializeDashboard() {
  if (!isDashboardPage()) {
    console.log("ℹ️ Not on dashboard page, skipping dashboard initialization")
    return
  }

  console.log("🚀 Initializing dashboard...")

  // Initialize global data fetcher if not already created
  if (!window.dashboardDataFetcher) {
    window.dashboardDataFetcher = new DashboardDataFetcher()
  }

  // Create dashboard channel subscription if not already created
  if (!window.dashboardChannel) {
    window.dashboardChannel = consumer.subscriptions.create("DashboardChannel", {
      connected() {
        console.log("✅ Connected to dashboard channel")
        this.startConnectionMonitor()
        
        // Initialize trip tracking
        if (!window.currentTripPoints) {
          window.currentTripPoints = []
        }
        
        // Initialize GPS collapse after a short delay to ensure DOM is ready
        setTimeout(() => {
          this.initGPSCollapse()
        }, 200)
      },

      disconnected() {
        console.log("❌ Disconnected from dashboard channel")
        this.stopConnectionMonitor()
      },

      received(data) {
        window.lastTelemetryUpdate = Date.now()
        const justStartedTravelling = data.travelling && !window.wasTravelling
        const justLeftCar = data.car && !window.wasAway
        window.wasAway = !!data.car

        this.updateDashboardWidgets(data)
        if (justLeftCar) this.refreshDrives()

        // News of the parked car only: nothing about our own track.
        if (data.car_only) return

        if (data.gps && data.travelling) {
          if (justStartedTravelling && window.dashboardDataFetcher) {
            // Trip just got confirmed — backfill the points we missed during the debounce window
            console.log('🚗 Trip confirmed, backfilling full trip history')
            window.dashboardDataFetcher.fetchDashboardData().then(freshData => {
              if (freshData) {
                window.currentTripPoints = freshData.trip_points || []
                this.updateTripPolyline()
              }
            })
          } else {
            window.currentTripPoints.push([data.gps.lat, data.gps.lon])
            this.updateTripPolyline()
          }
        }

        window.wasTravelling = !!data.travelling
      },

      updateDashboardWidgets(data) {
        console.log("🔄 Updating dashboard with data:", data)
        
        if (!data) {
          console.error("❌ Dashboard data is null or undefined")
          return
        }
        
        window.lastTelemetryUpdate = new Date(data.timestamp).getTime()
        
        // "automotive" from the phone is a taxi or our car; the server tells which.
        const mode = data.situation === 'taxi' ? 'taxi' : data.transport_mode
        window.engineOn = data.engine_on
        // The parked car says nothing about how we are moving, until we have stopped.
        const aboutUs = !data.car_only || !data.travelling
        if (aboutUs) this.updateTravellingStatus(data.travelling, mode)
        if (!data.car_only) this.updateMarkerMode(data)
        this.updateParkedCar(data.car)
        this.updateOdometer(data.distance || 0)
        
        if (data.gps && data.gps.direction) {
          this.updateHeadingIndicator(data.gps.direction, data.travelling, data.speed)
          if (data.travelling && data.gps.heading !== undefined) {
            this.rotateCarIcon(data.gps.heading)
          }
        }

        if (aboutUs) this.updateSpeedCircle(data.speed, data.travelling)
        if (!data.car_only) this.updateElevationIndicator(data.elevation)
        
        if (data.gps) {
          this.updateGPSWidget(data.gps)
        }
        
        this.updateEnginePanel(data.engine, data.timestamp)

        if (data.weather) {
          this.updateWeatherWidget(data.weather)
        }
        
        if (window.dashboardMap && data.gps) {
          this.updateMapLocation(data.gps)
        }
        
        if (data.trip_points !== undefined) {
          window.currentTripPoints = data.trip_points
          console.log(`📍 Syncing ${window.currentTripPoints.length} trip point(s)`)
          this.updateTripPolyline()
        }
        
        if (data.todays_trips && data.todays_trips.trips) {
          this.plotTodaysTrips(data.todays_trips.trips)
        }
      },

      // Shared container for the top-right widget stack (heading, speed,
      // elevation). All three append into this via flex column layout, so
      // removing any one of them (e.g. speed-circle when stale) closes
      // the gap automatically instead of leaving a hole or needing pixel
      // math in JS.
      getWidgetsRightContainer() {
        let container = document.getElementById('dashboard-widgets-right')
        if (!container) {
          container = document.createElement('div')
          container.id = 'dashboard-widgets-right'
          document.getElementById('dashboard-container').appendChild(container)
        }
        return container
      },

      updateElevationIndicator(elevation) {
        if (elevation && elevation.value !== undefined) {
          window.lastKnownElevation = elevation
        }

        let elevationIndicator = document.getElementById('elevation-indicator')
        const toShow = window.lastKnownElevation

        if (!toShow) {
          if (elevationIndicator) elevationIndicator.remove()
          return
        }

        const rounded = formatNumber(Math.round(toShow.value))

        if (!elevationIndicator) {
          elevationIndicator = document.createElement('div')
          elevationIndicator.id = 'elevation-indicator'
          elevationIndicator.innerHTML = `
            <div class="elevation-value">${rounded}</div>
            <div class="elevation-unit">${toShow.unit}</div>
          `
          this.getWidgetsRightContainer().appendChild(elevationIndicator)
        } else {
          const valueEl = elevationIndicator.querySelector('.elevation-value')
          if (valueEl) valueEl.textContent = rounded
          const unitEl = elevationIndicator.querySelector('.elevation-unit')
          if (unitEl) unitEl.textContent = toShow.unit
        }
      },

      updateTravellingStatus(isTravelling, transportMode) {
        const statusElement = document.getElementById('travelling-status')
        if (!statusElement) {
          console.warn("⚠️ travelling-status element not found")
          return
        }

        const badge = statusElement.querySelector('.badge')
        if (!badge) {
          console.warn("⚠️ badge element not found inside travelling-status")
          return
        }

        badge.classList.remove('bg-success', 'bg-primary', 'bg-secondary', 'bg-warning', 'text-dark', 'text-white')

        const isStale = window.lastTelemetryUpdate &&
                      (Date.now() - window.lastTelemetryUpdate) > 5 * 60 * 1000

        // The view carries the badge's words in the page's language.
        const LABELS = JSON.parse(statusElement.dataset.labels)
        const MODE_ICONS  = { automotive: 'bi-car-front', driving: 'bi-car-front', taxi: 'bi-taxi-front', walking: 'bi-person-walking', running: 'bi-person-running', cycling: 'bi-bicycle' }
        const show = (classes, icon, label) => {
          badge.classList.add(...classes)
          badge.innerHTML = `<i class="bi ${icon} me-1"></i>${label}`
        }

        if (isTravelling) {
          const mode = transportMode || 'driving'
          const label = LABELS[mode] || (mode.charAt(0).toUpperCase() + mode.slice(1))
          show(['bg-success', 'text-white'], MODE_ICONS[mode] || 'bi-car-front', label)
        } else if (isStale || !window.lastTelemetryUpdate) {
          show(['bg-warning', 'text-dark'], 'bi-exclamation-triangle', LABELS.not_connected)
        } else if (window.engineOn) {
          show(['bg-primary', 'text-white'], 'bi-car-front-fill', LABELS.idling)
        } else {
          show(['bg-secondary', 'text-white'], 'bi-p-circle', LABELS.parked)
        }
      },

      updateOdometer(distanceKm) {
        const value = DISTANCE_UNIT === 'miles' ? distanceKm * 0.621371 : distanceKm
        const container = document.querySelector('.odometer-container')
        if (!container) return
        
        const digits = value.toFixed(1).padStart(7, '0').split('')
        
        container.innerHTML = digits.map(digit => {
          if (digit === '.') {
            return '<div class="odometer-separator">.</div>'
          } else {
            return `<div class="odometer-digit">${digit}</div>`
          }
        }).join('')
      },
    
      updateHeadingIndicator(direction, travelling, speed) {
        let headingIndicator = document.getElementById('heading-indicator')
        const speedRounded = speed ? Math.round(speed.value) : 0
        
        const isStale = window.lastTelemetryUpdate && 
                        (Date.now() - window.lastTelemetryUpdate) > 5 * 60 * 1000
        
        console.log(`🧭 Heading: ${direction}, Travelling: ${travelling}, Speed: ${speedRounded}${speed?.unit || ''}, Stale: ${isStale}`)
        
        if (!isStale && direction) {
          if (!headingIndicator) {
            console.log(`✨ Creating heading indicator: ${direction}`)
            headingIndicator = document.createElement('div')
            headingIndicator.id = 'heading-indicator'
            headingIndicator.innerHTML = `
              <div class="heading-direction">${direction}</div>
            `
            this.getWidgetsRightContainer().appendChild(headingIndicator)
          } else {
            console.log(`🔄 Updating heading indicator: ${direction}`)
            const directionElement = headingIndicator.querySelector('.heading-direction')
            if (directionElement) directionElement.textContent = direction
          }
        } else {
          if (headingIndicator) {
            console.log(`🚫 Removing heading indicator (stale: ${isStale})`)
            headingIndicator.remove()
          }
        }
      },

      updateSpeedCircle(speed, travelling) {
        let speedCircle = document.getElementById('speed-circle')
        const speedRounded = speed ? formatNumber(Math.round(speed.value)) : formatNumber(0)
        const speedUnit = speed?.unit || 'km/h'
        
        const isStale = window.lastTelemetryUpdate && 
                        (Date.now() - window.lastTelemetryUpdate) > 5 * 60 * 1000
        
        if (!isStale) {
          if (!speedCircle) {
            speedCircle = document.createElement('div')
            speedCircle.id = 'speed-circle'
            speedCircle.innerHTML = `
              <div class="speed-circle-value">${speedRounded}</div>
              <div class="speed-circle-unit">${speedUnit}</div>
            `
            this.getWidgetsRightContainer().appendChild(speedCircle)
          } else {
            const speedValue = speedCircle.querySelector('.speed-circle-value')
            if (speedValue) speedValue.textContent = speedRounded
            const speedUnitEl = speedCircle.querySelector('.speed-circle-unit')
            if (speedUnitEl) speedUnitEl.textContent = speedUnit
          }
        } else {
          if (speedCircle) {
            speedCircle.remove()
          }
        }
      },

      updateGPSWidget(gps) {
        const elements = {
          lat: document.getElementById('gps-latitude'),
          lon: document.getElementById('gps-longitude'),
          alt: document.getElementById('gps-altitude'),
          satellites: document.getElementById('gps-satellites')
        }
        
        if (elements.lat) elements.lat.textContent = gps.lat.toFixed(5)
        if (elements.lon) elements.lon.textContent = gps.lon.toFixed(5)
        if (elements.alt) elements.alt.textContent = `${formatNumber(Math.round(gps.altitude || 0))} ${gps.altitude_unit || 'm'}`
        if (elements.satellites) elements.satellites.textContent = gps.satellites || 0
      },

      // Readings only while the engine runs. They are blanked after two minutes
      // of silence, so an old temperature never passes for the current one.
      updateEnginePanel(engine, timestamp) {
        const panel = document.getElementById('engine-panel')
        if (!panel) return

        clearTimeout(this.engineTimeout)
        const age = Date.now() - new Date(timestamp).getTime()
        const stale = !(age < 2 * 60 * 1000)

        panel.classList.toggle('is-off', stale || !engine)
        panel.querySelector('.engine-status').textContent = stale ? panel.dataset.noData : panel.dataset.off
        if (stale || !engine) return

        const set = (name, text, level) => {
          const tile = panel.querySelector(`[data-engine="${name}"]`)
          tile.querySelector('.engine-value').textContent = text
          tile.dataset.level = level || 'normal'
        }
        const number = (value) => (value === null || value === undefined ? '--' : formatNumber(value))

        set('coolant', engine.coolant ? `${number(engine.coolant.value)} ${engine.coolant.unit}` : '--', engine.coolant?.level)
        set('battery', engine.battery ? `${number(engine.battery.value)} V` : '--', engine.battery?.low ? 'hot' : 'normal')
        set('rpm', number(engine.rpm))
        set('load', engine.load === null ? '--' : `${number(engine.load)}%`)
        panel.querySelector('.engine-bar span').style.width = `${Math.min(engine.load || 0, 100)}%`

        this.engineTimeout = setTimeout(() => this.updateEnginePanel(null, 0), 2 * 60 * 1000 - Math.max(age, 0))
      },

      updateWeatherWidget(weather) {
        const elements = {
          temp: document.getElementById('weather-temperature'),
          humidity: document.getElementById('weather-humidity'),
          dewpoint: document.getElementById('weather-dewpoint'),
          pressure: document.getElementById('weather-pressure')
        }
        
        if (elements.temp && weather.temperature !== undefined && weather.temperature !== null) {
          elements.temp.innerHTML = `${weather.temperature.toFixed(1)}<span class="widget-unit-small">°C</span>`
        }
        if (elements.humidity && weather.humidity !== undefined && weather.humidity !== null) {
          elements.humidity.innerHTML = `${weather.humidity}<span class="widget-unit-small">%</span>`
        }
        if (elements.dewpoint && weather.dewpoint !== undefined && weather.dewpoint !== null) {
          elements.dewpoint.innerHTML = `${weather.dewpoint.toFixed(1)}<span class="widget-unit-small">°C</span>`
        }
        if (elements.pressure && weather.pressure !== undefined && weather.pressure !== null) {
          elements.pressure.innerHTML = `${formatNumber(weather.pressure.toFixed(1))}<span class="widget-unit-small">hPa</span>`
        }
      },

      initializeMap() {
        const mapElement = document.getElementById('map')
        if (!mapElement || window.mapInitialized) {
          console.log("ℹ️ Map already initialized or element not found")
          return
        }

        console.log("🗺️ Initializing dashboard map...")

        // Use initial data if available
        const data = window.initialDashboardData
        const lat = data?.gps?.lat || -23.5505
        const lon = data?.gps?.lon || -46.6333
        const zoom = data?.gps ? 16 : 2

        // Create map - use 'map' ID not 'dashboard-map'
        window.dashboardMap = L.map('map', {
          zoomControl: false
        }).setView([lat, lon], zoom)
        
        // Add zoom control to bottom right
        L.control.zoom({
          position: 'bottomright'
        }).addTo(window.dashboardMap)

        // Our own tiles, falling back to OpenStreetMap (see utils/tile_layer.js)
        addTileLayer(window.dashboardMap, { localTileUrl: mapElement.dataset.tileUrl || null })

        // Initialize trip points array
        if (!window.currentTripPoints) {
          window.currentTripPoints = []
        }

        // Add current location marker if we have GPS data
        if (data?.gps) {
          this.updateMarkerMode(data)
          this.updateMapLocation(data.gps)
          this.updateParkedCar(data.car)
          
          // Initialize heading if available and travelling
          if (data.travelling && data.gps.heading !== undefined) {
            this.rotateCarIcon(data.gps.heading)
          }
        }
        
        // Load existing trip points if available
        if (data?.trip_points && data.trip_points.length > 0) {
          console.log(`📍 Initializing map with ${data.trip_points.length} trip points`)
          window.currentTripPoints = data.trip_points
          this.updateTripPolyline()
        }
        
        // Plot today's completed trips if available
        if (data?.todays_trips && data.todays_trips.trips) {
          this.plotTodaysTrips(data.todays_trips.trips)
        }

        window.mapInitialized = true
        console.log("✅ Dashboard map initialized")

        // Set up update function for async data loading
        window.updateMapWithData = (newData) => {
          if (newData?.gps) {
            this.updateMarkerMode(newData)
            this.updateMapLocation(newData.gps)
            if (newData.travelling && newData.gps.heading !== undefined) {
              this.rotateCarIcon(newData.gps.heading)
            }            
          }

          // Load trip points if available
          window.currentTripPoints = newData.trip_points || [];
          if (window.dashboardChannel) {
            window.dashboardChannel.updateTripPolyline();
          }

          // Plot today's completed trips if available
          if (newData?.todays_trips && newData.todays_trips.trips) {
            this.plotTodaysTrips(newData.todays_trips.trips)
          }
        }
      },

      // While we are away on foot, the car keeps an icon of its own where we left it.
      updateParkedCar(car) {
        const map = window.dashboardMap
        if (!map) return

        if (!car) {
          window.parkedCarMarker?.remove()
          window.parkedCarMarker = null
          return
        }

        // Two cars on the map would say nothing: our own marker is a person now.
        if ((window.currentMarkerKind || 'car') === 'car') this.updateMarkerMode({ situation: 'on_foot', transport_mode: 'walking' })

        if (!window.parkedCarMarker || !map.hasLayer(window.parkedCarMarker)) {
          const label = document.getElementById('map').dataset.parkedLabel
          const icon = L.divIcon({ className: 'parked-car', html: `<img src="${window.car_icon_path}" alt=""><span>P</span>`, iconSize: [40, 40], iconAnchor: [20, 20] })
          window.parkedCarMarker = L.marker([car.lat, car.lon], { icon, title: label, alt: label, zIndexOffset: -100 }).addTo(map)
        } else {
          window.parkedCarMarker.setLatLng([car.lat, car.lon])
        }
      },

      // Leaving the car ends the drive, so it moves over to today's finished ones.
      // The server saves it just after sending the update that told us.
      refreshDrives() {
        setTimeout(async () => {
          const fresh = await window.dashboardDataFetcher?.fetchDashboardData()
          if (!fresh) return

          window.currentTripPoints = fresh.trip_points || []
          this.updateTripPolyline()
          this.plotTodaysTrips(fresh.todays_trips?.trips)
        }, 5000)
      },

      // Remembers the mode even before the marker exists, so the marker is created
      // with the right icon, and swaps the icon in place when the mode changes.
      updateMarkerMode(data) {
        const kind = markerKindFor(data)
        if (!kind || kind === window.currentMarkerKind) return

        window.currentMarkerKind = kind
        if (!window.currentMarker) return

        window.currentMarker.setIcon(markerIcon(kind))
        if (kind === 'car' && window.currentHeading !== undefined) {
          this.rotateCarIcon(window.currentHeading)
        }
      },

      updateMapLocation(gps) {
        if (!window.dashboardMap) return

        if (!window.currentMarker) {
          window.currentMarker = L.marker([gps.lat, gps.lon], { icon: markerIcon(window.currentMarkerKind || 'car') })
            .addTo(window.dashboardMap)
        } else {
          window.currentMarker.setLatLng([gps.lat, gps.lon])
        }
        
        followCar(window.dashboardMap, [gps.lat, gps.lon])
      },

      rotateCarIcon(heading) {
        if (!window.currentMarker) return
        
        // Store current heading
        window.currentHeading = heading
        
        // Get the marker icon element
        const icon = window.currentMarker._icon
        if (!icon) return
        
        // Find the car icon container
        const carContainer = icon.querySelector('.car-icon-container')
        if (!carContainer) return
        
        // Apply rotation
        carContainer.style.transform = `rotate(${heading}deg)`
        carContainer.style.transition = 'transform 0.3s ease'
      },

      updateTripPolyline() {
        if (!window.dashboardMap) return

        if (!window.currentTripPoints || window.currentTripPoints.length < 2) {
          if (window.currentTripPolyline) {
            window.dashboardMap.removeLayer(window.currentTripPolyline)
            window.currentTripPolyline = null
          }
          return
        }

        if (window.currentTripPolyline && window.dashboardMap.hasLayer(window.currentTripPolyline)) {
          window.currentTripPolyline.invoke('setLatLngs', window.currentTripPoints)
        } else {
          window.currentTripPolyline = tripLine(window.currentTripPoints, 'current').addTo(window.dashboardMap)
        }
      },

      plotTodaysTrips(trips) {
        if (!window.dashboardMap || !trips || trips.length === 0) {
          console.log("ℹ️ No trips to plot or map not ready")
          return
        }
        
        console.log(`🗺️ Plotting ${trips.length} completed trip(s) from today`)
        
        // Clear existing completed trips layer if it exists
        if (window.completedTripsLayer) {
          window.dashboardMap.removeLayer(window.completedTripsLayer)
        }
        
        // Create a layer group for completed trips
        window.completedTripsLayer = L.layerGroup().addTo(window.dashboardMap)
        
        trips.forEach((trip, index) => {
          if (!trip.coordinates || trip.coordinates.length < 2) {
            console.log(`⚠️ Trip ${index + 1} has insufficient coordinates`)
            return
          }
          
          const tripPolyline = tripLine(trip.coordinates, 'earlier')
          
          // Add popup with trip info
          const popupContent = `
            <div style="min-width: 200px;">
              <h6 class="mb-2">${trip.name || 'Trip ' + (index + 1)}</h6>
              <small class="d-block mb-1">
                <i class="bi bi-clock"></i> ${trip.duration_minutes} min
              </small>
              <small class="d-block mb-1">
                <i class="bi bi-speedometer"></i> ${trip.distance_km} km
              </small>
              <small class="d-block">
                <i class="bi bi-arrow-up-circle"></i> ${trip.avg_speed_kmh} km/h avg
              </small>
            </div>
          `
          
          tripPolyline.bindPopup(popupContent)
          window.completedTripsLayer.addLayer(tripPolyline)
        })
        
        // The drive under way stays on top of the earlier ones.
        window.currentTripPolyline?.invoke('bringToFront')
        
        console.log(`✅ Plotted ${trips.length} completed trip(s)`)
      },

      initGPSCollapse() {
        // Find the widget header - this is the clickable trigger
        const header = document.querySelector('.gps-widget .widget-header.clickable')
        const content = document.querySelector('.gps-widget .gps-details')
        const icon = document.querySelector('.gps-widget .collapse-icon')
        
        console.log('🔍 GPS Collapse Init - Elements found:', {
          header: !!header,
          content: !!content,
          icon: !!icon
        })
        
        if (!header || !content) {
          console.warn("⚠️ GPS collapse elements not found, will retry...")
          // Retry after a short delay if elements aren't ready yet
          setTimeout(() => this.initGPSCollapse(), 500)
          return
        }
        
        console.log("📍 Initializing GPS collapse functionality")
        
        // Remove any existing listeners to prevent duplicates
        const newHeader = header.cloneNode(true)
        header.parentNode.replaceChild(newHeader, header)
        
        newHeader.addEventListener('click', (e) => {
          e.preventDefault()
          e.stopPropagation()
          
          const isExpanded = content.classList.contains('expanded')
          
          console.log(`📍 GPS widget clicked, currently ${isExpanded ? 'expanded' : 'collapsed'}`)
          
          if (isExpanded) {
            content.classList.remove('expanded')
            content.classList.add('collapsed')
            if (icon) icon.classList.remove('expanded')
            console.log('📍 GPS info collapsed')
          } else {
            content.classList.remove('collapsed')
            content.classList.add('expanded')
            if (icon) icon.classList.add('expanded')
            console.log('📍 GPS info expanded')
          }
        })
        
        console.log("✅ GPS collapse functionality initialized")
      },

      startConnectionMonitor() {
        // Clear any existing monitor
        if (this.connectionMonitorInterval) {
          clearInterval(this.connectionMonitorInterval)
        }
        
        console.log("⏱️ Starting connection monitor (checks every 30 seconds)")
        
        this.connectionMonitorInterval = setInterval(() => {
          const now = Date.now()
          const lastUpdate = window.lastTelemetryUpdate || now
          const secondsSinceUpdate = Math.floor((now - lastUpdate) / 1000)
          const isStale = (now - lastUpdate) > 5 * 60 * 1000 // 5 minutes
          
          console.log(`🔍 Connection check: ${secondsSinceUpdate}s since last update, stale: ${isStale}`)
          
          if (isStale && window.lastTelemetryUpdate) {
            console.log("⚠️ Data is stale (>5 minutes), setting status to Not Connected")
            this.updateTravellingStatus(false)
          }
        }, 30000) // Check every 30 seconds
      },

      stopConnectionMonitor() {
        if (this.connectionMonitorInterval) {
          clearInterval(this.connectionMonitorInterval)
          this.connectionMonitorInterval = null
        }
      }
    })
    
    console.log("📺 Dashboard channel created")
  }
  
  // Fetch initial data after a brief delay
  setTimeout(() => {
    console.log("📥 Fetching initial dashboard data...")
    window.dashboardDataFetcher.initialize().then(() => {
      console.log("✅ Dashboard initialized with async data loading")
    }).catch(error => {
      console.error("❌ Failed to initialize dashboard:", error)
    })
  }, 100)
}

// Initialize on DOMContentLoaded
document.addEventListener('DOMContentLoaded', () => {
  initializeDashboard()
})

// Initialize on Turbo load
document.addEventListener('turbo:load', () => {
  initializeDashboard()
})