import { Controller } from "@hotwired/stimulus"

const STORED_TAB = "route-panel-tab"

export default class extends Controller {
  static targets = ["dayPlan", "directions"]
  static values = { locale: String }

  connect() {
    // On a phone, moving to another day keeps the tab that was open.
    if (this.onPhone && sessionStorage.getItem(STORED_TAB) === 'directions') {
      this.showDirections()
    } else {
      this.showDayPlan()
    }
    this.activateLocaleTab()
  }

  // Called with an event when a tab is tapped, without one on connect.
  showDayPlan(event) {
    this.dayPlanTarget.classList.remove('d-none')
    this.directionsTarget.classList.add('d-none')
    this.updateButtons('day-plan')
    if (event) this.chosen('day-plan')
  }

  showDirections(event) {
    this.directionsTarget.classList.remove('d-none')
    this.dayPlanTarget.classList.add('d-none')
    this.updateButtons('directions')
    if (event) this.chosen('directions')
  }

  chosen(tab) {
    sessionStorage.setItem(STORED_TAB, tab)
    // Tapped from far down the other tab (the tabs stick to the top): start the new one at its beginning.
    if (this.onPhone && this.element.getBoundingClientRect().top < 0) {
      this.element.scrollIntoView({ block: 'start', behavior: 'instant' })
    }
  }

  get onPhone() {
    return window.matchMedia("(max-width: 991.98px)").matches
  }

  updateButtons(active) {
    this.element.querySelectorAll('[data-panel]').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.panel === active)
    })
  }

  activateLocaleTab() {
    const locale = this.localeValue
    const tab = this.element.querySelector(`#day-plan-tab-${locale}`)
    if (!tab) return

    // Deactivate all tabs and panes
    this.element.querySelectorAll('.nav-link').forEach(t => t.classList.remove('active'))
    this.element.querySelectorAll('.tab-pane').forEach(p => {
      p.classList.remove('show', 'active')
    })

    // Activate the matching tab and pane
    tab.classList.add('active')
    const pane = this.element.querySelector(`#day-plan-${locale}`)
    if (pane) pane.classList.add('show', 'active')
  }
}