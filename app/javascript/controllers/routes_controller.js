import { Controller } from "@hotwired/stimulus"
import L from "leaflet"
import { MapManager } from "../utils/map_manager"

// Bootstrap's lg: below it the route page's map is a preview that opens full screen.
const PHONE = "(max-width: 991.98px)"

// Connects to data-controller="routes"
export default class extends Controller {
  // expand and close exist only on the route page; the trip page uses this controller for its map alone.
  static targets = ["container", "expand", "close"]
  static values = {
    waypoints: Array
  }

  connect() {
    console.log("Routes controller connected");
    
    // Get data attributes from the target element
    const lon               = parseFloat(this.containerTarget.dataset.lon)
    const lat               = parseFloat(this.containerTarget.dataset.lat)
    const routeData         = this.containerTarget.dataset.route
    const surfaceData       = this.containerTarget.dataset.surfaceSegments
    const networkCoverageUrl = this.containerTarget.dataset.networkCoverageUrl
        
    this.mapManager = new MapManager(this.containerTarget, {
      center: [lat, lon],
      zoom: 17,
      localTileUrl: this.containerTarget.dataset.tileUrl || null
    });

    // Prefer surface-coded polylines; fall back to a plain blue polyline
    if (surfaceData && surfaceData.trim() !== '' && surfaceData !== 'null') {
      const segments = JSON.parse(surfaceData);
      if (segments.length > 0) {
        this.mapManager.addSurfacePolylines(segments);
        this.mapManager.addSurfaceLegend(segments);
      } else if (routeData && routeData.trim() !== '' && routeData !== 'null' && routeData !== 'undefined') {
        this.mapManager.addPolyline(JSON.parse(routeData));
      }
    } else if (routeData && routeData.trim() !== '' && routeData !== 'null' && routeData !== 'undefined') {
      this.mapManager.addPolyline(JSON.parse(routeData));
    } else {
      console.warn("No route data available");
    }

    // Fire-and-forget: coverage is background context, not something the
    // initial map render should ever wait on (mirrors Renderer::Map::CoverageOverlay's
    // "log and skip" philosophy on the PDF side).
    if (networkCoverageUrl) {
      this.mapManager.loadNetworkCoverage(networkCoverageUrl);
    }
    
    // Display waypoints if available
    if (this.hasWaypointsValue && this.waypointsValue.length > 0) {
      console.log(`Displaying ${this.waypointsValue.length} waypoints`);
      this.displayWaypoints();
    }

    this.mapManager.fitAllBounds([0,0]);

    this._setupElevationCrosshair();

    if (this.hasExpandTarget) {
      this._phone = window.matchMedia(PHONE);
      // A tablet turned on its side crosses the breakpoint.
      this._onPhoneChange = () => this._leaveFullScreen();
      this._phone.addEventListener('change', this._onPhoneChange);
      this._setMapMoves(!this._phone.matches);
    }

    // Bind print handlers so they can be removed on disconnect
    this._beforePrint = this.handleBeforePrint.bind(this);
    this._afterPrint  = this.handleAfterPrint.bind(this);
    window.addEventListener('beforeprint', this._beforePrint);
    window.addEventListener('afterprint',  this._afterPrint);
  }

  openMap() {
    if (!this._enterFullScreen()) return;

    this._refit();
  }

  closeMap() {
    if (!this.element.classList.contains('map-open')) return;

    this._leaveFullScreen();
    this.expandTarget.focus({ preventScroll: true });
  }

  // A step tapped in the directions: show where it is, opening the map first on a phone.
  showStep({ detail: { lat, lng, instruction } }) {
    // Not openMap: its zoom to the whole route would still be running, and would undo the zoom to the step.
    if (this._phone?.matches && this._enterFullScreen()) {
      this.mapManager.map.invalidateSize({ animate: false });
    }

    this._removeStepMarker();
    const label = document.createElement('strong');
    label.textContent = instruction;
    this._stepMarker = L.marker([lat, lng], {
      icon: L.icon({
        iconUrl: 'https://raw.githubusercontent.com/pointhi/leaflet-color-markers/master/img/marker-icon-2x-red.png',
        shadowUrl: 'https://cdnjs.cloudflare.com/ajax/libs/leaflet/0.7.7/images/marker-shadow.png',
        iconSize: [25, 41],
        iconAnchor: [12, 41],
        popupAnchor: [1, -34],
        shadowSize: [41, 41]
      })
    }).addTo(this.mapManager.map);

    const map = this.mapManager.map;
    map.setView([lat, lng], Math.max(map.getZoom(), 18), { animate: !this._phone?.matches, duration: 0.5 });
    // The marker lands in the middle, and a popup panning the map into view would cut that move short.
    this._stepMarker.bindPopup(label, { autoPan: false }).openPopup();
  }

  // True when the map was not already open.
  _enterFullScreen() {
    if (this.element.classList.contains('map-open')) return false;

    this.element.classList.add('map-open');
    document.body.classList.add('map-is-open');
    this._setMapMoves(true);
    this.closeTarget.focus({ preventScroll: true });
    return true;
  }

  _leaveFullScreen() {
    this.element.classList.remove('map-open');
    document.body.classList.remove('map-is-open');
    this._setMapMoves(!this._phone.matches);
    if (this._phone.matches) {
      this._removeStepMarker();
      this._removeElevationMarker();
    }
    this._refit();
  }

