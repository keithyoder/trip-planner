import { Controller } from "@hotwired/stimulus"

// A calendar tile that opens the device's own date picker. The date input lies
// invisibly over the tile, so a tap lands on it; the server works out which day
// of the trip the chosen date is.
export default class extends Controller {
  static targets = ["input"]
  static values = { url: String }

  connect() {
    // A page restored by the back button can still hold the date picked on it.
    this.inputTarget.value = this.inputTarget.defaultValue
  }

  // Phones open the picker when the input is tapped. Desktop browsers only do so
  // from the input's own small icon, which is invisible here.
  open() {
    if (typeof this.inputTarget.showPicker === "function") this.inputTarget.showPicker()
  }

  go() {
    const date = this.inputTarget.value
    // Empty when the picker's clear button is used.
    if (!date || date === this.inputTarget.defaultValue) return

    window.Turbo.visit(`${this.urlValue}?date=${encodeURIComponent(date)}`)
  }
}
