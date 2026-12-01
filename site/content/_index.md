---
# Leave the homepage title empty to use the site title
title: ''
summary: ''
date: 2026-01-05
type: landing

sections:
  # Developer Hero - name, typewriter role, social links, one CTA
  - block: dev-hero
    id: hero
    content:
      username: me
      show_scroll_indicator: false
      typewriter:
        enable: true
        prefix: "I build"
        strings:
          - "self-hosted Kubernetes clusters"
          - "observability stacks that answer why"
          - "HA platforms that fail over quietly"
          - "Linux infrastructure since childhood"
        type_speed: 70
        delete_speed: 40
        pause_time: 2500
    design:
      style: centered
      avatar_shape: circle
      spacing:
        padding: ["6rem", "0", "4rem", "0"]

  # Live-Cluster-Metriken - Eye-Catcher, zur Laufzeit von der Metrics-API gespeist
  - block: live-metrics
    id: live
    content:
      title: "Live metrics"
      endpoint: /api/metrics/state
      poll_seconds: 3
      # Graph zeigt die letzten 20 Minuten
      window_seconds: 1200
    design:
      spacing:
        padding: ["3rem", "0", "4rem", "0"]

  # Experience Timeline
  - block: resume-experience
    id: experience
    content:
      title: Experience
      date_format: Jan 2006
      items:
        - title: Freelance Infrastructure Engineer
          company: Leo Skull GmbH
          company_url: ''
          company_logo: ''
          location: Oldenburg, DE
          date_start: '2025-08-01'
          date_end: '2026-08-01'
          description: |2-
            * Operation of the production cluster migrated from Google Cloud to self-hosted Kubernetes, as a freelance side activity alongside full-time employment
            * Maintenance, consulting and support
            * Tech stack: Kubernetes, Ansible, Bash, GitLab CI/CD
        - title: System Engineer & DevOps Engineer
          company: bpm consult ag
          company_url: https://www.bpm-consult.com/
          company_logo: ''
          location: Hägendorf (SO), CH
          date_start: '2024-04-01'
          date_end: ''
          description: |2-
            * Platform behind beeline, ERP & e-commerce for the book/media trade, 50+ online shops on Linux, KVM and InterSystems IRIS
            * Lead Linux system administrator of the entire data centre, incl. incident response for critical outages
            * Observability stack: Prometheus/Mimir, Loki, Alertmanager, OpenTelemetry, IPMI, data-driven root-cause analysis
            * Highly available container platform with CI/CD, central logging and backups
            * Security hardening: internal PKI with offline root CA, HashiCorp Vault, hardware-key MFA, credential rotation, blameless postmortems
            * Tech stack: Linux, Ansible, Python, GitLab CI/CD, Prometheus, Grafana, Vault
        - title: Infrastructure Engineer
          company: Leo Skull GmbH
          company_url: ''
          company_logo: ''
          location: Oldenburg, DE
          date_start: '2023-06-01'
          date_end: '2024-03-01'
          description: |2-
            * Migrated production infrastructure from Google Cloud to a cost-efficient self-hosted Kubernetes cluster
            * HA SaaS environments with automated failover and load balancing, PHP/Laravel apps with RabbitMQ and MongoDB ported into the cluster
            * Monitoring with Prometheus, Grafana, Loki, shift-left security scans in GitLab CI/CD
            * Automation with Ansible and Bash, backend APIs in Python and PHP
            * Architecture and operation of SD-WAN and corporate networks
            * Tech stack: Kubernetes, Docker, Ansible, Bash, Python, GitLab CI/CD
        - title: DevOps and Embedded Systems
          company: engram GmbH
          company_url: ''
          company_logo: ''
          location: Bremen, DE
          date_start: '2019-01-01'
          date_end: '2023-01-31'
          description: |2-
            * Migrated branch display systems (digital signage, customer guidance) from Windows to Linux, replacing costly Windows licences
            * Build and optimisation of CI/CD pipelines, QA processes, deployment strategies for display hardware and cloud environments
            * Tech stack: Linux, CI/CD, deployment automation
        - title: Working Student, DevOps
          company: hmmh multimediahaus AG
          company_url: ''
          company_logo: ''
          location: Bremen, DE
          date_start: '2018-10-01'
          date_end: '2019-11-30'
          description: |2-
            * Jenkins CI/CD maintenance and modernisation (pipeline parallelisation)
            * JUnit4 to JUnit5 migration, bugfixing in a production Java/Spring e-commerce platform
            * Tech stack: Jenkins, Java, Spring, JUnit
    design:
      columns: '1'
      spacing:
        padding: ["4rem", "0", "4rem", "0"]

  # Contact Section
  - block: contact-info
    id: contact
    content:
      title: Get in touch
      #subtitle: "Hiring for a Kubernetes, DevOps or SRE role? Let's talk, e-mail: {{< email >}}"
      text: |-
        Open to full-time or contract roles. You can also find me on GitHub,
        LinkedIn and Bandcamp (see Links).
    design:
      columns: '1'
      spacing:
        padding: ["4rem", "0", "4rem", "0"]

---
