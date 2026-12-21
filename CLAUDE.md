# CLAUDE.md — trip-planner

Rails app behind **trip.tessi.com.br**: planning, live telemetry, expenses and fuel tracking for a road trip by car through Brazil, Bolivia, Peru, Argentina and Chile. The vehicle is a 2014 Mitsubishi Pajero TR4 2.0L flex-fuel. The trip has **not started yet** (as of 2026-11-30), so there is room for upgrades and risky changes now. Once it is underway, production is in daily use and a broken deploy means a broken dashboard on the road.

I'm the only developer and the only user. Prefer simple, direct solutions over generality.

## Stack

- Ruby 3.4.13, Rails 8.1 (`load_defaults 8.1`), app module `RoadTrip`
- PostgreSQL + PostGIS (`activerecord-postgis-adapter`, RGeo, `rgeo-geojson`), Scenic views
- Redis: the production Rails cache (including barometric calibration state) and ActionCable. The `redis` gem is held below 6 because the server runs Redis 7.0, older than what redis 6 is tested against
- Slim templates, Bootstrap 5 + Bootstrap Icons, Stimulus + Turbo, Leaflet, `jsbundling-rails` / `cssbundling-rails`, Sprockets. Node 22 and Yarn 1
- ActionCable for the live dashboard; ActiveJob with **no queue backend** (see Background jobs)
- Prawn for PDFs, Nokogiri for receipt XML, `money` + `money-open-exchange-rates`, Chartkick
- Devise (`:omniauthable` + `:trackable` only, no passwords) + Google OAuth. Invite-only, see Authentication
- i18n: `en` (default), `pt`, `es` — use `i18n-tasks` to find missing keys
- Tests: Minitest (`test/`), fixtures. Lint: RuboCop. Schema annotations: `annotate` (stuck on 2.6.5: newer releases refuse Rails 8)

Companion repo: **trip-telemetry** (Python on a Raspberry Pi 5). It reads OBD (ELM327), GPS (u-blox) and I2C sensors (BMP581, LTR390, SHTC3) and publishes to RabbitMQ. This app consumes that feed.

## Commands

```bash
bin/dev                      # local dev server (NOT bin/rails server: JS/CSS bundlers need it)
bin/rails test               # Minitest
bin/rails test test/system/landing_test.rb   # the one browser test CI runs
bin/rails zeitwerk:check     # boots with eager loading, like production
bundle exec rubocop          # lint
bundle exec i18n-tasks missing
bin/rails generate scenic:view name --version N
bin/rails stimulus:manifest:update   # after adding a Stimulus controller
bin/rails 'coverage:fetch_brazil[trip_id,layer,boundary]'   # also fetch (AR/UY), fetch_chile, fetch_peru
```

## External services

- **OpenRouteService** at `api.heigit.org/openrouteservice/v2`. It moved off `api.openrouteservice.org` in Aug 2026, so don't reintroduce the old host. Elevation (transit legs only): `/openelevationservice/v0/line`
- **Google Maps Directions** for transit legs (`ENV['GOOGLE_MAPS_API_KEY']`)
- **Stadia Maps** (`osm_bright`) only for Print/PDF maps when `MAP_SERVER_URL` is not set (`STADIA_MAPS_API_KEY`); every browser map uses our own tiles (see Printed maps)
- Overpass API (POIs; always through `Overpass::Client`), osm-boundaries.com, Open Topo Data, Open-Meteo (weather), Open Exchange Rates
- **Anthropic API** (`ANTHROPIC_API_KEY`) for day plans, see Day plans
- **Claro** coverage maps (Brazil, Chile, Peru, Argentina/Uruguay), see Mobile coverage
- Exchange rates are cached in `storage/exchange_rates.json` (the free API quota is limited). Boot only calls the API when that file is missing; `bin/rails exchange_rates:refresh` updates it, then restart the app to load it
- Secrets live in `.env` / `.env.production` (dotenv). Never commit them

## Architecture

Use service objects and concerns rather than fat models. Code is grouped into namespaces; put new code in the right one:

