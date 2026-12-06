#!/usr/bin/env bash
#
# pre-commit.sh — alle lokalen Git-Hook-Checks des Repos.
#
# Wird von den Git-Hooks in .githooks/ ausgefuehrt. Einmalig pro Clone
# aktivieren mit:
#
#   git config core.hooksPath .githooks
#
# Modi:
#   pre-commit.sh                      — pre-commit-Hook (.githooks/pre-commit)
#   pre-commit.sh commit-msg <file>    — commit-msg-Hook (.githooks/commit-msg)
#
# Neuen Check hinzufuegen:
#   1. Funktion check_<name>() unten definieren (Rueckgabe 0 = bestanden)
#   2. Funktionsnamen in CHECKS eintragen (bzw. Mode-spezifisch umschalten)
#
# Einzelne Checks ueberspringen (z.B. im Notfall):
#   SKIP=gitleaks git commit ...

set -uo pipefail

# Modus: "pre-commit" (Standard) oder "commit-msg <datei>" (Message-Check).
MODE="${1:-pre-commit}"
MSG_FILE=""
if [[ "$MODE" == "commit-msg" ]]; then
  MSG_FILE="${2:-}"
  # Relativen Pfad absolut machen, bevor wir ins Repo-Root wechseln.
  case "$MSG_FILE" in
    /*) ;;
    "") ;;
    *) MSG_FILE="$PWD/$MSG_FILE" ;;
  esac
fi

if ! REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"; then
  echo "pre-commit.sh: laeuft nur innerhalb eines Git-Repos" >&2
  exit 1
fi
cd "$REPO_ROOT" || exit 1

# Gepinnte Version fuer den Auto-Install von gitleaks (siehe install_gitleaks).
GITLEAKS_VERSION="8.30.1"
# Erlaubter Commit-Style: "<Topic>: <beschreibung>", z.B. "Fix: kyverno ..."
# oder "chore(website): image auf <sha>". Topic: Wort aus Buchstaben/Ziffern,
# optional mit Scope in Klammern. Merge-/fixup-/squash!-Commits siehe
# check_commit_msg.
COMMIT_MSG_PATTERN='^[A-Za-z][A-Za-z0-9_-]*(\([A-Za-z0-9_./-]+\))?: .+'
# Verboten in Text-Inhalten (siehe check_typography): das Semikolon (ausser als Teil
# eines HTML-Entities wie &amp;), jedes Nicht-ASCII-Zeichen ausser Buchstaben
# mit Diakritika (ae/oe/ue/ss/...) und dem Paragraph-Zeichen, sowie Entities,
# die auf solche Zeichen rendern (&mdash; usw.).
TYPO_PATTERN='(?<!&[A-Za-z0-9#]{1,10});|[^\x00-\x7F\x{00A7}\x{00C0}-\x{00D6}\x{00D8}-\x{00F6}\x{00F8}-\x{00FF}]|&(?i:mdash|ndash|rarr|hellip|lsquo|rsquo|ldquo|rdquo|nbsp);'
# Wie TYPO_PATTERN, aber ohne Semikolon-Verbot: fuer Code-Dateien der Site
# (site/assets, site/layouts, site/static, site/tools, site/Dockerfile), die
# samt Kommentaren nur ASCII plus Buchstaben mit Diakritika enthalten
# duerfen. Semikola sind dort legitimer Code.
CODE_TYPO_PATTERN='[^\x00-\x7F\x{00A7}\x{00C0}-\x{00D6}\x{00D8}-\x{00F6}\x{00F8}-\x{00FF}]|&(?i:mdash|ndash|rarr|hellip|lsquo|rsquo|ldquo|rdquo|nbsp);'
# Repo-lokales Verzeichnis fuer auto-installierte Tools (gitignored via .bin/).
LOCAL_BIN="$REPO_ROOT/.bin"
# IP-/Digest-Muster fuer check_no_remote_ips und check_docker_digests.
# IPv6 nur komprimiert (mit ::), MAC-Adressen enthalten kein :: und matchen
# daher nicht. IPv4-Kandidaten werden samt Oktetts in awk validiert.
IPV4_RE='([0-9]{1,3}\.){3}[0-9]{1,3}(/[0-9]{1,2})?'
IPV6_RE='[0-9A-Fa-f:]*::[0-9A-Fa-f:]*'
DIGEST_RE='sha256:[0-9A-Fa-f]+'

FAILED_CHECKS=()

# ---------------------------------------------------------------------------
# gitleaks — scannt die gestageten Aenderungen auf Secrets
# ---------------------------------------------------------------------------

gitleaks_bin() {
  if [[ -n "${GITLEAKS_BIN:-}" ]]; then
    [[ -x "$GITLEAKS_BIN" ]] || return 1
    echo "$GITLEAKS_BIN"
  elif command -v gitleaks >/dev/null 2>&1; then
    command -v gitleaks
  elif [[ -x "$LOCAL_BIN/gitleaks" ]]; then
    echo "$LOCAL_BIN/gitleaks"
  else
    return 1
  fi
}

install_gitleaks() {
  local os arch base tarball sumfile tmp
  os="linux"
  case "$(uname -m)" in
    x86_64)  arch="x64" ;;
    aarch64) arch="arm64" ;;
    *) echo "    nicht unterstuetzte Architektur: $(uname -m)" >&2; return 1 ;;
  esac
  base="https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}"
  tarball="gitleaks_${GITLEAKS_VERSION}_${os}_${arch}.tar.gz"
  sumfile="gitleaks_${GITLEAKS_VERSION}_checksums.txt"
  tmp="$(mktemp -d)"

  if ! curl -fsSL "$base/$tarball" -o "$tmp/$tarball" \
     || ! curl -fsSL "$base/$sumfile" -o "$tmp/$sumfile"; then
    echo "    Download von gitleaks v${GITLEAKS_VERSION} fehlgeschlagen" >&2
    rm -rf "$tmp"
    return 1
  fi

  if ! (cd "$tmp" && awk -v f="$tarball" '$2 == f' "$sumfile" | sha256sum -c - >/dev/null); then
    echo "    sha256-Checksum passt nicht fuer $tarball" >&2
    rm -rf "$tmp"
    return 1
  fi

  mkdir -p "$LOCAL_BIN"
  if ! tar -xzf "$tmp/$tarball" -C "$LOCAL_BIN" gitleaks; then
    rm -rf "$tmp"
    return 1
  fi
  chmod +x "$LOCAL_BIN/gitleaks"
  rm -rf "$tmp"
  echo "    installiert: $LOCAL_BIN/gitleaks (v${GITLEAKS_VERSION}, sha256-geprueft)"
}

check_gitleaks() {
  local bin
  if ! bin="$(gitleaks_bin)"; then
    echo "  gitleaks nicht gefunden — Auto-Install nach .bin/ ..."
    install_gitleaks || return 1
    bin="$LOCAL_BIN/gitleaks"
  fi
  if git diff --cached --quiet; then
    echo "  keine gestageten Aenderungen — Scan uebersprungen"
    return 0
  fi
  # --staged: nur das gestagete Diff wird gescannt, --redact: Secrets werden
  # in der Ausgabe nicht im Klartext ausgegeben, --verbose: Fundstelle (Rule,
  # Datei, Zeile) wird angezeigt.
  "$bin" protect --staged --redact --no-banner --verbose
}

# ---------------------------------------------------------------------------
# commit_msg — erste Zeile der Commit-Message gegen COMMIT_MSG_PATTERN pruefen
# ---------------------------------------------------------------------------

check_commit_msg() {
  if [[ -z "$MSG_FILE" || ! -f "$MSG_FILE" ]]; then
    echo "  kein Commit-Message-File uebergeben (Aufruf: pre-commit.sh commit-msg <file>)" >&2
    return 1
  fi
  local first
  first="$(head -n1 "$MSG_FILE" | tr -d '\r')"
  # Merge-, fixup!- und squash!-Commits (z.B. rebase --autosquash) ausnehmen
  case "$first" in
    "Merge "*|"fixup! "*|"squash! "*)
      echo "  ausgenommen: $first"
      return 0
      ;;
  esac
  if [[ -z "${first//[[:space:]]/}" ]]; then
    echo "  leere Commit-Message" >&2
    return 1
  fi
  if [[ "$first" =~ $COMMIT_MSG_PATTERN ]]; then
    return 0
  fi
  {
    echo "  Commit-Message verstosst gegen den Style:"
    echo "    '$first'"
    echo "  erwartet: '<Topic>: <beschreibung>', z.B. 'Fix: kyverno admission in system namespaces'"
  } >&2
  return 1
}

# ---------------------------------------------------------------------------
# typography — Text-Inhalte duerfen weder Semikola noch Nicht-ASCII-Zeichen
# enthalten (ausser Buchstaben mit Diakritika und Paragraph-Zeichen).
# Scannt die gestageten Versionen von site/content/, site/data/,
# site/config/ und den READMEs, Code-Fences in Markdown (``` / ~~~) werden
# ausgelassen, weil dort z.B. Shell-Semikola legitim sind.
# Code-Dateien der Site (site/assets, site/layouts, site/static, site/tools,
# site/Dockerfile) duerfen samt Kommentaren nur ASCII plus Diakritika
# enthalten (CODE_TYPO_PATTERN,
# ohne Semikolon-Verbot, da Semikola dort Code sind).
# ---------------------------------------------------------------------------

check_typography() {
  local f out grc hits=0
  if git diff --cached --quiet; then
    echo "  keine gestageten Aenderungen, Scan uebersprungen"
    return 0
  fi
  # Prosa-Dateien: Semikolon und Nicht-ASCII verboten (Code-Fences in .md ausgenommen)
  # Code-Dateien der Site: nur ASCII plus Diakritika, auch in Kommentaren,
  # Semikola erlaubt (die sind dort Code, keine Prosa)
  local prose_re='^(README\.md|site/README\.md|site/content/.*\.md|site/data/.*\.yaml|site/config/.*\.yaml)$'
  local code_re='^site/(assets|layouts|static|tools)/.*\.(js|css|html|svg|py|txt|md)$|^site/Dockerfile$'
  # Ein git-diff-Aufruf, NUL-getrennt via Prozess-Substitution: Dateinamen
  # mit Sonderzeichen duerfen nicht durch Wort-Splitting/Quoting verloren
  # gehen. Pro Datei: grep rc 0 = Treffer, 1 = sauber, >=2 = Fehler (z.B. kein
  # PCRE-Support) -> fail closed, nie still durchwinken. pipefail in der
  # Subshell, damit der grep-RC nicht vom letzten Pipeline-Glied ueberdeckt
  # wird. Dateiname als Prefix via ENVIRON, nicht via sed (bricht bei | im
  # Namen).
  while IFS= read -r -d '' f; do
    local pat="$TYPO_PATTERN"
    if [[ "$f" =~ $code_re ]]; then
      pat="$CODE_TYPO_PATTERN"
    elif ! [[ "$f" =~ $prose_re ]]; then
      continue
    fi
    if [[ "$f" == *.md ]]; then
      out="$(set -o pipefail; git show ":$f" | LC_ALL=C.UTF-8 awk '
               /^[[:space:]]*(```|~~~)/ { fence = !fence; next }
               !fence
             ' | LC_ALL=C.UTF-8 grep -nP -I "$pat")"
    else
      out="$(set -o pipefail; git show ":$f" | LC_ALL=C.UTF-8 grep -nP -I "$pat")"
    fi
    grc=$?
    if ((grc >= 2)); then
      echo "  $f: grep-Fehler (rc $grc) - Check fail-closed, bitte grep -P Support pruefen" >&2
      hits=1
    elif [[ -n "$out" ]]; then
      printf '%s\n' "$out" | F="$f" awk '{ print ENVIRON["F"] ":" $0 }'
      hits=1
    fi
  done < <(git diff --cached --name-only --diff-filter=ACM -z)
  if ((hits)); then
    {
      echo "  verboten: Semikolon in Prosa bzw. Nicht-ASCII in Text und Site-Code (inkl. Kommentare)."
      echo "  erlaubt: ASCII, Buchstaben mit Diakritika (ae/oe/ue/ss/...) und das Paragraph-Zeichen"
    } >&2
    return 1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# ruff — Lint + Format der Python-Apps (apps/* mit eigener ruff.toml).
# Gleiches venv-Schema wie dev/run-tests.sh: .bin/venv-<app>/ wird bei Bedarf
# angelegt und mit requirements-dev.txt befuellt (gitignored via .bin/).
# Prueft ruff check UND ruff format --check auf dem ganzen App-Verzeichnis
# (wie check_helm alle Charts lintet, nicht nur die gestageten). Weich
# uebersprungen wird, wenn python3 fehlt oder das venv-Bootstrap nicht klappt
# (z.B. kein ensurepip/offline) — existiert das venv schon und schlaegt ruff
# fehl, ist das dagegen ein harter Fehler.
# ---------------------------------------------------------------------------

check_ruff() {
  if ! command -v python3 >/dev/null 2>&1; then
    echo "  python3 nicht installiert, Check uebersprungen"
    return 0
  fi
  local app dir venv failed=0
  for app in "$REPO_ROOT"/apps/*/; do
    app="$(basename "$app")"
    dir="$REPO_ROOT/apps/$app"
    [[ -f "$dir/ruff.toml" ]] || continue
    venv="$LOCAL_BIN/venv-$app"
    if [[ ! -x "$venv/bin/ruff" ]]; then
      echo "  lege venv an: $venv"
      if ! python3 -m venv "$venv" || ! "$venv/bin/pip" install -q -r "$dir/requirements-dev.txt"; then
        echo "  venv-Bootstrap fehlgeschlagen (kein ensurepip oder offline), Check uebersprungen"
        continue
      fi
    fi
    if ! (cd "$dir" && "$venv/bin/ruff" check . && "$venv/bin/ruff" format --check .); then
      echo "  ruff fehlgeschlagen in apps/$app (check oder format --check)"
      echo "  beheben mit: (cd apps/$app && $venv/bin/ruff check --fix . && $venv/bin/ruff format .)"
      failed=1
    fi
  done
  return "$failed"
}

