# site/, statische Hugo-Site metzler.systems

Statischer Source der Website `metzler.systems`. Hugo rendert daraus einmalig
statische Dateien nach `public/` (gitignored), im Cluster serviert sie ein
rootless nginx. Eigenes Theme unter `layouts/` + `assets/css/custom.css` auf
Basis von MUI CSS (Vendor-CSS `mui.min.css` aus `node_modules/muicss`), kein
externes Theme-Modul, kein Tailwind, kein go.mod.

## Voraussetzungen

- hugo (ab v0.170.0 genuegt das normale Binary, `extended` ist als Alias entfallen, bei aelteren Versionen braucht es `+extended`). Der Docker-Build pinnt HUGO_VERSION=0.170.1, siehe site/Dockerfile
- node + pnpm (`pnpm install` installiert `muicss` und `echarts` nach node_modules)

## Lokal entwickeln

```bash
cd site
pnpm install                 # einmalig: node_modules
pnpm dev                     # = hugo server --disableFastRender -> http://localhost:1313
```

## Produktions-Build

```bash
pnpm run build   # hugo --minify, Ergebnis: site/public/
```

## Wo was liegt

| Pfad | Zweck |
|---|---|
| `content/` | Deine Inhalte als Markdown (`_index.md` = Startseite, `links.md`, `privacy.md`) |
| `config/_default/hugo.yaml` | Hugo-Basics: `title`, `baseURL`, Ausgabeformate (HTML + `.md`-Mirror + llms.txt), Mounts der Vendor-Assets aus node_modules |
| `config/_default/params.yaml` | Site-Parameter: Name, Tagline, Beschreibung, Lizenz, Live-Metrics-Endpunkte |
| `config/_default/menus.yaml` | Navigation im Header |
| `data/profile.yaml` | Profil fuer Hero und Experience der Startseite |
| `layouts/` | Das eigene Theme: `baseof`, `index` (Startseite), `_default/single|list`, `_partials/` (head, header, footer, live-metrics, email-img), `_shortcodes/` |
| `assets/css/custom.css` | Das komplette Theme: Palette "Retro-Modernist" (Off-White #FAF9F6 + Rust #B7410E), MUI-CSS-Ueberschreibungen, alle lm-/lp-Klassen der Konsole |
| `assets/js/live-metrics.js` | Live-Metrics-Konsole auf der Startseite: pollt `/api/metrics/state` (Snapshot pods/hpa/vpa/deploy) alle 3 s und baut daraus read-only drei ECharts-Trend-Charts (`echarts/core`, per `js.Build` gebundelt) ueber die letzten 20 Minuten (`live.window_seconds` in params.yaml, dataZoom-Slider + inside-Zoom, lttb-Sampling): Replicas (Pods + HPA desired als Step-Linien, min/max als Marken), Utilization % vom request vs. Target, requests vs. VPA-Empfehlung (cpu/mem auf zwei y-Achsen, maxAllowed als Marke). Oben ein Inline-Chip (Name in Akzentfarbe + Pod-Anzahl), HTML-Legenden mit Strich-Swatches. Keine Animationen |
| `assets/js/load-panel.js` | Load-Test-Panel unter dem Chart (eigenes Bundle): Human-Signals (~1.2 s: webdriver/Plugins/Languages/WebGL-Renderer/trusted clicks/mouse moves/time-to-first-input), bei Human-Score automatischer `POST /api/load/?source=visitor&duration_s=90&rate=500` (once per Session, 409 wenn aktiv). Button = voller 5-min-Run. Status-Poll malt RUNNING (Klartext, grosser Countdown + Balken) bzw. nach Succeeded die echten k6-Metriken aus `/api/load/status` (`last_run.metrics`) als 6er-Zahlenfolge (requests/rps/p95/failed/data/VUs) |
| `static/` | Statische Dateien, die 1:1 uebernommen werden (`images/`) |
| `package.json` / `pnpm-lock.yaml` | Vendor-Dependencies (muicss, echarts) |

## Invarianten

- Jede Seite existiert doppelt: HTML und `.md`-Mirror (`/links/` und `/links/index.md`), siehe outputFormats in `hugo.yaml`. Maschinen-Einstiegspunkte: `/llms.txt` und `/index.md`
- Die CSP in `charts/website/templates/middleware.yaml` erlaubt kein 'unsafe-inline' fuer script/style, Inline-Skripte/-Styles landen deshalb in gebundelten Assets bzw. custom.css
