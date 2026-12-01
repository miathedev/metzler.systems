/**
 * live-metrics.js - "Live from the cluster" Konsole auf der Startseite.
 *
 * Pollt /api/metrics/state (Pod-Metadaten der website, die einzige Route der
 * metrics API) und macht daraus einen Datenpunkt pro Poll: unten ein
 * zeitbasierter ECharts-Chart (Pod-Anzahl als Step-Linie ueber das
 * konfigurierte Fenster, data-window = letzte 20 min), oben die Station als
 * Inline-Chip (Name in Akzentfarbe + Pod-Anzahl). Kein SSE-Stream mehr.
 *
 * Run-Zoom: load-panel.js feuert bei aktivem k6-Run einmalig das window-Event
 * "lm-run-start" (Detail: startedAt in ms). Dann wird der dataZoom so gesetzt,
 * dass das Fenster am Run-Start beginnt; die rechte Kante bleibt live.
 *
 * Design (verbindlicher Hausstil des Projekts): Konsole flach auf der
 * Seitenflaeche (keine Card), Haarlinien zwischen den Zeilen, der Chart als
 * warmes Inset darin. Keine Pills, keine Separatoren,
 * keine Animationen, keine Status-Texte und LED-Punkte — offline wird nur
 * gedimmt. Akzent Rust (#B7410E) fuer Chip und Linie. Klassen sind eigene
 * lm-* Klassen aus custom.css (kein Utility-Framework mehr). Bundled mit Hugo
 * js.Build (echarts/core, tree-shaken); API-Daten landen nur via textContent,
 * nie via innerHTML.
 */
import * as echarts from "echarts/core";
import { LineChart } from "echarts/charts";
import { DataZoomComponent, GridComponent } from "echarts/components";
import { CanvasRenderer } from "echarts/renderers";

// kein TooltipComponent: die Konsole zeigt Achse + Legende, keine Hover-Box
echarts.use([LineChart, GridComponent, DataZoomComponent, CanvasRenderer]);

