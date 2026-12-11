import { Controller } from "@hotwired/stimulus"

// Keeps "now playing" current. The server decides how often Spotify is asked;
// this only asks the server, and shows nothing rather than something stale.
export default class extends Controller {
  static values = { url: String }

  connect() {
    this.refresh = this.refresh.bind(this)
    this.refresh()
    // A second over the server's 30 s, so a request arriving a little early doesn't get the old answer.
    this.timer = setInterval(this.refresh, 31000)
    // A tab coming back from the background should not show an old song for up to 30 s.
    document.addEventListener("visibilitychange", this.refresh)
  }

  disconnect() {
    clearInterval(this.timer)
    clearTimeout(this.soon)
    document.removeEventListener("visibilitychange", this.refresh)
  }

  // After a song is added, so the person who added it sees it in the queue. The
  // server lets the next check through about a second after the add.
  added(event) {
    if (!event.detail.formSubmission.action.endsWith("/follow/queue")) return

    clearTimeout(this.soon)
    this.soon = setTimeout(this.refresh, 2000)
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
    // Keep the reader's place in the queue.
    const scrolled = this.element.querySelector(".up-next ol")?.scrollTop
    this.element.innerHTML = html
    const list = this.element.querySelector(".up-next ol")
    if (list && scrolled) list.scrollTop = scrolled
  }
}