# ---------------------------------------------------------------------------
# helm — lint + template aller lokalen Charts (prod-Defaults UND dev-values,
# falls vorhanden). Faengt Template-Fehler ab, ohne einen Cluster zu brauchen.
# Ohne installiertes helm wird der Check uebersprungen.
# ---------------------------------------------------------------------------

check_helm() {
  if ! command -v helm >/dev/null 2>&1; then
    echo "  helm nicht installiert, Check uebersprungen"
    return 0
  fi
  local c failed=0
  for c in "$REPO_ROOT"/charts/*/; do
    c="$(basename "$c")"
    [[ -f "$REPO_ROOT/charts/$c/Chart.yaml" ]] || continue
    if ! helm lint "$REPO_ROOT/charts/$c" >/dev/null 2>&1; then
      echo "  helm lint charts/$c fehlgeschlagen"
      failed=1
    fi
    if ! helm template "$c" "$REPO_ROOT/charts/$c" -n website >/dev/null 2>&1; then
      echo "  helm template charts/$c (prod-Defaults) fehlgeschlagen"
      failed=1
    fi
    if [[ -f "$REPO_ROOT/dev/values/$c.yaml" ]]; then
      if ! helm template "$c" "$REPO_ROOT/charts/$c" -n website \
           -f "$REPO_ROOT/dev/values/$c.yaml" >/dev/null 2>&1; then
        echo "  helm template charts/$c (dev-values) fehlgeschlagen"
        failed=1
      fi
    fi
  done
  return "$failed"
}

# ---------------------------------------------------------------------------
# local-only — Pfade, die ausschliesslich lokal bleiben und nie im Repo
# landen duerfen. Die Pattern stehen in .gitignore bzw. .git/info/exclude und
# werden hier nicht namentlich wiederholt (die Datei selbst ist oeffentlich).
# Ein versehentliches `git add -f` wird hier abgefangen: check-ignore matcht
# die Patterns rein, nur NEUE Dateien (diff-filter=A) werden geprueft, damit
# bereits getrackte Dateien von Ignore-Regeln nicht faelschlich blockiert
# werden.
# ---------------------------------------------------------------------------

check_local_only() {
  local f leaked=0
  if git diff --cached --quiet; then
    echo "  keine gestageten Aenderungen, Check uebersprungen"
    return 0
  fi
  # --no-index: sonst ignoriert check-ignore frisch gestagete (add -f) Dateien,
  # weil sie im Index stehen und Ignore-Regeln fuer getrackte Pfade nicht greifen.
  # NUL-getrennt lesen, weil Kommandoersetzung $(...) NUL-Bytes verwirft.
  while IFS= read -r -d '' f; do
    echo "  ignorierter Pfad (local-only/Secret/Artefakt), darf nicht committet werden: $f" >&2
    leaked=1
  done < <(git diff --cached --name-only --diff-filter=A -z \
             | git check-ignore -z --no-index --stdin || true)
  return "$leaked"
}

# ---------------------------------------------------------------------------
# no_remote_ips — IP-Adressen in gestageten Dateien duerfen nicht auf einen
# fremden Host zeigen. Erlaubt sind nur effektiv lokale bzw. wilde Werte:
# 127.0.0.0/8 und ::1 (Loopback) sowie 0.0.0.0/0, 0.0.0.0 und :: (Bind-all /
# Wildcard, kein Remote-Endpunkt). Alles andere wird geblockt, damit keine
# Cluster- oder Infrastruktur-IP ins oeffentliche Repo geraet.
# ---------------------------------------------------------------------------

check_no_remote_ips() {
  local files f out bad=0
  if git diff --cached --quiet; then
    echo "  keine gestageten Aenderungen, Scan uebersprungen"
    return 0
  fi
  files="$(git diff --cached --name-only --diff-filter=ACM || true)"
  if [[ -z "$files" ]]; then
    echo "  keine gestageten Dateien"
    return 0
  fi
  while IFS= read -r f; do
    # -I ueberspringt Binaerdateien, git show :$f liest die gestagete Version
    out="$(git show ":$f" 2>/dev/null | grep -InEo -e "$IPV4_RE" -e "$IPV6_RE" | LC_ALL=C awk -v f="$f" '
      {
      if (!match($0, /^[0-9]+:/)) next
      line = substr($0, 1, RLENGTH - 1)
      tok = substr($0, RLENGTH + 1)
      ip = tok
      sub(/\/.*$/, "", ip)
      ok = 0
      if (index(tok, "::") > 0) {
        if (ip == "::1" || ip == "::") ok = 1
      } else {
        n = split(ip, o, ".")
        valid = (n == 4)
        for (i = 1; i <= 4; i++) if (o[i] !~ /^[0-9]+$/ || o[i] + 0 > 255) valid = 0
        if (valid && (o[1] == 127 || ip == "0.0.0.0")) ok = 1
      }
      if (!ok) { printf "%s:%s: %s\n", f, line, tok; bad = 1 }
      }
      END { exit bad }
    ')"
    if [[ -n "$out" ]]; then
      echo "$out"
      bad=1
    fi
  done <<< "$files"
  if ((bad)); then
    {
      echo "  verboten: IP-Adressen ausser Loopback (127.0.0.0/8, ::1) und Wildcard (0.0.0.0/0, ::)"
      echo "  Grund: keine Cluster- oder Infrastruktur-IP darf ins oeffentliche Repo"
    } >&2
    return 1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# docker_digests — gepinnte Image-Digests (@sha256:...) muessen exakt 64
# Hex-Zeichen haben, sonst schlaegt buildx mit "invalid checksum digest
# length" fehl. Scannt alle gestageten Textdateien (Lockfiles mit
# --hash=sha256:... haben ebenfalls 64 Zeichen und bestehen den Check).
# ---------------------------------------------------------------------------

check_docker_digests() {
  local files f out bad=0
  if git diff --cached --quiet; then
    echo "  keine gestageten Aenderungen, Scan uebersprungen"
    return 0
  fi
  files="$(git diff --cached --name-only --diff-filter=ACM || true)"
  if [[ -z "$files" ]]; then
    echo "  keine gestageten Dateien"
    return 0
  fi
  while IFS= read -r f; do
    out="$(git show ":$f" 2>/dev/null | grep -InEo "$DIGEST_RE" | LC_ALL=C awk -v f="$f" '
      {
      if (!match($0, /^[0-9]+:/)) next
      line = substr($0, 1, RLENGTH - 1)
      tok = substr($0, RLENGTH + 1)
      h = tok
      sub(/^sha256:/, "", h)
      if (length(h) != 64) { printf "%s:%s: %s\n", f, line, tok; bad = 1 }
      }
      END { exit bad }
    ')"
    if [[ -n "$out" ]]; then
      echo "$out"
      bad=1
    fi
  done <<< "$files"
  if ((bad)); then
    echo "  verboten: sha256-Digest ohne exakt 64 Hex-Zeichen (buildx bricht sonst mit invalid checksum digest length ab)" >&2
    return 1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# file_headers — jede gestagete handgeschriebene Datei beginnt mit einem
# Kommentar-Kopf aus Dateiname und Zweck, mit dem richtigen Zeichen pro
# Dateityp. Ausgenommen sind Fremdcode,
# Lockfiles, generierte Dateien und strikt valides JSON (SKIP_PATTERNS unten).
# Ausserdem duerfen gestagete Dateien keine Stub-Marker enthalten (TODO, FIXME
# oder HACK mit Doppelpunkt, damit die Regel sich nicht selbst matcht).
# ---------------------------------------------------------------------------

check_file_headers() {
  local files f expect head ok bad=0 todos
  if git diff --cached --quiet; then
    echo "  keine gestageten Aenderungen, Check uebersprungen"
    return 0
  fi
  files="$(git diff --cached --name-only --diff-filter=ACMR || true)"
  if [[ -z "$files" ]]; then
    echo "  keine gestageten Dateien"
    return 0
  fi
  while IFS= read -r f; do
    case "$f" in
      # Fremdcode, Lockfiles, generierte/valide-JSON-Dateien sind ausgenommen
      node_modules/*|site/public/*|.bin/*|\
      site/config/_default/*|\
      charts/*/Chart.yaml|charts/*/values.yaml|charts/*/.helmignore|charts/*/templates/_helpers.tpl|\
      flux/cluster/infomaniak/gotk-components.yaml|\
      site/content/*|LICENSE*|site/LICENSE.md|\
      *pnpm-lock.yaml|*package-lock.json|*go.sum|*requirements*.txt|*.json)
        continue ;;
    esac
    case "$f" in
      *.py)            expect="py" ;;
      *.sh|*.bash)     expect="hash-after-shebang" ;;
      *.yaml|*.yml|*.toml|*.npmrc|*.dockerignore|Dockerfile*|.gitignore) expect="hash" ;;
      *robots.txt)     expect="hash" ;;
      *.js|*.ts|*.go|go.mod) expect="slash" ;;
      *.html)          expect="html" ;;
      *.tpl|*.txt|*.md.md) expect="go" ;;
      *.md)            expect="hash" ;;
      *)               continue ;;  # unbekannte Typen nicht raten
    esac
    head="$(git show ":$f" 2>/dev/null | head -n 4)"
    ok=0
    case "$expect" in
      hash)
        head -n1 <<<"$head" | grep -q '^#' && ok=1 ;;
      hash-after-shebang)
        if head -n1 <<<"$head" | grep -q '^#!'; then
          tail -n +2 <<<"$head" | grep -q '^#' && ok=1
        else
          head -n1 <<<"$head" | grep -q '^#' && ok=1
        fi ;;
      py)
        if head -n1 <<<"$head" | grep -q '^#!'; then
          tail -n +2 <<<"$head" | grep -qE '^(#|""")' && ok=1
        else
          head -n1 <<<"$head" | grep -qE '^(#|""")' && ok=1
        fi ;;
      slash) head -n1 <<<"$head" | grep -qE '^(//|/\*)' && ok=1 ;;
      html)  grep -qE '^(<!--|\{\{)' <<<"$head" && ok=1 ;;  # Hugo-Templates tragen {{/* */}}, reines HTML <!-- -->
      go)    head -n1 <<<"$head" | grep -q '^{{' && ok=1 ;;
    esac
    if ((! ok)); then
      echo "  $f: Datei-Kopf fehlt (erwartet $expect-Kommentar in den ersten Zeilen)"
      bad=1
    fi
    todos="$(git show ":$f" 2>/dev/null | grep -nE '\b(TODO|FIXME|HACK):' | head -n 3 || true)"
    if [[ -n "$todos" ]]; then
      printf '%s\n' "$todos" | awk -v f="$f" '{print f ":" $0}'
      bad=1
    fi
  done <<< "$files"
  if ((bad)); then
    {
      echo "  verboten: Datei ohne Kopf-Kommentar bzw. Stub-Marker (TODO, FIXME, HACK mit Doppelpunkt)"
      echo "  Fremdcode/Lockfiles/JSON sind ausgenommen (siehe check_file_headers in pre-commit.sh)"
    } >&2
    return 1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# comment_semicolons — Kommentarzeilen duerfen kein Semikolon enthalten