  // The preview must not take the finger: a swipe over it scrolls the page.
  _setMapMoves(moves) {
    const map = this.mapManager.map;
    const handlers = [map.dragging, map.touchZoom, map.doubleClickZoom, map.scrollWheelZoom, map.boxZoom, map.keyboard];
    handlers.forEach(handler => moves ? handler.enable() : handler.disable());
  }

  // Leaflet has to be told its box changed size before it can fit the route to it.
  _refit() {
    this.mapManager.map.invalidateSize({ animate: false });
    this.mapManager.fitAllBounds([0, 0]);
  }

  _removeStepMarker() {
    this._stepMarker?.remove();
    this._stepMarker = null;
  }

  _removeElevationMarker() {
    this._elevationMarker?.remove();
    this._elevationMarker = null;
  }

  // A4 portrait printable area minus the print header (~25mm) leaves ~200mm
  // for the map. 200mm at 96dpi = 756px. Setting this on the container before
  // invalidateSize() tells Leaflet the true render target so it loads tiles to
  // fill the full area rather than leaving a grey void.
  handleBeforePrint() {
    const targetHeight = '756px';

    // Set height on both the wrapper and the Leaflet container itself
    this.containerTarget.style.height    = targetHeight;
    this.containerTarget.style.minHeight = targetHeight;

    const leafletContainer = this.containerTarget.querySelector('.leaflet-container');
    if (leafletContainer) {
      leafletContainer.style.height    = targetHeight;
      leafletContainer.style.minHeight = targetHeight;
    }

    const map = this.mapManager.map;
    map.invalidateSize({ animate: false });
    this.mapManager.fitAllBounds([0, 0]);

    map.once('moveend', () => {
      setTimeout(() => map.invalidateSize({ animate: false }), 150);
    });
  }

  handleAfterPrint() {
    this.containerTarget.style.height    = '60vh';
    this.containerTarget.style.minHeight = '500px';

    const leafletContainer = this.containerTarget.querySelector('.leaflet-container');
    if (leafletContainer) {
      leafletContainer.style.height    = '';
      leafletContainer.style.minHeight = '';
    }

    const map = this.mapManager.map;
    map.invalidateSize({ animate: false });
    this.mapManager.fitAllBounds([0, 0]);
  }

  displayWaypoints() {
    this.waypointsValue.forEach((waypoint, index) => {
      const lat      = waypoint.lat;
      const lon      = waypoint.lon;
      const type     = waypoint.type;
      const name     = waypoint.name || `Waypoint ${index + 1}`;
      const sequence = waypoint.sequence;
      const url      = waypoint.url;

      this.mapManager.addWaypointMarker(lat, lon, type, name, url);
    });
  }

  _setupElevationCrosshair() {
    const wrapper = document.getElementById('elevation-chart-wrapper');
    if (!wrapper) return;

    const elevationPoints = JSON.parse(wrapper.dataset.elevationPoints || '[]');
    if (!elevationPoints.length) return;

    const tryAttach = () => {
      const chartkickChart = Chartkick.charts['elevation-chart'];
      if (!chartkickChart) {
        this._chartRetries = (this._chartRetries || 0) + 1;
        if (this._chartRetries < 20) {
          this._chartRetryTimer = setTimeout(tryAttach, 100);
        }
        return;
      }

      const chart  = chartkickChart.getChartObject();
      const canvas = chart.canvas;

      this._onChartMousemove = (e) => {
        const elements = chart.getElementsAtEventForMode(e, 'index', { intersect: false }, false);
        if (!elements.length) return;

        const pt = elevationPoints[elements[0].index];
        if (!pt) return;

        if (this._elevationMarker) {
          this._elevationMarker.setLatLng([pt.lat, pt.lon]);
        } else {
          this._elevationMarker = L.circleMarker([pt.lat, pt.lon], {
            radius: 8,
            color: '#dc3545',
            fillColor: '#dc3545',
            fillOpacity: 0.8,
            weight: 2
          }).addTo(this.mapManager.map);
        }
      };

      this._onChartMouseleave = () => this._removeElevationMarker();

      canvas.addEventListener('mousemove',  this._onChartMousemove);
      canvas.addEventListener('mouseleave', this._onChartMouseleave);
      // A finger dragged along the chart moves the dot too; the dot stays when it lifts.
      canvas.addEventListener('touchstart', this._onChartMousemove, { passive: true });
      canvas.addEventListener('touchmove',  this._onChartMousemove, { passive: true });
      this._elevationCanvas = canvas;
    };

    tryAttach();
  }

  disconnect() {
    if (this._chartRetryTimer) clearTimeout(this._chartRetryTimer);
    if (this._elevationCanvas) {
      this._elevationCanvas.removeEventListener('mousemove',  this._onChartMousemove);
      this._elevationCanvas.removeEventListener('mouseleave', this._onChartMouseleave);
      this._elevationCanvas.removeEventListener('touchstart', this._onChartMousemove);
      this._elevationCanvas.removeEventListener('touchmove',  this._onChartMousemove);
    }
    this._removeElevationMarker();
    this._removeStepMarker();
    this._phone?.removeEventListener('change', this._onPhoneChange);
    this.element.classList.remove('map-open');
    document.body.classList.remove('map-is-open');
    window.removeEventListener('beforeprint', this._beforePrint);
    window.removeEventListener('afterprint',  this._afterPrint);
    if (this.mapManager) {
      this.mapManager.destroy();
    }
  }
}