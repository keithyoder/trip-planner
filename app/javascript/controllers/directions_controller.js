import { Controller } from "@hotwired/stimulus"

// The turn-by-turn table. The routes controller owns the map and shows the step:
// this table is replaced when the weather arrives, so it cannot hold on to the map.
export default class extends Controller {
  static targets = ["step"]

  showOnMap(event) {
    const row = event.currentTarget
    this.stepTargets.forEach(r => r.classList.remove('table-info'))
    row.classList.add('table-info')

    this.dispatch("show", {
      detail: { lat: parseFloat(row.dataset.lat), lng: parseFloat(row.dataset.lng), instruction: row.dataset.instruction }
    })
  }
}
