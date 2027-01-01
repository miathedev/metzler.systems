/**
 * live-metrics.js - "Live from the cluster" Konsole auf der Startseite.
 *
 * Ein einziger Poll von /api/metrics/state (alle poll_seconds) wird zu einem
 * Sample pro Chart verdichtet - die Zeitreihe (data-window, letzte 20 min)
 * baut sich clientseitig im Ringbuffer auf, die API liefert nur Snapshots:
 *
 *   1. lm-chart      Replicas: beobachtete Pods + HPA desired als Step-Linien,
 *                    min/max als gestrichelte Marken (HPA-Ergebnis, horizontal)
 *   2. lm-util-chart CPU/MEM-Utilization in % vom request ueber Zeit, Target
 *                    als gestrichelte Marke (HPA-Treiber: util% >= target -> scale up)
 *   3. lm-vpa-chart  pod requests vs. VPA-Empfehlung (target) ueber Zeit, cpu in m
 *                    links, mem in Mi rechts, maxAllowed als Marke (VPA, vertikal)
 *
 * Read-only: dieses Bundle zeigt nur an, die Aktionen (k6-Load) liegen in
 * load-panel.js. Run-Zoom: load-panel.js feuert bei k6-Run das window-Event
 * "lm-run-start" (Detail: startedAt in ms) - alle drei Charts zoomen dann auf
 * den Run-Start (linke Kante, rechte bleibt live).
 *
 * Design (verbindlicher Hausstil des Projekts): Konsole flach auf der
 * Seitenflaeche (keine Card), Haarlinien zwischen den Zeilen, die Charts als
 * Insets darin. Keine Pills, keine Separatoren, keine Animationen,
 * keine Status-Texte - offline wird nur gedimmt. Chart-Farben kommen aus den
 * CSS-Variablen von custom.css (--primary fuehrende Serie, --ink zweite Serie,
 * --ink-muted Achsen/Marken), damit heller und dunkler Modus (.dark) ohne
 * Doppelpflege sitzen. Klassen sind eigene lm-* Klassen aus custom.css.
 * Bundled mit Hugo js.Build (echarts/core, tree-shaken); API-Daten landen nur
 * via textContent, nie via innerHTML.
 */
import * as echarts from "echarts/core";
import { LineChart } from "echarts/charts";
import { DataZoomComponent, GridComponent, MarkLineComponent } from "echarts/components";
import { CanvasRenderer } from "echarts/renderers";

// MarkLine fuer Target/min/max/maxAllowed-Marken, kein TooltipComponent:
// die Konsole zeigt Achse + Legende, keine Hover-Box
echarts.use([LineChart, GridComponent, DataZoomComponent, MarkLineComponent, CanvasRenderer]);