| Namespace | What it does |
|---|---|
| `Routing::` | ORS/Google route calculation, waypoints, segments |
| `Renderer::Map::Pdf`, `Renderer::Text::Pdf` | PDF atlas (parallel namespaces); shared `Renderer::WaypointIconography`, `Renderer::SurfaceStyling`. `Renderer::DayPlanPdf` joins one day's map and text pages. Needs DejaVu Sans + Bootstrap Icons TTF |
| `Receipt::` | NFC-e import: `Receipt::Detector` → `Receipt::Detectors::Brazil` → `Receipt::Adapters::Brazil::Nfce`. Peru/Argentina/Chile/Bolivia adapters are stubs that raise `NotImplementedError` |
| `Fuel::` | `Fuel::FillUp` (table `fuel_fill_ups`): the log of visits to the pump, entered by hand at `/fuel/fill_ups` (admin, planner "More" menu). Tied to no trip, stop or expense: the fuel is in the car whether or not a trip is running. Only a `full_tank` fill gives a known level, since the car doesn't report one (no OBD `FUEL_LEVEL`) |
| `Matching::` | Snaps a trip's raw line to the road network with Valhalla (`trace_route`): `TripMatcher` thins, chunks, checks and stores `trip_logs.matched_geom`; `ValhallaClient`, `Polyline`, `Geometry`. `TripLogs::TripMode` says how a trip was moving (also used by the trip popup). See Road matching |
| `Stops::` | `Stops::Recorder` (run by `TripDetector#save_trips`) keeps two kinds of `Stop`, which overlap: parking (car drive end until the car drives off; typed `parking` once we walk from it) and visits (`on_foot`: a walk ends over 50 m from the car and the next trip starts within 100 m of there). An open stop has no `end_time`; the sync service closes it on moving again. Gaps under 5 minutes aren't stops. Don't add the two kinds' durations together |
| `NetworkCoverage::` | Carrier coverage: fetchers, `RouteSignal` + `SignalSmoother` for the printed map, `Union` (scoped **per route**, not per trip) and `RouteCoverageBuilder` for the route page's overlay. See Mobile coverage |
| `Follow::` | Read-only viewer pages under `/follow`: `Days` (a route is a day; rest days fill the gaps, grouped by arrival country) and `PlannedDay` (stats, timed stops, altitude, sun, expected weather). Weather is read from cached `WeatherEstimate` rows only, never fetched during a viewer request |
| `Spotify::` | `Client` (the few Web API calls, plain `Net::HTTP`), `NowPlaying` and `Player` (search and queue), see Now playing |
| `Landing::` | Data for the public landing page: `Overview` (trip phase, km, daily-cached map), `TripPhase`, `TripDistances`, `CurrentTrip`, `RouteMap` (+ pure `RouteRemainder`, `MapProjection`, `CountryOutlines`) |
| `Units::` | Locale-aware units through `default_unit_for_locale` (from locale YAML); `LocalizedUnits` presenter concern |
| `BarometricAltitude::` | `Calibrator`, with P0 persisted in Redis |
| `SpeedBumps::`, `SpeedLimitAudit::` | Tooling for OSM contributions (detection, matching, GPX export). `SpeedLimitAudit` is only on the laptop, not committed |
| `Weather::`, `Waypoints::`, `OsmBoundaries::`, `Overpass::`, `Trips::` | Weather client and estimates; waypoint OSM import and boundary assignment; boundary import; Overpass client; fuel calculator and GPX export |

Front end: Stimulus controllers, with Leaflet logic kept in a `MapManager` class. Number formatting uses `Intl.NumberFormat` with the locale from `<meta name="app-locale">` (set by the dashboard view). Leaflet's stylesheet is **not** bundled with the JavaScript: layouts link `leaflet.css` ahead of our own styles, and a new map page on the `public` layout must add it with `content_for :library_styles`.

### Telemetry pipeline

`TelemetrySyncService` (its own systemd unit, `telemetry-sync.service`) consumes RabbitMQ and writes `TelemetryLog` rows (JSONB `data`). It then broadcasts on per-locale ActionCable streams, `dashboard_updates_#{locale}`.

