---
title: "Privacy / Datenschutz"
description: "Datenschutzerklärung von metzler.systems, betrieben von einer Privatperson. Kein Tracking zu Analysezwecken, keine Cookies. Hosting: netcup (Nürnberg, Deutschland)."
sitemap:
  disable: true
---

*This page contains the legally relevant privacy declaration. As the operator is based in Germany, the binding version is German, even though the rest of this site is in English.*

Stand: 1. Januar 2027

## 1. Verantwortliche

Diese Website wird als rein private, nicht kommerzielle persönliche Website betrieben. Ein kommerzielles Angebot (insbesondere ein Rechtsgeschäft) wird hier nicht angebahnt, eine Impressumspflicht nach § 5 DDG besteht für rein private Websites daher nicht. Zur Transparenz:

Verantwortliche im Sinne der DSGVO: Mia Metzler
Kontakt: {{< email img="kontakt" >}} (als Bild, damit die Adresse nicht von Spam-Bots ausgelesen werden kann)

## 2. Allgemeines zur Datenverarbeitung

Diese Website wird statisch ausgeliefert, ergänzt um einen öffentlichen Status-Endpunkt (siehe letzter Punkt). Konkret bedeutet das:

- Keine Cookies, die Website setzt keine Cookies und verwendet keinen lokalen Speicher für Analysezwecke (der Sitzungsspeicher dient ausschliesslich dem Lasttest-Auslöser, siehe nächster Punkt).
- Kein Tracking zu Analysezwecken, keine Analyse-Tools, keine Werbe- oder Social-Media-Plugins. Die einzige Ausnahme ist der Lasttest-Auslöser unter `/api/load/`, siehe nächster Punkt.
- Keine externen Ressourcen, CSS und JavaScript werden ausschliesslich von dieser Domain geladen, insbesondere werden keine Schriftarten (z. B. Google Fonts) von Dritten nachgeladen.
- Referrer-Politik: Die Seite ist so konfiguriert, dass beim Klick auf externe Links (z. B. LinkedIn, GitHub, Bandcamp, Hackerspaces) keine Information über die zuletzt besuchte Seite übertragen wird (`no-referrer`). Die verlinkten Websites verarbeiten Ihre Daten ab dem Aufruf nach ihren eigenen Datenschutzbestimmungen.
- Öffentlicher Status-Endpunkt: Unter `/api/metrics/state` liefert die Website Metadaten der eigenen Website-Pods aus (Name, UID, Namespace, Labels, Erstellungszeitpunkt, Phase, Grund und Zustand) sowie deren Resource-requests und -limits und den Status von HPA, VPA und Deployment der Website-App (Replicas, Utilization vs. Ziel, VPA-Empfehlung, Default-requests des Deployments). Der Endpunkt ist ohne Authentifizierung erreichbar, es werden dabei keine personenbezogenen Daten der Besucher verarbeitet oder übertragen.
- Lasttest-Auslöser (`/api/load/`): Beim Besuch der Startseite kann die Seite einmalig pro Sitzung einen kurzen Lasttest gegen die eigene Website auslösen (öffentliche Demo, siehe `apps/load/` in diesem Repository). Dafür werden für etwa eine Sekunde technische Browser-Signale gesammelt (z. B. ob Plugins vorhanden sind, welcher WebGL-Renderer gemeldet wird, ob Mausbewegungen oder Klicks stattfanden und wie lange es bis zur ersten Eingabe dauerte) und als `POST /api/load/` gesendet. Zweck und Rechtsgrundlage ist ausschliesslich die Unterscheidung echter menschlicher Besucher von automatisierten Bots (Art. 6 Abs. 1 lit. f DSGVO, berechtigtes Interesse an der Abwehr automatisierter Zugriffe und am Schutz der eigenen Infrastruktur). Die Signale werden serverseitig nur als Annotation an einem Kubernetes-Job abgelegt, der spätestens nach einer Stunde automatisch gelöscht wird (TTL). Es wird kein Fingerprint gebildet und die Signale werden nicht mit der IP-Adresse verknüpft gespeichert (die IP erscheint nur im allgemeinen Server-Log, siehe Abschnitt 3). Eine nachträgliche Korrelation über gemeinsame Zeitstempel von Server-Log und Job-Annotation ist technisch nicht ausgeschlossen, beide Daten werden jedoch nur kurzfristig vorgehalten. Der Aufruf selbst ist wie jeder Seitenaufruf im Server-Log erfasst. Zur Missbrauchsabwehr (Rate-Limit gegen wiederholtes Auslösen) speichert der Last-Service die IP-Adresse des Aufrufs zusätzlich kurzzeitig im Arbeitsspeicher des eigenen Pods (die einzelnen Zeitstempel verfallen nach spätestens 10 Minuten, Rechtsgrundlage ebenfalls Art. 6 Abs. 1 lit. f DSGVO). Auch die Endpunkte unter `/api/metrics/` und `/api/load/` werden pro IP-Adresse kurzzeitig gedrosselt, die IP wird dafür bis zu 60 Sekunden nur im Arbeitsspeicher des Ingress-Controllers vorgehalten (ebenfalls Art. 6 Abs. 1 lit. f DSGVO) und nicht protokolliert.

## 3. Hosting: netcup (Nürnberg, Deutschland)

