import { Controller } from "@hotwired/stimulus"

// Keeps "now playing" current. The server decides how often Spotify is asked;
// this only asks the server, and shows nothing rather than something stale.
export default class extends Controller {
  static values = { url: String }

  connect() {
    this.refresh = this.refresh.bind(this)
    this.refresh()
    this.timer = setInterval(this.refresh, 30000)
    // A tab coming back from the background should not show an old song for up to 30 s.
    document.addEventListener("visibilitychange", this.refresh)
  }

  disconnect() {
    clearInterval(this.timer)
    document.removeEventListener("visibilitychange", this.refresh)
  }

  async refresh() {
    if (document.hidden) return

    try {
      // An expired session answers 401 (or redirects): never put the login page in the box.
      const response = await fetch(this.urlValue, {
        headers: { "X-Requested-With": "XMLHttpRequest" },
        redirect: "error"
      })
      this.show(response.status === 200 ? await response.text() : "")
    } catch (error) {
      console.warn("Now playing is unavailable", error)
      this.show("")
    }
  }

  // Replaced only on change, so the cover doesn't flicker every 30 seconds.
  show(html) {
    if (html === this.shown) return

    this.shown = html
    this.element.innerHTML = html
  }
}
