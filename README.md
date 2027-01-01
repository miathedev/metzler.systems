# Metzler.systems Webseite

Infrastructure as Code meiner Website: https://metzler.systems

[![website-image](https://github.com/miathedev/metzler.systems/actions/workflows/website.yml/badge.svg)](https://github.com/miathedev/metzler.systems/actions/workflows/website.yml)
[![metric-image](https://github.com/miathedev/metzler.systems/actions/workflows/metric.yml/badge.svg)](https://github.com/miathedev/metzler.systems/actions/workflows/metric.yml)
[![load-image](https://github.com/miathedev/metzler.systems/actions/workflows/load.yml/badge.svg)](https://github.com/miathedev/metzler.systems/actions/workflows/load.yml)
[![terraform](https://github.com/miathedev/metzler.systems/actions/workflows/terraform.yml/badge.svg)](https://github.com/miathedev/metzler.systems/actions/workflows/terraform.yml)

## Was in diesem Repo lebt

- `site/`: statische Hugo-Website (eigenes Theme auf MUI CSS, kein HugoBlox/Tailwind) mit Live-Metrics-Konsole auf der Startseite (pollt Pod-Metadaten per `/api/metrics/state`, gerendert mit ECharts)
- `apps/metric/`: Metrics-API (FastAPI). Liefert Pod-Metadaten der website unter `/api/metrics/state`
- `apps/load/`: Load-Service (FastAPI). Startet k6 als batch/v1-Job gegen die Website, damit der HPA-Skalierungsschritt als Stufe im Live-Graphen sichtbar wird
- `charts/`: Helm-Charts fuer website, metric und load
- `flux/cluster/infomaniak/`: GitOps-Deploy (Flux) auf die Infomaniak Public Cloud in der Schweiz
- `okd/`: Deploy auf OKD (Argo CD), bestellt website, metric und load als Crossplane-`Application`
- `terraform/`: Setup eines frischen Kubernetes Node auf OS und Hardware Ebene
- `bootstrap/`: Setup eines frischen Kubernetes Node auf Kubernetes Ebene (Storage-Provisioner, ...)
- `dev/`: lokaler kind-Stack, testet dieselben Charts ohne prod anzufassen (siehe `dev/README.md`)

`apps/load/` und `apps/metric/` teilen sich absichtlich das Code-Skelett (config.py, k8s.py, ruff.toml, Dockerfile): zwei unabhaengige Deployables mit getrennter CI und getrennten Images, ganz ohne gemeinsames Paket. Wie bei den Helm-Charts (Copy-Paste-Hinweis in `dev/README.md`) wird die Dopplung bewusst in Kauf genommen, solange die Apps klein bleiben.

## Architektur

Build- und Deploy-Pfad von GitHub ueber ghcr.io in den Cluster, Request-Flow vom Browser ueber Traefik zu den Apps.
Ergaenzend im Cluster: Kyverno-Policies, VPA-Controller (ns vpa, siehe [Autoscaling](#autoscaling-hpa--vpa--cluster-autoscaler) unten), NetworkPolicies (default-deny im Namespace website, Egress von metric und load nur DNS + K8s-API, load zusaetzlich auf die website-Pods als k6-Ziel) und Traefik-RateLimits auf /api/load/ und dem /api/metrics-Endpunkt (state).

```mermaid
flowchart TB
    subgraph GH["GitHub-Repo miathedev/metzler.systems"]
        SRC["site/ apps/ charts/ flux/ dev/"]
        CI["GitHub Actions: website.yml metric.yml load.yml<br/>website: shellcheck, apps: ruff + pytest + helm lint/template<br/>alle: Trivy-Scan, buildx-Push, bump-tag"]
        GHCR["ghcr.io/miathedev/metzler.systems<br/>Images website metric load, Tags sha-Short-SHA + latest auf main"]
        SRC --> CI
        CI --> GHCR
        CI -.->|"bump-tag commit<br/>aktualisiert den Chart-Tag"| SRC
        TF["terraform/"]
        BS["bootstrap/"]
    end

    subgraph MIG["Baut und konfiguriert neuen Cluster"]
        NC["Terraform konfiguriert nur den Server<br/>State lokal in terraform/terraform.tfstate"]
    end

    TF -.-> NC

    subgraph CL["Kubernetes-Cluster: Infomaniak Public Cloud Schweiz"]
        FLUX["Flux: GitRepository main (Poll 1 min) + Kustomization<br/>path flux/cluster/infomaniak, prune, Reconcile alle 10 min"]
        subgraph PLAT["Plattform-Services"]
            KYV["Kyverno (ns kyverno) + ValidatingPolicies<br/>Admission-Webhook redundant"]
            CM["cert-manager (ns cert-manager)<br/>ClusterIssuer letsencrypt-prod + staging"]
            TR["Traefik (ns traefik) DaemonSet + LoadBalancer<br/>IngressClass traefik"]
            MS["metrics-server (ns kube-system)<br/>kubectl top + VPA-Recommender"]
            VPA["VPA-Controller (ns vpa)<br/>CRs in ns website: website Initial, metric/load Off"]
        end
        subgraph NSW["Namespace website"]
            WEB["website: nginx-unprivileged, statische Hugo-Site<br/>HPA 2 bis 10 bei 80 Prozent CPU/RAM"]
            MET["metric: FastAPI<br/>Pod-Metadaten per /api/metrics/state"]
            LD["load: FastAPI<br/>POST /api/load/ startet 5-min k6-Job, 409 bei aktivem Run"]
            K6["batch/v1-Job k6 (Image grafana/k6, Docker Hub)<br/>Last-Run gegen die website"]
        end
    end

    subgraph DEV["Lokaler Test-Stack"]
        KIND["dev/setup.sh: kind-Cluster + gleiche Charts<br/>mkcert-CA, metzler.systems auf 127.0.0.1"]
    end

    BROWSER["Browser"]

    SRC -.->|"dev/setup.sh"| KIND
    GH -.->|"GitRepository: pull main"| FLUX
    FLUX -->|"HelmReleases deployen"| KYV
    FLUX --> CM
    FLUX --> TR
    FLUX --> MS
    FLUX --> VPA
    FLUX --> WEB
    FLUX --> MET
    FLUX --> LD
    GHCR -.->|"kubelet Image-Pull"| WEB
    GHCR -.-> MET
    GHCR -.-> LD
    CM -.->|"TLS-Zertifikate als Ingress-Secrets"| TR
    LD -->|"erstellt Job"| K6
    K6 -->|"HTTP-Last"| WEB
    BROWSER -->|"https://metzler.systems"| TR
    TR -->|"/"| WEB
    TR -->|"/api/metrics"| MET
    TR -->|"/api/load"| LD
    TR -.->|"/api/metrics/state (Poll alle 3 s)"| BROWSER
```

### Autoscaling: HPA + VPA + Cluster Autoscaler

Bei steigender Last skalieren drei Ebenen hoch: Replica-Anzahl (laufende Kopien der Website), Pod-Requests (pro Kopie reservierte CPU/RAM), Node-Anzahl (virtuelle Server beim Provider).
Der HPA erhoeht die Replica-Anzahl der Website auf 2 bis 10 bei 80 Prozent CPU/RAM.
Jeder neu angelegte Website-Pod bekommt seine Requests vom VPA-Admission-Webhook (updateMode `Initial`, laufende Pods werden nicht evictet, metric und load stehen auf `Off` und liefern nur Empfehlungen).
Passen die Pods ressourcentechnisch nicht mehr auf die vorhandenen Nodes, bleibt ein Pod pending und der provider-seitige Cluster Autoscaler von Infomaniak baut ueber die Instance-Pools einen Worker-Node hinzu.
Beim Drain schuetzt die PDB (minAvailable 1, nur voluntary disruptions). Beim Scheduling verteilt topologySpread die Pods best effort auf die Nodes (ScheduleAnyway).

Guardrails gegen Skalierungs-Loops:

- `maxAllowed` der Website-VPA bleibt unter der Allocatable der kleinsten Autoscaler-Nodes (a1-ram2: 940m CPU), sonst baut der CA Nodes, auf denen die neuen Pods nie passen
- `Initial` statt `Recreate`/`Auto` beim VPA: `Recreate`/`Auto` evicten Pods und aendern die Requests, gegen die der HPA die Utilization misst. Kyverno erzwingt `Off`/`Initial` und ns website (`validatingpolicy-vpa.yaml`), weil der VPA-Updater clusterweites pods/eviction hat
- behavior-Block im HPA: scaleDown erst nach 600 s Stabilisierung und hoechstens 50 Prozent der Pods pro Minute, gegen Flapping an der 80-Prozent-Schwelle

```mermaid
flowchart TB
    subgraph NSW["Namespace website"]
        WEB["website Deployment<br/>HPA 2 bis 10 + PDB minAvailable 1<br/>topologySpread hostname maxSkew 1"]
        MET["metric Deployment<br/>1 Replica, zustandslos"]
        LD["load Deployment<br/>1 Replica, Single-Run-Lock"]
    end
    MS["metrics-server (ns kube-system)<br/>metrics.k8s.io"]
    HPA["HPA website<br/>CPU/RAM je 80 Prozent"]
    VPAC["VPA-Controller (ns vpa)<br/>Recommender + Updater, Admission-Webhook nur fuer ns website (namespaceSelector)"]
    VPACR["VPA-Objekte (ns website)<br/>website Initial mit maxAllowed 500m CPU / 512Mi<br/>metric und load Off (nur Empfehlungen)"]
    POOLS["Cluster Autoscaler (provider-seitig, Infomaniak)<br/>Autoscaler-Instance-Pools (Flavor a1-ram2-disk20-perf1)<br/>permanenter Pool (Flavor a2-ram4-disk50-perf1)"]
    NODES["Worker-Nodes<br/>scale up/down je nach Pod-Requests"]

    MS -->|"Metriken"| HPA
    MS -->|"Metriken"| VPAC
    HPA -->|"skaliert Replicas 2 bis 10"| WEB
    VPAC -->|"Empfehlungen"| VPACR
    VPACR -->|"targetRef"| WEB
    VPACR -->|"targetRef"| MET
    VPACR -->|"targetRef"| LD
    VPAC -.->|"Initial: Requests bei Pod-Neuanlage, kein Evict"| WEB
    WEB -.->|"Pod pending: Insufficient cpu"| POOLS
    POOLS --> NODES
```

## Quickstart: lokaler Test-Stack

Voraussetzungen: docker, kind, helm, kubectl, curl, sha256sum, git, ss (prüft setup.sh selbst) und einmalig sudo

`dev/run-tests.sh` braucht zusätzlich python3 (Suiten load/metric), hugo + `site/node_modules` via pnpm (Suite hugo) und helm (Suite helm). Fehlende Tools lassen die jeweilige Suite weich ausfallen (uebersprungen), siehe dev/README.md

```sh
dev/setup.sh              # kind-Cluster + alle Releases (fragt einmalig nach sudo fuer /etc/hosts + mkcert-CA)
dev/dev-image.sh metric   # nach App-Aenderung: Image lokal bauen, in kind laden, deployen
dev/run-tests.sh          # alle automatischen Tests lokal laufen lassen, ohne Cluster (siehe dev/README.md)
dev/teardown.sh           # Cluster herunterfahren, kubectl-Kontext wiederherstellen
```

Danach im Browser: https://metzler.systems/ (Live-Metrics-Konsole), https://metzler.systems/api/metrics/state, https://metzler.systems/api/load/status. Ist Host-Port 80/443 belegt, laufen die URLs stattdessen auf Port 8443 (gibt setup.sh aus).

## Deploy auf OKD

Argo CD im Repo `okd-cluster` liest den Ordner `okd/` und legt daraus drei Objekte vom Typ `Application` im Namespace `experimente` an. Die Crossplane-Composition dazu (`platform/crossplane/apis/application.yaml` in `okd-cluster`) macht daraus Deployment, Service, Ingress und HPA. Neue Image-Tags traegt die CI wie bei den Helm-Charts selbst ein.

Unterschiede zu Infomaniak: Es gibt keinen VPA (die Startseite blendet das Chart aus), die Umleitung von www macht nginx, und die Rate-Limits setzt der OKD-Router.

## Quellen:
* CSS-Framework: MUI CSS https://www.muicss.com/ (Vendor-CSS aus dem npm-Paket `muicss`, umgefärbt in `site/assets/css/custom.css`)

## Pre-Commit-Hooks

Einmalig pro Clone aktivieren:

```sh
git config core.hooksPath .githooks
```

Die Hooks in `.githooks/` rufen `pre-commit.sh` im Repo-Root auf. Dort laufen
alle lokalen Checks. Neue Checks in `pre-commit.sh` als `check_<name>()`
definieren und in der `CHECKS`-Liste registrieren. Einzelne Checks
ueberspringen: `SKIP=gitleaks git commit ...`

## Commit-Style

`<Topic>: <beschreibung>`, z.B. `Fix: kyverno admission ...` oder
`chore(website): image auf <sha> [skip ci]`. Topic ist ein Wort aus Buchstaben
und Ziffern, optional mit Scope in Klammern. Merge-, `fixup!`- und
`squash!`-Commits sind ausgenommen. Erzwungen durch `.githooks/commit-msg`
(Pattern: `COMMIT_MSG_PATTERN` in `pre-commit.sh`).

## VSCode

Geteilte Workspace-Dateien liegen in `.vscode/`: Extension-Empfehlungen, Settings, Tasks und Debug-Konfigs fuer die FastAPI-Apps. Alles andere unter `.vscode/` bleibt lokal und ist gitignored. Nuetzliche Tasks: alle Tests (`dev/run-tests.sh`), kind-Stack starten/stoppen, App-Image neu bauen und deployen.