(function () {
  "use strict";

  var root = document.getElementById("lm-root");
  if (!root || !window.fetch) return;

  var endpoint = root.getAttribute("data-endpoint") || "/api/metrics/state";
  var pollSeconds = parseInt(root.getAttribute("data-poll") || "3", 10) || 3;
  // Fenster: wie viele Sekunden der Graph hinten behält (data-window)
  var windowSeconds = parseInt(root.getAttribute("data-window") || "1200", 10) || 1200;
  var windowMs = windowSeconds * 1000;

  var stationsEl = document.getElementById("lm-stations");
  var legendEl = document.getElementById("lm-legend");
  var chartEl = document.getElementById("lm-chart");

  var ACCENT = "#B7410E"; // Site-Akzent Rust
  var INK = "#6E655B"; // Achsen/Labels: 4.89:1 auf dem Inset #F0EDE6, 5.43:1 auf Seite
  var AXIS_LINE = "rgba(33,29,25,0.16)";
  var GRID_LINE = "rgba(33,29,25,0.07)";
  var MONO = "monospace";

  var chartData = []; // [[t_ms, podCount]]
  var chart = null;
  var chartPending = false;
  var runStartMs = 0; // letzter gemeldeter k6-Run-Start (0 = keiner)
  var pollTimer = null;
  var lastT = 0;
  var chip = null;

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  }

  // Station als kompakter Inline-Chip: Name in Akzentfarbe + Pod-Anzahl.
  // children-Reihenfolge: [name, pods] — bewusst kein LED-Punkt.
  function buildChip() {
    var c = el("div", "lm-station lm-chip");
    var name = el("span", "lm-chip-name", "website");
    var pods = el("span", "lm-chip-pods", "-");
    c.appendChild(name);
    c.appendChild(pods);
    return { el: c, pods: pods };
  }

  // Handgebautes HTML-Legende mit echtem Strich-Swatch
  function buildLegend() {
    if (!legendEl || legendEl.childNodes.length) return;
    var item = el("span", "lm-legend-item");
    var sw = el("span", "lm-sw lm-sw-solid");
    var label = el("span", "lm-legend-label", "website");
    var meta = el("span", "lm-legend-meta", " pods");
    item.appendChild(sw);
    item.appendChild(label);
    item.appendChild(meta);
    legendEl.appendChild(item);
  }

  // ---- ECharts trend panel (Pod-Anzahl ueber Zeit, zoombar) ----

  function baseOption() {
    return {
      backgroundColor: "transparent",
      animation: false, // updates kommen im Poll-Takt, kein extra Tweening
      // bottom 64: Platz fuer Achsenlabels + Achsenname ueber dem Zoom-Slider
      grid: { left: 44, right: 16, top: 32, bottom: 64 },
      xAxis: {
        type: "time",
        name: "time (UTC)",
        nameLocation: "middle",
        nameGap: 28,
        nameTextStyle: { color: INK, fontFamily: MONO, fontSize: 10 },
        axisLine: { lineStyle: { color: AXIS_LINE } },
        axisLabel: { color: INK, fontFamily: MONO, fontSize: 10, formatter: "{HH}:{mm}:{ss}" },
        splitLine: { show: true, lineStyle: { color: GRID_LINE } },
      },
      yAxis: [
        { // pods - Skalierung als Step sichtbar
          type: "value",
          name: "pods",
          nameLocation: "end",
          nameGap: 8,
          nameTextStyle: { color: INK, fontFamily: MONO, fontSize: 10 },
          min: 0,
          interval: 1,
          axisLine: { lineStyle: { color: AXIS_LINE } },
          axisLabel: { color: INK, fontFamily: MONO, fontSize: 10, formatter: "{value}" },
          splitLine: { lineStyle: { color: GRID_LINE } },
        },
      ],
      // innen zoomen (Mausrad/Trackpad), Slider unten = komplettes Fenster
      dataZoom: [
        { type: "inside" },
        {
          type: "slider",
          bottom: 4,
          height: 16,
          start: 0,
          end: 100,
          borderColor: "rgba(33,29,25,0.16)",
          backgroundColor: "rgba(33,29,25,0.04)",
          fillerColor: "rgba(183,65,14,0.16)",
          handleStyle: { color: ACCENT, borderColor: ACCENT },
          moveHandleStyle: { color: ACCENT },
          dataBackground: {
            lineStyle: { color: "rgba(33,29,25,0.3)" },
            areaStyle: { color: "rgba(33,29,25,0.08)" },
          },
          textStyle: { color: INK, fontFamily: MONO, fontSize: 10 },
        },
      ],
      series: [],
    };
  }

  // Eine Serie: Pod-Anzahl als Step-Linie in Akzentfarbe mit dezenter Area.
  // lttb-Sampling haelt das Rendering billig.
  function seriesList() {
    return [{
      name: "website pods",
      type: "line",
      step: "end",
      showSymbol: false,
      sampling: "lttb",
      data: chartData,
      lineStyle: { width: 1.8, color: ACCENT },
      itemStyle: { color: ACCENT },
      areaStyle: { color: ACCENT + "14" },
    }];
  }

  function ensureChart() {
    if (chart || !chartEl) return;
    chart = echarts.init(chartEl);
    chart.setOption(baseOption());
    applyRunZoom(); // Event kam evtl. vor der Chart-Init
  }

  // dataZoom linke Kante auf den Run-Start setzen (5 s Puffer), rechte Kante
  // bleibt end:100 -> Fenster folgt weiter live.
  function applyRunZoom() {
    if (!chart || !runStartMs) return;
    chart.dispatchAction({
      type: "dataZoom",
      startValue: Math.max(0, runStartMs - 5000),
    });
  }

  // load-panel.js meldet jeden neuen/laufenden k6-Run genau einmal
  window.addEventListener("lm-run-start", function (ev) {
    var t0 = ev && ev.detail && ev.detail.startedAt;
    if (!t0) return;
    runStartMs = t0;
    applyRunZoom();
  });

  function renderChart() {
    if (!chart || !chartEl.clientWidth) return; // section hidden
    chart.setOption({ series: seriesList() });
  }

  function scheduleChart() {
    ensureChart();
    if (chartPending) return;
    chartPending = true;
    // auf ~8 fps drosseln: Text-Updates pro Poll wuerden sonst zittern
    setTimeout(function () {
      chartPending = false;
      renderChart();
    }, 120);
  }

  window.addEventListener("resize", function () {
    if (chart) chart.resize();
  });

  // ---- data ingestion: Poll /state -> ein Sample ----

  function trim(cutoff) {
    var i = 0;
    while (i < chartData.length && chartData[i][0] < cutoff) i++;
    if (i > 0) chartData.splice(0, i);
  }

  // /state liefert Pod-Metadaten: {time, pods: [{name, state, phase, ...}]}
  function feedState(state) {
    if (!state || state.error) return false;
    var t = Date.parse(state.time) || Date.now();
    var pods = state.pods || [];
    if (!chip) {
      chip = buildChip();
      stationsEl.appendChild(chip.el);
    }
    chip.pods.textContent = pods.length + (pods.length === 1 ? " pod" : " pods");
    // Monotonie-Guard: ein Sample mit t <= lastT wuerde die Linie rueckwaerts
    // malen (Zickzack)
    if (t > lastT) {
      lastT = t;
      chartData.push([t, pods.length]);
      trim(t - windowMs);
    }
    buildLegend();
    scheduleChart();
    return true;
  }

  function setStatus(ok) {
    // kein Status-Text im Panel — offline wird nur gedimmt
    root.classList.toggle("lm-offline", !ok);
  }

  function tick() {
    fetch(endpoint, { headers: { Accept: "application/json" } })
      .then(function (r) {
        if (!r.ok) throw new Error("HTTP " + r.status);
        return r.json();
      })
      .then(function (state) {
        setStatus(feedState(state));
      })
      .catch(function () {
        setStatus(false);
      });
  }

  function start() {
    if (pollTimer) return;
    tick();
    pollTimer = setInterval(tick, pollSeconds * 1000);
  }

  // Lazy start: das echarts-Bundle und der Poll-Timer laufen erst an, wenn das
  // Panel im Viewport ist. Ohne IntersectionObserver sofort starten.
  if ("IntersectionObserver" in window) {
    var started = false;
    var io = new IntersectionObserver(function (entries) {
      if (started) return;
      entries.forEach(function (en) {
        if (en.isIntersecting) {
          started = true;
          io.disconnect();
          start();
        }
      });
    });
    io.observe(root);
  } else {
    start();
  }
})();
