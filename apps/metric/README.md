# apps/metric — Metrics-API

Veröffentlicht einen Snapshot des Namespace website unter `/api/metrics/state`: Pod-Metadaten inkl. requests (Label-Selector `METRIC_POD_SELECTOR`), HPA (Replicas, Utilization vs. Target), VPA (updateMode, maxAllowed, Empfehlung) und Deployment (Default-requests) der App. Die Live-Konsole der Startseite baut daraus read-only die HPA/VPA-Graphen. Node-Namen und Pod-IPs bleiben intern, Sektionen fallen einzeln mit generischem `error`-Feld aus, nie 500.
