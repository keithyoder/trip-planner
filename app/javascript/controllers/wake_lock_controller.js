import { Controller } from "@hotwired/stimulus"

const STORAGE_KEY = "keepScreenOn"

// Stops the phone locking while the live view is in front. Off until asked for,
// because followers use this page too and it drains a battery; the choice is
// remembered on that phone.
export default class extends Controller {
  static targets = ["button", "note"]
  static values = { refused: String }

  connect() {
    // No Screen Wake Lock in this browser: the button stays hidden.
    if (!("wakeLock" in navigator)) return

    this.element.hidden = false
    this.wanted = localStorage.getItem(STORAGE_KEY) === "true"
    // The browser drops the lock whenever the page is hidden.
    this.visible = () => { if (!document.hidden && this.wanted) this.acquire() }
    document.addEventListener("visibilitychange", this.visible)
    this.render()
    if (this.wanted) this.acquire()
  }

  disconnect() {
    document.removeEventListener("visibilitychange", this.visible)
    this.release()
  }

  toggle() {
    this.wanted = !this.wanted
    localStorage.setItem(STORAGE_KEY, this.wanted)
    this.noteTarget.textContent = ""
    if (this.wanted) this.acquire()
    else this.release()
    this.render()
  }

  async acquire() {
    if (this.lock && !this.lock.released) return

    try {
      const lock = await navigator.wakeLock.request("screen")
      // Turned off again while the request was on its way.
      if (!this.wanted) return lock.release()

      this.lock = lock
      this.noteTarget.textContent = ""
    } catch (error) {
      // Low Power Mode, for one. Say so rather than look switched on.
      console.warn("Screen wake lock refused:", error)
      this.noteTarget.textContent = this.refusedValue
    }
  }

  release() {
    this.lock?.release()
    this.lock = null
  }

  render() {
    this.buttonTarget.setAttribute("aria-pressed", this.wanted)
    this.buttonTarget.querySelector("i").className = this.wanted ? "bi bi-sun-fill" : "bi bi-sun"
  }
}