- RabbitMQ messages can arrive **hours late**. `MAX_PROCESSING_DELAY = 2.minutes` discards stale messages so altitude isn't computed against an old P0. Keep that guard.
- **Bad GPS positions are set aside on arrival** (`Telemetry::GpsFilter`, Pi logs only): fewer than 15 satellites while the OBD reader is answering with the engine off (a parking garage gives a "fix" from reflections; a silent reader rejects nothing), speed over 60 m/s, or altitude outside -100..6500 m. The values move to `data['gps_rejected']`; the rest of the log stays. For stored logs: `bin/rails 'telemetry:reject_bad_gps[2026-12-13]'` (`DRY_RUN=1` first), which also rebuilds that day's trips; restart `telemetry-sync` afterwards, or its cached trips come back.
- **Leaving the car:** the Pi keeps reporting while parked. Engine off (`Telemetry::CarState`: not moving, no revs, OBD reader answering) plus a phone on foot ends the drive at once, and the parked car's fixes are left out of the walk. The live view follows the phone and gives the car its own parked icon (`Dashboard::AwayFromCar`) until the car starts or moves, for 2 hours at most.
- **How a trip was travelled** (`TripLog#travel_mode`): `chosen_mode` (set from the trip popup on the trip log: taxi, train and bus can't be told apart) else `detected_mode` (`TripLogs::TripMode`, stored at save). Only `TripLog.driven` counts towards distance; `by_car` adds ferries, which are the car moving with the engine off for 3 minutes or more (`Telemetry::CarState::FERRY_AFTER`).
- Barometric calibration: the primary calibration only happens while the car is stationary. A moving-window fallback kicks in after 1+ hour of staleness and uses the last 150 rows **ordered by `timestamp`**. Moving-window GPS calibration can look precise and still be systematically wrong because terrain biases the average. Treat it only as a fallback.

### Background jobs

No queue backend is configured, so ActiveJob uses its in-process `async` adapter. `perform_later` runs inside whichever process enqueued the job, and anything unfinished is lost when that process stops (a Passenger restart, or leaving the console). Nothing is dead-lettered.

### Day plans

Notes live per locale on each waypoint (`waypoints.notes`). `DayPlanGenerator` writes a route's plan, `DayPlanCondenser` shortens the notes to a day-wide word target, and `DayPlanTranslator` translates all of a route's notes in one request. A translation may run to the source's length or 500 words (one page), whichever is more, plus 1%. A reply that is longer, or has broken section markers, is sent back to be put right, up to three times in all; if it still isn't usable, nothing is saved.

- `DayPlanCondenserJob` **always clears the other two locales** of what it condenses, so running it with `source_locale: 'pt'` deletes en and es. To keep them, call the service with `clear_other_locales: false`.
- `TranslateRouteJob` translates from English and clears es/pt notes on waypoints that have no English notes.
- Consecutive routes share their boundary waypoint, so condensing or translating one day also changes its neighbour.

### Mobile coverage

Coverage polygons are fetched **by hand** with the `coverage:*` rake tasks, per trip and per boundary (for Brazil, one state at a time), into `coverage_features`. Nothing fetches on its own: the route page and the printed map only read what is stored.

- The printed map's route band (`RouteSignal`) shows signal only where at least 85% of the surrounding 1 km is covered (`SignalSmoother`).
- "No data" is decided per country. A Brazilian state that was never fetched prints as **no signal** once any other state has data.
- Claro Brazil publishes three signal levels (-88, -98, -110 dBm). The level is not stored, so the weakest counts as coverage and the map is optimistic.
- The Brazil fetcher only warns, or says nothing, when a request fails. Check the coverage after a run.
- Fetchers skip points already inside a stored polygon, so replacing old data means deleting those rows first.

### Printed maps

`ops/map-render/` runs our own renderer on the server: Protomaps OpenStreetMap data drawn by TileServer GL in Docker (container `map-render`), listening on `127.0.0.1:8080` only. `Renderer::Map::TileServerFetcher` uses it when `MAP_SERVER_URL` is set (`http://localhost:8080` on the server; from a laptop, open an SSH tunnel to it).

- Each map is two images of the same view: `atlas-base` (ground and roads) and `atlas-labels` (names and road numbers, see-through), so the route is drawn between them.
- The server also serves `atlas-web`: the same map in one style (ground, roads and labels together) for browser tiles, at `/styles/atlas-web/{z}/{x}/{y}.png`. Every browser map uses it (Stadia is only left for printed maps without `MAP_SERVER_URL`). `make-style.mjs` has a `TUNING` table (`labelScale`, `roadScale`, `borderScale`) so the web look can change without touching the printed maps: `print` stays empty, and after any edit to this script check that `base` and `labels` still produce the same JSON as before.
- The look is all in `make-style.mjs`. `make-overlay.mjs` builds a second tile layer from closer zooms, because the stock data leaves secondary roads, villages, most highway numbers and municipio borders off whole-day maps.
- To update: `bin/rails map_render:routes` writes `routes.geojson` (places on the routes are named first) and `region.geojson` (the area to download). Copy those and the three scripts to `~/map-render/` on the server and run `bash ~/map-render/setup.sh`. `DRY_RUN=1` reports the download size only. The task rewrites `region.geojson` only when a route's page leaves it (25 km of slack), and the server downloads again only when that file changes (about 3 GB). Delete `data/area.txt` on the server for fresher data, or the local `region.geojson` to shrink the area to the current routes.
- The task reads whichever database Rails is connected to, and prints which one. The local copy of the routes can be far behind production.
- A route that leaves the downloaded area renders blank there, without an error.
- Every browser map shows `atlas-web` tiles through nginx at `/tiles/` (the trip log, dashboard, route, trip, waypoint, Overpass and `/follow` day pages; `WEB_TILES_URL`, handed to each map as a `data-tile-url` attribute on its container; config in `ops/map-render/nginx-tiles.conf`, rate-limited per IP, not behind login). `MapManager` maps (trip log, route, trip, waypoint, Overpass) pass it on as `localTileUrl`; the dashboard and `/follow` maps call `addTileLayer` from `utils/tile_layer.js`, which `MapManager` uses too. The dashboard's map is created by an inline script in `dashboard/index.html.slim`, with a duplicate in `dashboard_channel.js`: change both. A new map page must pass the attribute the same way. After 3 failed tiles it falls back to OpenStreetMap. Blank tiles outside the downloaded area are not errors, so they don't trigger the fallback.
- Printed maps must keep the OpenStreetMap credit.

### Road matching

`bin/rails 'trip_logs:match[2026-12-07]'` snaps a day's trips (default: yesterday; add `,force` to redo) and stores the result in `trip_logs.matched_geom`, with `matched_at`. The raw `geom` is never changed. Nothing runs automatically yet.

- **The matched line has one vertex per raw vertex, in the same order.** Valhalla is asked about a thinned copy of the trip and answers with the road-following route; `Matching::Snapper` then puts every raw point on that route, in order and never backwards. So vertex i of `matched_geom` is the snapped position of the log recorded at `data['point_times'][i]`.
- **`data['point_times']`** is when each vertex of `geom` was recorded, in whole microseconds since the epoch, saved by `TripDetector#save_trip` (built from the same filtered logs as the line). Trips saved before that get it from `bin/rails 'trip_logs:backfill_point_times[date]'` (`TripLogs::PointTimes`: each vertex is matched, in order, to the next telemetry log at the same coordinates; a vertex with no log is an error, never a guessed time). Run it before `trip_logs:match`.
- The trip log map draws `matched_geom` when there is one, else `geom`, and hovering sends the nearest vertex's index (`/trip_logs/:id/point?index=`); the server turns it into a timestamp and returns that exact log. A trip with no `point_times` is looked up by position instead (`?lat=&lon=`).
- Distances (`TripLog#distance`, so the popup, day summary, dashboard and the landing page's km driven) follow the matched line when there is one, the raw line otherwise (`TripLog::MEASURED_LINE_SQL`). Max speed and the stored `avg_speed` still come from the raw data.
- `VALHALLA_URL` says which server. Only the public demo (`https://valhalla1.openstreetmap.de`) has been used so far: it has fair-use limits and is not meant for production, so the client waits a second between requests. The plan is a Valhalla of our own on the server, built from the same corridor as the tile server.
- **The first and last 100 m of a trip are not matched** (`HOLD_OUT_METRES`; at most a quarter of the trip from each end). Car parks, driveways and private roads are not in the road network, and a match that must start there either fails or pulls the car onto a street it never drove on (a hotel car park's first point made Valhalla follow only 61 m of a 9 km track). Those points keep their raw positions in `matched_geom`, so the vertex count and `point_times` still line up, and the 15 m limit judges only the matched middle. A route much shorter than the track it was asked about (`MIN_ROUTE_SHARE`, half) is refused with its own message.
- Trips go in as `pedestrian` (walking, running), `bicycle` or `auto`, by `TripLogs::TripMode`. **A point the match moves more than 15 m stays as recorded**, with 30 m of track on either side (`Matching::Unmatched`): where Valhalla cannot follow us (a U-turn through an unmapped gap made it draw a 60 m detour, and the snapper pulled five points onto it) the raw line is the better record. The trip is refused (`Matching::Error`, stays unmatched) only when more than 5% of its track, in metres, is over 15 m (`MAX_UNMATCHED_SHARE`; a stop logs many points close together, so points would overstate it; phone tracks are noisy, so a few strays on a walk are normal). `trip_logs:match` prints how many points were kept as recorded, at the ends and in the middle. On the Dec 7 walks the offsets were 7-12 m.
- A failure is logged to `production.log` and printed; the task exits non-zero. Failed trips are simply retried by running it again.
- `TripDetector#save_trip` keeps a trip's match when a re-run produces exactly the same line, and clears it when the line differs.
- Our location goes to whatever server `VALHALLA_URL` names. Stadia's map matching needs a paid plan (a free key got a 403).

### Now playing (Spotify)

`/follow` shows the song the connected account is playing. The page asks `/follow/now_playing` every 30 s; the server asks Spotify at most once per 30 s for the whole site (a conditional `UPDATE` on `spotify_connections.next_check_at`), and only while someone is watching. There is no poller process. While a song plays, the same check also reads the queue and shows the next 5 songs (a second request). Adding a song brings the next check forward to 1 s later (not past a 429 wait), and that page asks again after 2 s; the rate limit on adding bounds these extra checks.

- **Never store what was played.** Spotify's Developer Terms (IV.3) forbid keeping its content, so the current song lives only in the cache for 90 s. A listening history or soundtrack map needs another source.
- Sign in at `/spotify` (admin, linked from the trip list). Refresh tokens end **180 days after sign-in** and refreshing doesn't extend them: sign in just before leaving. On `invalid_grant` the app stops asking and shows admins a banner; don't add retries.
- `SPOTIFY_CLIENT_ID` / `SPOTIFY_CLIENT_SECRET` in the `.env` files. Redirect URIs in the Spotify app: `https://trip.tessi.com.br/spotify/callback`, and for local use `http://127.0.0.1:3000/spotify/callback` (Spotify rejects `localhost`). The app owner needs Premium.
- Tokens are encrypted with a key derived from `secret_key_base`; if that changes, sign in again.
- Spotify requires attribution, a link to the track, and cover art uncropped with nothing over it.
- Followers search (10 results at most) and add straight to the playback queue from `/follow`, **with no approval** (`Follow::SongsController`, one Turbo frame). The brake is a per-person rate limit: 5 songs per 10 minutes, 30 searches per 5. It needs Spotify active on a device. The box is shown only while the now-playing card is (CSS `:has` in `public.scss`), so it comes and goes without a reload. A song already playing or in Spotify's queue (same URI, or same title and artists) is refused; the queue includes upcoming playlist songs, which count too. A new scope in `Client::SCOPE` only applies after signing in again.

### Authentication

Google sign-in, **invite-only**: a `User` row must already exist for the Google account's email. There is no sign-up path and the callback never creates users.

- A login lasts 30 days from the last visit, across browser restarts (`config/initializers/session_store.rb`). The session lives in the cookie, so it can't be revoked server-side; deleting the `User` is what ends someone's access.
- Add a user from the console: `User.create!(email: "...", name: "...")`. The email must match the Google account.
- **Roles:** `users.role` is `viewer` (0, the default) or `admin` (1). Admins use the planner; viewers only see the `/follow` pages, which change nothing in the app (adding a song to the Spotify queue is the one thing they can do). `ApplicationController` also has `before_action :require_admin!`, so every controller is admin-only unless it opts out with `skip_before_action :require_admin!` (currently `WelcomeController`, `LocalesController`, `SessionsController`, `FollowController`, `Follow::RoutesController`, `Follow::NowPlayingController`, `Follow::SongsController`, `DashboardController`, which the viewers' "Live" link opens). Promote from the console: `User.find_by(email: "...").admin!`. The migration made everyone who existed at the time an admin.
- `ApplicationController` has `before_action :authenticate_user!`. Public controllers opt out with `skip_before_action :authenticate_user!` (currently `WelcomeController`, `LocalesController`, `SessionsController`). New controllers are protected by default.
- Devise only generates session routes for `database_authenticatable`, which we don't use. `/login` (`new_user_session`) and `/logout` are plain routes to `SessionsController`; Devise's failure app needs the `new_user_session` name to exist.
- OmniAuth 2 only accepts **POST** to `/users/auth/google_oauth2`, so the login control is a `button_to`, never a link.
- `Users::OmniauthCallbacksController` rejects unverified Google emails. `User.from_omniauth` matches on `provider`/`uid`, falling back to email for a first sign-in.
- ActionCable: `ApplicationCable::Connection` rejects sockets without a Warden user (the dashboard stream carries live position).
- Config: `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` in `.env.development` and `.env.production`. The OAuth client already had older redirect URIs without the `/users` prefix (`/auth/google_oauth2/callback` for localhost, `trip.tessi.com.br` and `aquinomeumoco.com.br`), so it may be used by something else: leave those alone and only add ours. Ours must be registered under Authorized redirect URIs with the `/users` prefix, because Devise mounts OmniAuth there: `https://trip.tessi.com.br/users/auth/google_oauth2/callback` and `http://localhost:3000/users/auth/google_oauth2/callback`. The app builds the callback from the browser's host, so `127.0.0.1:3000` would need its own entry. Consent screen, test users and the secret are shared with that other app too. A missing key only logs a warning at boot (so prod workers still start); the login button then fails.
- The `users` table exists in prod without ever having had a migration. `CreateUsers` uses `if_not_exists`, so it is a no-op on prod and builds the table elsewhere.

### Planner layout (admin pages)

Every admin page uses `layouts/application`: `planner/_header` on wide screens, a bottom tab bar (`planner/_tab_bar`) below Bootstrap's `lg`. The links live in `PlannerNavHelper`; The header names a trip only on that trip's own pages; the trip log and stops link to `Landing::CurrentTrip`, and the trip list and new trip link to none. Styles are `planner.scss`, a Sprockets stylesheet (so it can use `font-path`) listed in the asset manifest. Every page starts with `shared/_page_header` (title, main action, then a menu for the rest, filled with `content_for`; a single extra action is a second button, not a one-item menu), and the layout renders flash messages, so views don't. All stylesheets are bundled into every page: scope page-specific rules to the `controller-action` class on `<body>`, as `route.scss` does. Don't load `dashboard.css` on planner pages: it sets `body { overflow: hidden }`, which stops them scrolling.

### Public pages (landing and login)

`/` and `/login` use `layouts/public` and `public.scss`: no Bootstrap, only the brand tokens and self-hosted Poppins. (The `welcome` layout is now only the dashboard's: the map plus `dashboard/_top_bar`, the way back to `/follow` or, for admins, the trip, with language and sign-out. The bar's height is `--dashboard-bar-height`; anything `position: fixed` there must start below it.) They use the app's own `locale` cookie; the PT | EN buttons post to `LocalesController`, and `?lang=` sets the cookie then redirects to the clean URL. Strings are `landing.*` and `login.*` in en/pt/es.

- Everything on the landing page is computed on the server by `Landing::Overview`. **"Back home" is the trip's `completed` status**, set by hand; there is never a fixed return date. Days are counted in `America/Recife`. The trip shown is `Landing::CurrentTrip` (in progress, else next planned, else latest started).
- Km driven comes from `trip_logs` since the trip's start date (`TripLog` has no `trip_id`); planned km is the sum of the real route legs.
- The hero map is cached for a day (key includes today's date). `bin/rails landing:refresh_map` rebuilds it on demand. There is no queue backend, so no job.
- Follow-the-trip URLs are in `config/social_links.yml`.
- Opened from a home-screen icon, any page reopens the one last seen on that phone (`shared/_resume_last_page`, inline because these pages load no script file). An ordinary browser tab is left alone.
- Login is Google only, so the design's password fields and reset link do not exist. A failed sign-in shows the red alert with the reason from the `auth.*` messages. After sign-in the visitor returns to the page that sent them to `/login`.
- Desktop is deliberately tighter than the design so the follow links are in the first screen at about 1440x812 (a `min-width:721px` block at the end of `public.scss`); 721-1000px stacks the map under the patch and text, and phones keep the design's own sizes. Measure with a real viewport, not a resized window: headless Chrome will not lay out narrower than about 500px.
- Map colours: driven track solid yellow (4px), route still to go a solid green line (4px, same weight as the yellow), the car a red dot with a paper ring. To-go is green rather than the brand guide's paper-muted dots because those blended into the paper-coloured country borders (green on the land is 3.4:1, fine for graphics per the guide's contrast notes). Dotted green was tried and dropped: it read as speckle along the Chile/Argentina border.
- The header mark, login mark and favicon are the mocó-head avatar (`landing/avatar-128.png`, from `avatar-moco-head-1024.png` in the Brand Guide artifact): a square on solid ink, cropped to a circle by CSS. The full patch is for the hero and the social share image.
- The woodcut strip and logos are used as supplied. The strip's ground stops about 78px short of the right edge at 1440 (the SVG path under-runs), which is in the source art.
- `docs/landing/` holds the design handoff and screens (reference only).

## Conventions and preferences

- **Validate in the Rails console first.** Before building UI or a full feature, prove the query or service in `bin/rails c`. Data entry such as budgets often stays console-only.
- **Fail loudly.** Never swallow exceptions; raise with a descriptive message. No silent retries: don't add `retry_on` (the two weather jobs that have it predate this).
- **No redundant columns.** Derive values from associations. For example, `Expense` gets `occurred_at` and lat/lng from its `Stop`.
- **Don't assume schema.** Check `db/schema.rb` / model annotations to tell whether something is a column or a computed method before using it. Ask for a method body rather than guessing it.
- Work in small, reviewable steps, one file at a time once the design is settled.
- Comments and docs should explain **why**, not just what.
- Enums use explicit integer-keyed hashes (`{ fuel: 0, food: 1, ... }`), never positional arrays.
- User-facing strings go through i18n in all three locales.

## Gotchas (learned the hard way)

**Time and ordering**
- `TripLog` / `TelemetryLog` must be ordered by `timestamp`, never by id or arrival order.
- The server's local zone is UTC-3. In the console use `Time.find_zone("UTC").parse(...)` so query windows don't shift silently.

**PostGIS / ActiveRecord**
- Boundaries carry heavy multipolygons. Before any loop that calls `wp.boundaries.find`, preload with `ActiveRecord::Associations::Preloader` + `Boundary.without_geom`. **Never `includes`.**
- Scenic view SQL goes in `db/views/name_vNN.sql` with explicit column lists, never `*`.
- `Expense#amount_currency` has no DB default. Set it explicitly from `stop.currency` when creating the expense.

**Databases and tests (local vs prod)**
- `DATABASE_URL` overrides `database.yml` in **every** environment, including `test`. It once pointed at prod from `.env`, so `rails test` (fixtures delete and reinsert rows) and `rails runner` were hitting the prod database. Keep it **out of `.env`**.
- `.env.development` defaults to the local DB; the prod URL sits there commented out. To work against real data, swap the two lines, and remember console writes and jobs then hit prod. `.env.test` points at local `trip_test`.
- `test/test_helper.rb` aborts if the DB host isn't local. Don't remove that guard.
- Before any destructive local command, confirm the target: `bin/rails runner 'puts ActiveRecord::Base.connection_db_config.configuration_hash.slice(:host, :database)'`.
- Local Postgres is the shared Homebrew `postgresql@17` (pinned), which also hosts other projects' databases. Don't upgrade or restart it casually. Core `postgis` 3.7 has **no PostgreSQL 17 build**; the working local PostGIS is `postgis@3.5.3`, built from the personal tap `keithyoder/local-postgis` with `--without-raster` (raster doesn't compile on the current toolchain). Don't `brew upgrade` it away. After any brew upgrade of `postgresql@17`, restart the service, or running sessions fail loading `plpgsql.dylib`.
- Prod is PostgreSQL 16 with PostGIS 3.4.2.
- `db/schema.rb` loads into an empty database, and Rails' `maintain_test_schema` rebuilds `trip_test` from it automatically when the stored schema SHA doesn't match, so `bin/rails test` just works after a migration. To rebuild by hand: `RAILS_ENV=test bin/rails db:drop db:create db:schema:load`. (It used to fail on `osm_pois`; migration `RenameOsmPoisIdSequence` fixed that. Prod's sequence is renamed once that migration runs there.)
- Fixtures (`fixtures :all`) load again: keep them in step with the schema when columns change (e.g. `osm_pois.osm_id` is NOT NULL and unique, `waypoints` need a `trip` and a distinct `sequence` per trip, and the schema allows only one `in_progress` trip, so fixture trips stay on the default status). Controller tests call `sign_in users(:keith)` (Devise's integration helpers are included in `test_helper.rb`).
- `db:migrate` rewrites `db/schema.rb` from the local DB, so a local DB that is missing something silently drops it from the file. Diff `schema.rb` after migrating.
- Past 50 tests Rails runs the suite in forked workers. On macOS the libpq inside the pg gem segfaults when a forked child connects, and the parent hangs forever at `# Running:`. `test_helper.rb` sets `PGGSSENCMODE=disable` to prevent it; keep that line. Parallel runs leave `trip_test_0..N` databases behind in the local Postgres; they are reused.
- System tests need headless Chrome and a chromedriver that matches it. A stale Homebrew `chromedriver` on PATH wins over the one Selenium downloads and fails with "only supports Chrome version N"; set `CHROMEDRIVER_PATH` to a matching binary (e.g. under `~/.cache/selenium/chromedriver/`). CI runs only `test/system/landing_test.rb`: `trips_test.rb` and `waypoints_test.rb` are old scaffold (no login) and fail.
- Tests that need routes/waypoints/logs build them with direct inserts (`LandingTripHelpers`): `Route` and `Waypoint` callbacks enqueue routing and boundary work that a test must never trigger.

**Eager loading (production)**
- Production eager-loads all of `app/`. A `NameError`/`LoadError` in **any** class crashes every worker at boot, even when the request never touches that class. Use lazy string `.constantize` in orchestrators that reference stub adapters.
- Before deploying, check that the app boots with eager loading: `RAILS_ENV=production bin/rails runner "puts 'boot ok'"` (or `bin/rails zeitwerk:check`).

**Routing**
- Iterate route waypoints positionally with `all_waypoints[1..].each_with_index`. Don't filter with `reject(&:routing?)`, which misaligns segment indices against the ORS output.
- A waypoint's `profile` describes how you **arrived** at it, not how you leave.
- The ORS elevation API silently drops points, anywhere along a line (ferry crossings, for one), while steps and surfaces refer to points by position. Never replace a route's line with its reply. ORS directions already include elevation (`elevation: true`); only Google transit legs ask for it, through `Routing::Elevation`, which writes the values onto the original points.

## Deploy and production

- Capistrano + Passenger embedded in Nginx (there's no separate Passenger systemd unit; only `nginx.service`). The server runs `yarn install` and builds assets during the deploy.
- Push env changes: `scp .env.production yoder@trip.tessi.com.br:/var/www/trip-planner/shared`
- The deploy restarts the web app and, as its last step, `telemetry-sync.service` (`deploy:restart_telemetry_sync`). That needs a sudoers rule on the server letting `yoder` run `systemctl restart telemetry-sync.service` without a password; without it the deploy ends in an error and the service keeps running the old code. Its log is `/var/log/telemetry-sync.log`.
- Redis cache errors are logged, not raised. If Redis misbehaves, barometric calibration falls back to the default P0 and only `production.log` says why (`RedisCacheStore:`).
- Logs, in order of usefulness:
  1. `/var/www/trip-planner/current/log/production.log` (under `current/`, not `shared/`; `log` isn't in `linked_dirs`, so it resets each deploy)
  2. `/var/log/nginx/trip-error.log`
  3. `/var/log/nginx/error.log`, which is mostly scanner noise
- Boot-crash signature: `production.log` shows only repeated `[dotenv] Loaded .env.production` lines from different PIDs. Workers are dying at eager-load (see above).
- **Reading production data (read-only) from the laptop:** a plain `ssh yoder@trip.tessi.com.br 'bin/rails runner ...'` fails with `RubyVersionMismatch`, because a non-interactive shell (even `bash -lc`) uses the system Ruby 3.2.3, not the app's 3.4. Passenger uses `/home/yoder/.rbenv/versions/3.4.13/bin/ruby` (`passenger_ruby` in `/etc/nginx/sites-enabled/trip`), so put that on `PATH`. Write the script to a local file, `scp` it to the server's `/tmp` (avoids nested-quote trouble), run it, then delete it:
  ```bash
  scp script.rb yoder@trip.tessi.com.br:/tmp/script.rb
  ssh yoder@trip.tessi.com.br 'export PATH=$HOME/.rbenv/versions/3.4.13/bin:$PATH; cd /var/www/trip-planner/current && RAILS_ENV=production bundle exec rails runner /tmp/script.rb 2>&1 | grep -v dotenv; rm -f /tmp/script.rb'
  ```
  This reads prod without touching `.env.development`. Keep scripts read-only; a runner here has full write access to the prod database. Check `current/REVISION` to see which commit is deployed.
- **Did the telemetry or step feed arrive?** `/var/log/telemetry-sync.log` holds only startup output and stack traces. The service's `Rails.logger` lines (`[✓] Saved: ...`, `[✓] Saved steps: ...`, `❌ ...`, `Unknown collection`, `Transient error`) go to `current/log/production.log`. For data, query the tables: `StepSample` (`started_at`, `ended_at`, `steps`, `distance`, `created_at`) and `TelemetryLog.maximum(:timestamp)`. Times are UTC in the database, while the server's local zone is UTC-3. One more `Saved steps` log line than rows is normal: a resent `_id` updates its row.

## Open work / context

- **Fuel model at altitude.** The current ENGINE_LOAD speed-density estimate doesn't correct for the 40–60% drop in air density on the altiplano (3,000–4,500 m). The plan is to switch to MAP/IAT ideal-gas: a flat VE constant first, then a least-squares fit across several legs, then an RPM-bucket VE table only if the residuals require it.
- The `FuelUsed` calibration factor (1.685×) comes from a single data point. Re-derive it from a clean fill-to-fill leg.
- **Fuel gauge** (live view, top left; `Fuel::Gauge`, refreshed every 30 s from `/dashboard/fuel`, shown to viewers too): litres left = last full tank, less the Pi's estimated burn, plus partial fills since. Consumption counts only logs that have a fuel reading; "now" is the last 10 km, the range uses the last 200 km (the current trip's configured figure under 30 km). GPS steps over 70 m/s are ignored. Tank capacity is hardcoded (`TANK_LITRES = 70`). If the OBD reader is silent while driving, the level reads high.
- Undecided: a `Vehicle` model vs. the hardcoded tank capacity.
- **Planned (not started): move the website to `aquinomeumoco.com.br`.** Both names already resolve to the same server. The code is host-agnostic (no `force_ssl`, host allow-list or hard-coded callback), so it needs: nginx `server_name`, a TLS cert for the new name, and `https://aquinomeumoco.com.br/users/auth/google_oauth2/callback` added to the Google OAuth client. **Keep `trip.tessi.com.br` resolving**: it is also the hostname for RabbitMQ (`RABBITMQ_HOST`, which the Pi in trip-telemetry publishes to), the database URL used to reach prod from the laptop, and Capistrano's SSH target in `config/deploy/production.rb`. Dropping it stops live telemetry.
- NFC-e adapters for PE/AR/CL/BO are still stubs.
- `test/integration/google_sign_in_test.rb` mocks Google, so after changing the OmniAuth or OAuth gems, sign in for real (in a private window, keeping your current session) once deployed.
- Planned: daily food budget as a `TripExpense` line item.