(function () {
  "use strict";

  var root = document.getElementById("lm-root");
  if (!root || !window.fetch) return;

  var endpoint = root.getAttribute("data-endpoint") || "/api/metrics/state";
  var pollSeconds = parseInt(root.getAttribute("data-poll") || "3", 10) || 3;
  // Fenster: wie viele Sekunden die Graphen hinten behalten (data-window)
  var windowSeconds = parseInt(root.getAttribute("data-window") || "1200", 10) || 1200;
  var windowMs = windowSeconds * 1000;

  var stationsEl = document.getElementById("lm-stations");
  var legendEl = document.getElementById("lm-legend");
  var chartEl = document.getElementById("lm-chart");
  var repMetaEl = document.getElementById("lm-rep-meta");
  var utilLegendEl = document.getElementById("lm-util-legend");
  var utilChartEl = document.getElementById("lm-util-chart");
  var utilMetaEl = document.getElementById("lm-util-meta");
  var vpaLegendEl = document.getElementById("lm-vpa-legend");
  var vpaChartEl = document.getElementById("lm-vpa-chart");
  var vpaMetaEl = document.getElementById("lm-vpa-meta");

  var MONO = "monospace";

  // Chart-Farben aus den CSS-Variablen von custom.css lesen, damit die
  // Konsole im Dark Mode (.dark auf <html>) automatisch mitumfaerbt.
  // Aus dem Hex-Wert der Textfarbe werden die Alpha-Abstufungen fuer
  // Achsen/Gitter/DataZoom abgeleitet.
  var ACCENT, INK, INK2, MUTED, AXIS_LINE, GRID_LINE;

  function cssVar(name) {
    return getComputedStyle(document.documentElement).getPropertyValue(name).trim();
  }

  // Annahme: die Farb-Variablen in custom.css sind 3- oder 6-stellige
  // Hex-Werte (das minifizierte CSS enthaelt nur solche). Bei allem anderen
  // faellt rgba() auf ein neutrales Grau zurueck, nie auf deckendes Hex.
  function hexToRgb(hex) {
    var m = /^#([0-9a-f]{6}|[0-9a-f]{3})$/i.exec(hex || "");
    if (!m) return null;
    var h = m[1];
    if (h.length === 3) h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2];
    var n = parseInt(h, 16);
    return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
  }

  function rgba(hex, alpha) {
    var c = hexToRgb(hex) || [128, 128, 128];
    return "rgba(" + c[0] + "," + c[1] + "," + c[2] + "," + alpha + ")";
  }

  function readTheme() {
    ACCENT = cssVar("--primary") || "#14453D"; // fuehrende Serie (pods, cpu)
    INK = cssVar("--ink") || "#23201A"; // zweite Serie (desired, mem)
    INK2 = cssVar("--ink-muted") || "#5C564A"; // Achsen/Labels
    MUTED = INK2; // Marken (target/min/max/maxAllowed)
    AXIS_LINE = rgba(INK, 0.16);
    GRID_LINE = rgba(INK, 0.07);
  }

  readTheme();

  // Ringbuffer pro Serie: [[t_ms, value], ...], null-Werte malt echarts als Luecke
  var repData = []; // beobachtete Pods
  var desData = []; // HPA desiredReplicas
  var utilData = { cpu: [], memory: [] }; // % vom request, aus HPA-Status
  var vpaData = { cpuReq: [], cpuTarget: [], memReq: [], memTarget: [] };
  var charts = { rep: null, util: null, vpa: null };
  var chartPending = false;
  var runStartMs = 0; // letzter gemeldeter k6-Run-Start (0 = keiner)
  var pollTimer = null;
  var lastT = 0;
  var chip = null;
  // letzte Snapshots fuer Meta-Zeilen und Marken (werden bei jedem Poll neu gesetzt)
  var lastHpa = null;
  var lastVpa = null;
  var lastDeploy = null;

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  }

  // ---- Kubernetes-Quantities parsen (Roh-Strings aus der API) ----

  // "25m" -> 25 (Millicores), "1" -> 1000, "100n" -> 0.0001
  function parseCpu(s) {
    if (s == null || s === "") return null;
    s = String(s);
    if (s.slice(-1) === "n") return parseFloat(s.slice(0, -1)) / 1e6;
    if (s.slice(-1) === "u") return parseFloat(s.slice(0, -1)) / 1e3;
    if (s.slice(-1) === "m") return parseFloat(s.slice(0, -1));
    var v = parseFloat(s);
    return isNaN(v) ? null : v * 1000;
  }

  // "128Mi" -> Bytes, "1Gi" -> Bytes, "1000" -> Bytes
  function parseMem(s) {
    if (s == null || s === "") return null;
    s = String(s);
    var units = { Gi: 1024 * 1024 * 1024, Mi: 1024 * 1024, Ki: 1024, G: 1e9, M: 1e6, K: 1e3 };
    for (var suf in units) {
      if (s.slice(-suf.length) === suf) {
        var v = parseFloat(s.slice(0, -suf.length));
        return isNaN(v) ? null : v * units[suf];
      }
    }
    var b = parseFloat(s);
    return isNaN(b) ? null : b;
  }

  function fmtCpu(mc) {
    if (mc == null) return "-";
    if (mc >= 1000) {
      var c = (mc / 1000).toFixed(2).replace(/0+$/, "").replace(/\.$/, "");
      return c + " cores";
    }
    return Math.round(mc) + "m";
  }

  function fmtMem(bytes) {
    if (bytes == null) return "-";
    if (bytes >= 1024 * 1024 * 1024) return Math.round(bytes / 1024 / 1024 / 1024) + "Gi";
    return Math.round(bytes / 1024 / 1024) + "Mi";
  }

  // Mittlerer request ueber alle Pods (bei VPA-Rollouts kurzzeitig gemischt)
  function avgPodRequest(pods, res, parser) {
    var sum = 0, n = 0;
    (pods || []).forEach(function (p) {
      var v = parser(p.requests && p.requests[res]);
      if (v != null) { sum += v; n++; }
    });
    return n ? sum / n : null;
  }

  // ---- Station-Chip (wie bisher: Name in Akzentfarbe + Pod-Anzahl) ----

  function buildChip() {
    var c = el("div", "lm-station lm-chip");
    var name = el("span", "lm-chip-name", "website");
    var pods = el("span", "lm-chip-pods", "-");
    c.appendChild(name);
    c.appendChild(pods);
    return { el: c, pods: pods };
  }

  // Handgebautes HTML-Legende mit echtem Strich-Swatch.
  // items: [{ label, meta, sw }] - sw = zusatzklasse des Swatches (Farbe/Linie)
  function buildLegend(container, items) {
    if (!container || container.childNodes.length) return;
    items.forEach(function (it) {
      var item = el("span", "lm-legend-item");
      var sw = el("span", "lm-sw" + (it.sw ? " " + it.sw : ""));
      var label = el("span", "lm-legend-label", it.label);
      item.appendChild(sw);
      item.appendChild(label);
      if (it.meta) item.appendChild(el("span", "lm-legend-meta", it.meta));
      container.appendChild(item);
    });
  }

  // ---- ECharts-Basics (alle drei Charts teilen Achse/Zoom/Grid) ----

  function timeAxis() {
    return {
      type: "time",
      name: "time (UTC)",
      nameLocation: "middle",
      nameGap: 28,
      nameTextStyle: { color: INK2, fontFamily: MONO, fontSize: 10 },
      axisLine: { lineStyle: { color: AXIS_LINE } },
      axisLabel: { color: INK2, fontFamily: MONO, fontSize: 10, formatter: "{HH}:{mm}:{ss}" },
      splitLine: { show: true, lineStyle: { color: GRID_LINE } },
    };
  }

  function valueAxis(name, maxFn, extra) {
    var a = {
      type: "value",
      name: name,
      nameLocation: "end",
      nameGap: 8,
      nameTextStyle: { color: INK2, fontFamily: MONO, fontSize: 10 },
      min: 0,
      max: maxFn,
      axisLine: { lineStyle: { color: AXIS_LINE } },
      axisLabel: { color: INK2, fontFamily: MONO, fontSize: 10 },
      splitLine: { lineStyle: { color: GRID_LINE } },
    };
    if (extra) Object.assign(a, extra);
    return a;
  }

  // Achsen-Maximum mit Puffer, damit Marken (target/min/max) nicht oben kleben
  function maxWithHeadroom(floor, step) {
    return function (v) {
      return Math.max(floor, Math.ceil(((v && v.max) || 0) / step) * step);
    };
  }

  function baseOption(yAxis, gridRight) {
    return {
      backgroundColor: "transparent",
      animation: false, // updates kommen im Poll-Takt, kein extra Tweening
      // bottom 64: Platz fuer Achsenlabels + Achsenname ueber dem Zoom-Slider,
      // gridRight groesser, wenn rechts eine zweite y-Achse sitzt (vpa-Chart)
      grid: { left: 44, right: gridRight || 16, top: 32, bottom: 64 },
      xAxis: timeAxis(),
      yAxis: yAxis,
      // innen zoomen (Mausrad/Trackpad), Slider unten = komplettes Fenster
      dataZoom: [
        { type: "inside" },
        {
          type: "slider",
          bottom: 4,
          height: 16,
          start: 0,
          end: 100,
          borderColor: AXIS_LINE,
          backgroundColor: rgba(INK, 0.04),
          fillerColor: rgba(ACCENT, 0.16),
          handleStyle: { color: ACCENT, borderColor: ACCENT },
          moveHandleStyle: { color: ACCENT },
          dataBackground: {
            lineStyle: { color: rgba(INK, 0.3) },
            areaStyle: { color: rgba(INK, 0.08) },
          },
          textStyle: { color: INK2, fontFamily: MONO, fontSize: 10 },
        },
      ],
      series: [],
    };
  }

  function markLine(data, color) {
    return {
      symbol: "none",
      silent: true,
      label: { show: false },
      lineStyle: { type: "dashed", color: color || MUTED, width: 1 },
      data: data || [],
    };
  }

  // ---- Chart 1: Replicas (HPA horizontal) ----

  function repSeries() {
    var marks = [];
    if (lastHpa && !lastHpa.error) {
      if (lastHpa.min != null) marks.push({ yAxis: lastHpa.min });
      if (lastHpa.max != null) marks.push({ yAxis: lastHpa.max });
    }
    return [
      {
        name: "pods",
        type: "line",
        step: "end",
        showSymbol: false,
        sampling: "lttb",
        data: repData,
        lineStyle: { width: 1.8, color: ACCENT },
        itemStyle: { color: ACCENT },
        areaStyle: { color: rgba(ACCENT, 0.08) },
        markLine: markLine(marks),
      },
      {
        name: "hpa desired",
        type: "line",
        step: "end",
        showSymbol: false,
        sampling: "lttb",
        data: desData,
        lineStyle: { width: 1.4, type: "dashed", color: INK },
        itemStyle: { color: INK },
      },
    ];
  }

  // ---- Chart 2: Utilization vs. Target (HPA-Treiber) ----

  function utilSeries() {
    var targets = (lastHpa && lastHpa.targets) || {};
    var marks = [];
    Object.keys(targets).forEach(function (res) {
      if (targets[res] != null) marks.push({ yAxis: targets[res] });
    });
    var series = [];
    [["cpu", ACCENT, "solid"], ["memory", INK, "solid"]].forEach(function (cfg) {
      var res = cfg[0];
      if (!utilData[res].length && !(lastHpa && lastHpa.currentMetrics && lastHpa.currentMetrics[res])) return;
      series.push({
        name: res + " % of request",
        type: "line",
        showSymbol: false,
        sampling: "lttb",
        data: utilData[res],
        lineStyle: { width: 1.8, color: cfg[1], type: cfg[2] },
        itemStyle: { color: cfg[1] },
      });
    });
    // Target-Marken an die erste Serie haengen (yAxis der Serie greift)
    if (series.length) series[0].markLine = markLine(marks);
    return series;
  }

  // ---- Chart 3: requests vs. VPA-Empfehlung (VPA vertikal) ----

  function vpaSeries() {
    var max = (lastVpa && lastVpa.maxAllowed) || {};
    var maxCpu = parseCpu(max.cpu);
    var maxMem = parseMem(max.memory);
    return [
      {
        name: "cpu request",
        type: "line",
        step: "end",
        showSymbol: false,
        sampling: "lttb",
        yAxisIndex: 0,
        data: vpaData.cpuReq,
        lineStyle: { width: 1.8, color: ACCENT },
        itemStyle: { color: ACCENT },
        markLine: markLine(maxCpu != null ? [{ yAxis: maxCpu }] : []),
      },
      {
        name: "cpu target",
        type: "line",
        step: "end",
        showSymbol: false,
        sampling: "lttb",
        yAxisIndex: 0,
        data: vpaData.cpuTarget,
        lineStyle: { width: 1.4, type: "dashed", color: ACCENT },
        itemStyle: { color: ACCENT },
      },
      {
        name: "memory request",
        type: "line",
        step: "end",
        showSymbol: false,
        sampling: "lttb",
        yAxisIndex: 1,
        data: vpaData.memReq,
        lineStyle: { width: 1.8, color: INK },
        itemStyle: { color: INK },
        markLine: markLine(maxMem != null ? [{ yAxis: maxMem / 1024 / 1024 }] : []),
      },
      {
        name: "memory target",
        type: "line",
        step: "end",
        showSymbol: false,
        sampling: "lttb",
        yAxisIndex: 1,
        data: vpaData.memTarget,
        lineStyle: { width: 1.4, type: "dashed", color: INK },
        itemStyle: { color: INK },
      },
    ];
  }

  // ---- Chart-Lifecycle ----

  // Achsen-Konfig pro Chart als Fabrik, damit ein Theme-Wechsel (hell/dunkel)
  // die Basis-Optionen (Achsen, Gitter, DataZoom) mit frischen Farben neu bauen
  // kann - vorgebaute Objekte wuerden die Farben der Bauzeit eingefroren tragen
  var chartDefs = {};

  function ensureCharts() {
    if (!charts.rep && chartEl) {
      charts.rep = echarts.init(chartEl);
      chartDefs.rep = {
        y: function () {
          return [valueAxis("pods", maxWithHeadroom(1, 1), { interval: 1, axisLabel: { formatter: "{value}" } })];
        },
        right: undefined,
      };
      charts.rep.setOption(baseOption(chartDefs.rep.y(), chartDefs.rep.right));
    }
    if (!charts.util && utilChartEl) {
      charts.util = echarts.init(utilChartEl);
      chartDefs.util = {
        y: function () {
          return [valueAxis("% of requests", maxWithHeadroom(100, 50), { axisLabel: { formatter: "{value}%" } })];
        },
        right: undefined,
      };
      charts.util.setOption(baseOption(chartDefs.util.y(), chartDefs.util.right));
    }
    if (!charts.vpa && vpaChartEl) {
      charts.vpa = echarts.init(vpaChartEl);
      chartDefs.vpa = {
        y: function () {
          return [
            valueAxis("cpu (m)", maxWithHeadroom(100, 50)),
            valueAxis("memory (Mi)", maxWithHeadroom(128, 64), { position: "right", splitLine: { show: false } }),
          ];
        },
        right: 44,
      };
      charts.vpa.setOption(baseOption(chartDefs.vpa.y(), chartDefs.vpa.right));
    }
    applyRunZoom(); // Event kam evtl. vor der Chart-Init
  }

  function rebaseCharts() {
    Object.keys(charts).forEach(function (k) {
      var def = chartDefs[k];
      if (charts[k] && def) charts[k].setOption(baseOption(def.y(), def.right));
    });
    // baseOption setzt dataZoom (start:0, end:100) zurueck - Run-Zoom wieder
    // herstellen, sonst kippt das Fenster beim Theme-Wechsel auf volle Breite
    applyRunZoom();
  }

  // Dark-Mode-Wechsel live mitziehen: theme.js (laeuft als parser-blocking
  // Script vor diesem defer-Bundle) feuert nach dem Toggle das Event
  // "themechange". Der eigene mq-Listener ist Fallback, falls theme.js fehlt.
  function onThemeChange() {
    readTheme();
    rebaseCharts();
    renderAll();
  }

  window.addEventListener("themechange", onThemeChange);
  var mq = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)");
  if (mq) {
    if (mq.addEventListener) mq.addEventListener("change", onThemeChange);
    else if (mq.addListener) mq.addListener(onThemeChange); // Safari < 14
  }

  // dataZoom linke Kante auf den Run-Start setzen (5 s Puffer), rechte Kante
  // bleibt end:100 -> Fenster folgt weiter live.
  function applyRunZoom() {
    if (!runStartMs) return;
    Object.keys(charts).forEach(function (k) {
      if (charts[k]) {
        charts[k].dispatchAction({
          type: "dataZoom",
          startValue: Math.max(0, runStartMs - 5000),
        });
      }
    });
  }

  window.addEventListener("lm-run-start", function (ev) {
    var t0 = ev && ev.detail && ev.detail.startedAt;
    if (!t0) return;
    runStartMs = t0;
    applyRunZoom();
  });

  function renderAll() {
    if (charts.rep && chartEl.clientWidth) charts.rep.setOption({ series: repSeries() });
    if (charts.util && utilChartEl.clientWidth) charts.util.setOption({ series: utilSeries() });
    if (charts.vpa && vpaChartEl.clientWidth) charts.vpa.setOption({ series: vpaSeries() });
  }

  function scheduleRender() {
    ensureCharts();
    if (chartPending) return;
    chartPending = true;
    // auf ~8 fps drosseln: Text-Updates pro Poll wuerden sonst zittern
    setTimeout(function () {
      chartPending = false;
      renderAll();
    }, 120);
  }

  window.addEventListener("resize", function () {
    Object.keys(charts).forEach(function (k) {
      if (charts[k]) charts[k].resize();
    });
  });

  // ---- Legenden + Meta-Texte (statisch nach Labels, Werte via textContent) ----

  function buildLegends() {
    buildLegend(legendEl, [
      { label: "pods", sw: "" },
      { label: "hpa desired", sw: "lm-sw-ink lm-sw-dash" },
    ]);
    buildLegend(utilLegendEl, [
      { label: "cpu % of request", sw: "" },
      { label: "memory % of request", sw: "lm-sw-ink" },
      { label: "target", sw: "lm-sw-dash lm-sw-muted" },
    ]);
    buildLegend(vpaLegendEl, [
      { label: "cpu request", sw: "" },
      { label: "cpu target", sw: "lm-sw-dash" },
      { label: "memory request", sw: "lm-sw-ink" },
      { label: "memory target", sw: "lm-sw-ink lm-sw-dash" },
    ]);
  }

  function setMeta(elm, text) {
    if (elm && elm.textContent !== text) elm.textContent = text;
  }

  function updateMeta(hpa, vpa, deploy) {
    if (hpa && !hpa.error) {
      // null-Guard: min/max koennen kurzzeitig fehlen, dann lieber leerer Meta-Text
      setMeta(repMetaEl, hpa.min != null && hpa.max != null
        ? "HPA min " + hpa.min + ", max " + hpa.max : "");
      var t = [];
      ["cpu", "memory"].forEach(function (res) {
        if (hpa.targets && hpa.targets[res] != null) {
          t.push((res === "cpu" ? "CPU" : res) + " " + hpa.targets[res] + "%");
        }
      });
      setMeta(utilMetaEl, t.length ? "target " + t.join(", ") : "");
    }
    if (vpa && !vpa.error) {
      var ma = vpa.maxAllowed || {};
      var def = deploy && !deploy.error && deploy.requests ? deploy.requests : null;
      // updateMode/maxAllowed sind API-Feldnamen und bleiben wörtlich stehen
      var parts = ["VPA updateMode " + (vpa.updateMode || "?")];
      if (def) parts.push("deployment default " + (def.cpu || "-") + "/" + (def.memory || "-"));
      parts.push("maxAllowed " + (ma.cpu || "-") + "/" + (ma.memory || "-"));
      setMeta(vpaMetaEl, parts.join(", "));
    }
  }

  // Ohne VPA im Cluster (z.B. OKD) bleibt das VPA-Chart ausgeblendet
  function toggleVpaPanel() {
    var panel = vpaChartEl && vpaChartEl.closest(".lm-chart-inset");
    if (!panel || panel.classList.contains("hidden") === !lastVpa) return;
    panel.classList.toggle("hidden", !lastVpa);
    if (lastVpa && charts.vpa) charts.vpa.resize();
  }

  // ---- data ingestion: Poll /state -> ein Sample pro Chart ----

  function trim(arr, cutoff) {
    var i = 0;
    while (i < arr.length && arr[i][0] < cutoff) i++;
    if (i > 0) arr.splice(0, i);
  }

  function trimAll(cutoff) {
    trim(repData, cutoff);
    trim(desData, cutoff);
    Object.keys(utilData).forEach(function (k) { trim(utilData[k], cutoff); });
    Object.keys(vpaData).forEach(function (k) { trim(vpaData[k], cutoff); });
  }

  // /state liefert {time, pods, hpa, vpa, deploy}, Sektionen mit "error" werden
  // uebersprungen, der Rest der Konsole bleibt brauchbar.
  function feedState(state) {
    if (!state || state.error) return false;
    var t = Date.parse(state.time) || Date.now();
    var pods = state.pods || [];
    if (!chip) {
      chip = buildChip();
      stationsEl.appendChild(chip.el);
    }
    chip.pods.textContent = pods.length + (pods.length === 1 ? " pod" : " pods");

    var hpa = state.hpa && !state.hpa.error ? state.hpa : null;
    var vpa = state.vpa && !state.vpa.error ? state.vpa : null;
    var deploy = state.deploy && !state.deploy.error ? state.deploy : null;
    if (hpa) lastHpa = hpa;
    if (vpa) lastVpa = vpa;
    if (deploy) lastDeploy = deploy;
    toggleVpaPanel();
    updateMeta(hpa, vpa, deploy);

    // Monotonie-Guard: ein Sample mit t <= lastT wuerde die Linien rueckwaerts
    // malen (Zickzack)
    if (t > lastT) {
      lastT = t;
      repData.push([t, pods.length]);
      if (hpa && hpa.desired != null) desData.push([t, hpa.desired]);
      if (hpa && hpa.currentMetrics) {
        ["cpu", "memory"].forEach(function (res) {
          var cm = hpa.currentMetrics[res];
          if (cm && cm.utilization != null) utilData[res].push([t, cm.utilization]);
        });
      }
      if (vpa) {
        var cpuReq = avgPodRequest(pods, "cpu", parseCpu);
        var memReq = avgPodRequest(pods, "memory", parseMem);
        if (cpuReq != null) vpaData.cpuReq.push([t, cpuReq]);
        if (memReq != null) vpaData.memReq.push([t, memReq / 1024 / 1024]);
        var tgt = vpa.target || {};
        var cpuT = parseCpu(tgt.cpu);
        var memT = parseMem(tgt.memory);
        vpaData.cpuTarget.push([t, cpuT]); // null = noch keine Empfehlung
        vpaData.memTarget.push([t, memT != null ? memT / 1024 / 1024 : null]);
      }
      trimAll(t - windowMs);
    }
    buildLegends();
    scheduleRender();
    return true;
  }

  function setStatus(ok) {
    // kein Status-Text im Panel - offline wird nur gedimmt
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