Die Website wird als statische Seite von einem nginx-Container (Image wird aus diesem [Repository](https://github.com/miathedev/metzler.systems) gebaut, siehe [site/Dockerfile](https://github.com/miathedev/metzler.systems/blob/main/site/Dockerfile)) auf einem eigenen Kubernetes-Cluster (OKD) ausgeliefert. Der Cluster wird von der Verantwortlichen selbst betrieben und läuft auf einem gemieteten Server der netcup GmbH, Emmy-Noether-Straße 10, 76131 Karlsruhe, Deutschland. Serverstandort: Nürnberg, Deutschland. Die Daten werden damit innerhalb der EU verarbeitet. Soweit netcup dabei personenbezogene Daten (insbesondere die Server-Logfiles, siehe unten) verarbeitet, geschieht das als Auftragsverarbeiter nach Art. 28 DSGVO, netcup stellt einen entsprechenden Auftragsverarbeitungsvertrag bereit (https://www.netcup.com/en/helpcenter/documentation/general/dpa). Datenschutzhinweise von netcup: https://www.netcup.com/en/contact/data-privacy

Betrieb der Website (GitOps): Das Container-Image wird per CI-Pipeline gebaut und in der [GitHub Container Registry](https://ghcr.io/miathedev/metzler.systems/website) (GHCR) veröffentlicht, der Cluster bezieht es von dort und wird von Argo CD deklarativ aus dem Git-Repository dieser Website deployed (siehe [okd/](https://github.com/miathedev/metzler.systems/tree/main/okd)). Das Image wird serverseitig durch den Cluster abgerufen, dabei fallen keine personenbezogenen Daten der Besucher an. TLS-Zertifikate stellt Let's Encrypt über cert-manager aus, als Ingress-Controller dient der Router von OKD (HAProxy). Ebenfalls über diesen Cluster und Argo CD wird eine kleine Metrics-API betrieben (siehe `apps/metric/` und `okd/metric.yaml` in diesem Repository), die den Status-Endpunkt aus Abschnitt 2 unter `/api/metrics/` bereitstellt und Pod-Metadaten, Resource-requests/-limits sowie HPA-, VPA- und Deployment-Status des Namespace `metzler-systems` ausliefert. Dort läuft ausserdem der Load-Service (`apps/load/` und `okd/load.yaml`), der den Lasttest-Auslöser aus Abschnitt 2 unter `/api/load/` bereitstellt.

Firewall: Der Server vergleicht die IP-Adresse jeder neuen Verbindung mit Länder- und Sperrlisten und lässt nur Verbindungen aus bestimmten Ländern zu. Die Listen liegen auf dem Server selbst, die IP-Adresse wird für diesen Abgleich weder gespeichert noch an Dritte übermittelt. Rechtsgrundlage: Art. 6 Abs. 1 lit. f DSGVO (berechtigtes Interesse an der Abwehr von Angriffen).

Server-Logfiles: Bei jedem Aufruf erhebt und speichert der Webserver (nginx) automatisch:

- IP-Adresse des zugreifenden Geräts
- Datum und Uhrzeit des Zugriffs
- aufgerufene Ressource (URL) und übertragene Datenmenge
- Browsertyp/Betriebssystem (User-Agent)
- ggf. Referrer und Meldungscode

Die Protokolle fallen als Container-Logs auf dem Server an, sie werden nicht in ein zentrales Log-System übertragen. Zweck: technisch fehlerfreier Betrieb, Sicherheit und Missbrauchserkennung. Rechtsgrundlage: Art. 6 Abs. 1 lit. f DSGVO (berechtigtes Interesse an einem sicheren, stabilen Betrieb). Speicherdauer: kurzfristig, alte Einträge werden ab einer festen Grösse automatisch überschrieben, und mit jedem Ersetzen des Containers (z. B. bei einem Update der Website) werden seine Logs gelöscht.

Backups: Die Website selbst wird nicht gesichert, sie ist jederzeit vollständig aus dem Git-Repository und dem Image in der GHCR reproduzierbar (GitOps), das Repository ist die massgebliche Quelle: https://github.com/miathedev/metzler.systems. Vor grösseren Wartungsarbeiten kann ein Abbild des gesamten Servers bei netcup erstellt werden, das auch die zu diesem Zeitpunkt vorhandenen Logs enthält.

## 4. Ihre Rechte

Sie haben das Recht auf:

- Auskunft (Art. 15 DSGVO), Berichtigung (Art. 16), Löschung (Art. 17), Einschränkung der Verarbeitung (Art. 18), Datenübertragbarkeit (Art. 20) sowie Widerspruch gegen die Verarbeitung (Art. 21)
- Beschwerde bei einer Datenschutz-Aufsichtsbehörde (Art. 77 DSGVO). Zuständig ist der Landesbeauftragte für den Datenschutz und die Informationsfreiheit Baden-Württemberg, Lautenschlagerstrasse 20, 70173 Stuttgart, https://www.baden-wuerttemberg.datenschutz.de/

Anfragen richten Sie bitte an {{< email img="kontakt" >}}.

## 5. Aktualität und Anpassung

Diese Erklärung wird bei Änderungen der Website oder der eingesetzten Dienste angepasst. Es gilt die jeweils aktuell veröffentlichte Fassung.
