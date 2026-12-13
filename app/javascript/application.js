// Entry point for the build script in your package.json
import "@hotwired/turbo-rails"
import "./controllers"
import * as bootstrap from "bootstrap"
import "chartkick/chart.js"
import "./channels"

// The dashboard view sets up its map in an inline script, which is not part of this bundle.
import { addTileLayer } from "./utils/tile_layer"
window.addTileLayer = addTileLayer

import { followCar } from "./utils/live_map"
window.followCar = followCar