# ---------------------------------------------------------------------------
check_comment_semicolons() {
  local files f out bad=0
  if git diff --cached --quiet; then
    echo "  keine gestageten Aenderungen, Check uebersprungen"
    return 0
  fi
  files="$(git diff --cached --name-only --diff-filter=ACMR || true)"
  if [[ -z "$files" ]]; then
    echo "  keine gestageten Dateien"
    return 0
  fi
  while IFS= read -r f; do
    case "$f" in
      *.json|*.lock|*.sum|node_modules/*|site/public/*|.bin/*|flux/cluster/infomaniak/gotk-components.yaml)
        continue ;;
      *.sh|*.bash|*.py|*.tf|*.yml|*.yaml|*.toml|*.hcl|*.js|*.ts|Dockerfile*|.gitignore|.dockerignore|.npmrc)
        out="$(set -o pipefail; git show ":$f" 2>/dev/null | LC_ALL=C.UTF-8 grep -nP -I '^[[:space:]]*(#|//).*(?<!&[A-Za-z0-9#]{1,10});' || true)" ;;
      *)
        continue ;;
    esac
    if [[ -n "$out" ]]; then
      printf '%s\n' "$out" | awk -v f="$f" '{print f ":" $0}'
      bad=1
    fi
  done <<< "$files"
  if ((bad)); then
    echo "  verboten: Semikolon in Kommentarzeile (harte Regel, HTML-Entities wie &amp; ausgenommen)" >&2
    return 1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Check-Registry — hier landen kuenftig weitere Checks
# ---------------------------------------------------------------------------

CHECKS=(
  check_gitleaks
  check_local_only
  check_no_remote_ips
  check_docker_digests
  check_file_headers
  check_typography
  check_comment_semicolons
  check_ruff
  check_helm
)

# Der pre-commit-Hook sieht die Commit-Message nicht — die prueft der
# commit-msg-Hook in seinem eigenen Modus.
if [[ "$MODE" == "commit-msg" ]]; then
  CHECKS=(check_commit_msg)
fi

# ---------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------

is_skipped() {
  case ",${SKIP:-}," in *",$1,"*) return 0 ;; esac
  return 1
}

if [[ "$MODE" == "commit-msg" ]]; then
  echo "commit-msg: pruefe Commit-Message ($MSG_FILE)"
else
  echo "pre-commit: Checks laufen in $REPO_ROOT"
fi
for check in "${CHECKS[@]}"; do
  name="${check#check_}"
  if is_skipped "$name"; then
    echo "==> $name: uebersprungen (SKIP=${SKIP:-})"
    continue
  fi
  echo "==> $name"
  if "$check"; then
    echo "    ok"
  else
    echo "    FEHLGESCHLAGEN"
    FAILED_CHECKS+=("$name")
  fi
done

if ((${#FAILED_CHECKS[@]} > 0)); then
  echo
  echo "$MODE: ${#FAILED_CHECKS[@]} Check(s) fehlgeschlagen: ${FAILED_CHECKS[*]} — Commit abgebrochen."
  exit 1
fi
echo "$MODE: alle Checks bestanden."
