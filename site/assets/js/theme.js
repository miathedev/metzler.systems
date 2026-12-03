/**
 * theme.js - setzt die Klasse .dark auf <html>, wenn das OS Dark Mode
 * bevorzugt (prefers-color-scheme). Die Dark-Palette liegt in custom.css
 * unter .dark. Externes Script ohne defer: es laeuft im <head> vor dem ersten
 * Paint, damit Dark-Mode-Nutzer keinen hellen Flash sehen. Kein Inline-Script
 * wegen CSP script-src 'self' (charts/website/templates/middleware.yaml).
 * Nach jedem Wechsel feuert es das window-Event "themechange", damit
 * live-metrics.js die Chart-Farben neu aus den CSS-Variablen liest.
 */
(function () {
  "use strict";

  if (!window.matchMedia) return;

  var mq = window.matchMedia("(prefers-color-scheme: dark)");

  function apply() {
    document.documentElement.classList.toggle("dark", mq.matches);
    window.dispatchEvent(new CustomEvent("themechange"));
  }

  apply();
  if (mq.addEventListener) mq.addEventListener("change", apply);
  else if (mq.addListener) mq.addListener(apply); // Safari < 14
})();
