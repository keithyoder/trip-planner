import { Controller } from "@hotwired/stimulus"

// Refreshes the live view's fuel gauge. The server renders it, so units and
// language need nothing here; only the <details> inside is replaced, which
// leaves the gauge open or closed as it was.
export default class extends Controller {
  static values = { url: String, every: { type: Number, default: 30000 } }

  connect() {
    this.refresh()
    this.timer = setInterval(() => this.refresh(), this.everyValue)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  async refresh() {
    if (document.hidden) return

    try {
      const response = await fetch(this.urlValue, { headers: { Accept: "text/html" } })
      // A redirect is the login page, which must not land in the widget.
      if (!response.ok || response.redirected) throw new Error(`HTTP ${response.status}`)

      this.element.innerHTML = await response.text()
      this.element.hidden = false
    } catch (error) {
      console.warn("Fuel gauge not refreshed:", error)
    }
  }
}
