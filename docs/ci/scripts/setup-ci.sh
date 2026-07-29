#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
#  setup-ci.sh — bootstrap do pipeline release-please + Vercel em um projeto.
#
#  Idempotente: rodar duas vezes não quebra nada e não duplica recursos.
#  Rode de dentro da raiz do projeto alvo (ou passe --target).
#
#  Uso:
#    setup-ci.sh --production-url https://loja.acme.com \
#                --reviewers team:acme-devs \
#                [--central-ref v1] [--node-version 24] \
#                [--target .] [--with-token] [--dry-run] [--force]
#
#  O que ele NÃO faz (imprime como pendência manual no final):
#    - criar o custom environment `dev` na Vercel (só existe na UI);
#    - gravar o VERCEL_TOKEN, a menos que --with-token seja passado;
#    - commitar ou dar push.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

# ── configuração ─────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATES_DIR="${TEMPLATES_DIR:-$SCRIPT_DIR/../templates}"

TARGET_DIR="."
PRODUCTION_URL=""
REVIEWERS=""
CENTRAL_REF="v1"
CENTRAL_REPO="acme/ci-workflows"
NODE_VERSION="24"
RULESET_NAME="main-protected"
DRY_RUN=0
FORCE=0
WITH_TOKEN=0

# ── saída ────────────────────────────────────────────────────────────────────
if [[ -t 1 ]]; then
  C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'
  C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'; C_BLUE=$'\033[34m'
else
  C_RESET=""; C_BOLD=""; C_DIM=""; C_RED=""; C_GREEN=""; C_YELLOW=""; C_BLUE=""
fi

MANUAL_STEPS=()

step()  { printf '\n%s▶ %s%s\n' "$C_BOLD$C_BLUE" "$*" "$C_RESET"; }
ok()    { printf '  %s✓%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
skip()  { printf '  %s·%s %s\n' "$C_DIM" "$C_RESET" "$*"; }
warn()  { printf '  %s!%s %s\n' "$C_YELLOW" "$C_RESET" "$*"; }
die()   { printf '\n%s✗ %s%s\n' "$C_RED" "$*" "$C_RESET" >&2; exit 1; }
manual(){ MANUAL_STEPS+=("$1"); }

# Executa uma mutação, respeitando --dry-run. Descarta o stdout do comando
# internamente: se o call site fizesse `run ... >/dev/null`, o redirecionamento
# valeria para a função inteira e engoliria a própria linha [dry-run].
run() {
  if (( DRY_RUN )); then
    printf '  %s[dry-run]%s %s\n' "$C_DIM" "$C_RESET" "$*"
    return 0
  fi
  "$@" >/dev/null
}

usage() {
  # Imprime o cabeçalho de comentários, parando na primeira linha de código.
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "${BASH_SOURCE[0]}"
  exit "${1:-0}"
}

# ── argumentos ───────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)          TARGET_DIR="${2:?--target exige um caminho}"; shift 2 ;;
    --production-url)  PRODUCTION_URL="${2:?--production-url exige uma URL}"; shift 2 ;;
    --reviewers)       REVIEWERS="${2:?--reviewers exige team:slug ou user:login}"; shift 2 ;;
    --central-ref)     CENTRAL_REF="${2:?--central-ref exige um ref}"; shift 2 ;;
    --central-repo)    CENTRAL_REPO="${2:?--central-repo exige owner/repo}"; shift 2 ;;
    --node-version)    NODE_VERSION="${2:?--node-version exige uma versão}"; shift 2 ;;
    --templates)       TEMPLATES_DIR="${2:?--templates exige um caminho}"; shift 2 ;;
    --with-token)      WITH_TOKEN=1; shift ;;
    --dry-run)         DRY_RUN=1; shift ;;
    --force)           FORCE=1; shift ;;
    -h|--help)         usage 0 ;;
    *)                 printf '%sargumento desconhecido: %s%s\n\n' "$C_RED" "$1" "$C_RESET" >&2; usage 1 ;;
  esac
done

[[ -n "$PRODUCTION_URL" ]] || die "--production-url é obrigatório (ex.: https://loja.acme.com)"
[[ -n "$REVIEWERS" ]]      || die "--reviewers é obrigatório (ex.: team:acme-devs ou user:alice,user:bob)"

# ═════════════════════════════════════════════════════════════════════════════
# 1. Pré-flight
# ═════════════════════════════════════════════════════════════════════════════
step "Pré-flight"

for bin in git gh jq; do
  command -v "$bin" >/dev/null 2>&1 || die "'$bin' não encontrado no PATH."
done
ok "git, gh e jq presentes"

command -v vercel >/dev/null 2>&1 \
  && VERCEL=(vercel) \
  || VERCEL=(npx --yes vercel@54)

gh auth status >/dev/null 2>&1 || die "gh não autenticado. Rode: gh auth login"
ok "gh autenticado como $(gh api user -q .login)"

"${VERCEL[@]}" whoami >/dev/null 2>&1 \
  || die "Vercel CLI não autenticada. Rode: vercel login"
ok "Vercel CLI autenticada como $("${VERCEL[@]}" whoami 2>/dev/null | tail -1)"

cd -- "$TARGET_DIR" || die "não consegui entrar em '$TARGET_DIR'"
PROJECT_ROOT="$PWD"

git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || die "'$PROJECT_ROOT' não é um repositório git."

if [[ -n "$(git status --porcelain)" ]]; then
  die "working tree suja em '$PROJECT_ROOT'. Commite ou stashe antes de rodar."
fi
ok "working tree limpa"

[[ -d "$TEMPLATES_DIR" ]] \
  || die "templates não encontrados em '$TEMPLATES_DIR'. Use --templates <dir>."
TEMPLATES_DIR="$(cd -- "$TEMPLATES_DIR" && pwd)"
ok "templates em $TEMPLATES_DIR"

REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner)"
OWNER="${REPO%%/*}"
ok "repo GitHub: $REPO"

if (( DRY_RUN )); then
  warn "modo --dry-run: nada será criado ou alterado"
fi

# ═════════════════════════════════════════════════════════════════════════════
# 2. Identificadores da Vercel
# ═════════════════════════════════════════════════════════════════════════════
step "Identificadores da Vercel"

if [[ ! -f .vercel/project.json ]]; then
  die "'.vercel/project.json' ausente. Rode 'vercel link' neste diretório primeiro."
fi

VERCEL_PROJECT_ID="$(jq -r '.projectId // empty' .vercel/project.json)"
VERCEL_ORG_ID="$(jq -r '.orgId // empty' .vercel/project.json)"

[[ -n "$VERCEL_PROJECT_ID" && -n "$VERCEL_ORG_ID" ]] \
  || die "não consegui ler projectId/orgId de .vercel/project.json"

ok "VERCEL_PROJECT_ID=$VERCEL_PROJECT_ID"
ok "VERCEL_ORG_ID=$VERCEL_ORG_ID"

# ═════════════════════════════════════════════════════════════════════════════
# 3. Reviewers → IDs numéricos
# ═════════════════════════════════════════════════════════════════════════════
step "Resolvendo reviewers"

REVIEWERS_JSON="[]"
IFS=',' read -r -a reviewer_list <<< "$REVIEWERS"
for entry in "${reviewer_list[@]}"; do
  kind="${entry%%:*}"
  name="${entry#*:}"
  case "$kind" in
    team)
      id="$(gh api "orgs/$OWNER/teams/$name" -q .id 2>/dev/null)" \
        || die "team '$name' não encontrado na org '$OWNER'."
      REVIEWERS_JSON="$(jq -c --argjson id "$id" '. + [{type:"Team", id:$id}]' <<< "$REVIEWERS_JSON")"
      ok "team $name → $id"
      ;;
    user)
      id="$(gh api "users/$name" -q .id 2>/dev/null)" \
        || die "usuário '$name' não encontrado."
      REVIEWERS_JSON="$(jq -c --argjson id "$id" '. + [{type:"User", id:$id}]' <<< "$REVIEWERS_JSON")"
      ok "user $name → $id"
      ;;
    *)
      die "reviewer '$entry' inválido: use team:<slug> ou user:<login>."
      ;;
  esac
done

# ═════════════════════════════════════════════════════════════════════════════
# 4. Environments do GitHub
# ═════════════════════════════════════════════════════════════════════════════
step "Environments do GitHub"

# `dev`: sem proteção nenhuma — o deploy é automático.
# PUT em /environments/<nome> é idempotente: cria ou atualiza.
if run gh api -X PUT "repos/$REPO/environments/dev" \
      --input - <<< '{"deployment_branch_policy":null}'; then
  (( DRY_RUN )) || ok "environment 'dev' criado/atualizado (sem proteção)"
else
  die "falha ao criar o environment 'dev'. Repositório privado sem GitHub Team/Pro não suporta environments."
fi

# `Production`: com P maiúsculo — é o nome que a integração da Vercel usa.
# prevent_self_review exige que a aprovação venha de uma segunda pessoa.
PROD_PAYLOAD="$(jq -n --argjson reviewers "$REVIEWERS_JSON" '{
  wait_timer: 0,
  prevent_self_review: true,
  reviewers: $reviewers,
  deployment_branch_policy: null
}')"

if (( DRY_RUN )); then
  printf '  %s[dry-run]%s payload de Production: %s\n' "$C_DIM" "$C_RESET" "$(jq -c . <<< "$PROD_PAYLOAD")"
fi

if run gh api -X PUT "repos/$REPO/environments/Production" \
      --input - <<< "$PROD_PAYLOAD"; then
  (( DRY_RUN )) || ok "environment 'Production' criado/atualizado (required reviewers, prevent_self_review)"
else
  die "falha ao criar o environment 'Production'."
fi

# Detecta o irmão minúsculo criado por engano em algum momento.
if gh api "repos/$REPO/environments" -q '.environments[].name' 2>/dev/null \
   | grep -qx 'production'; then
  warn "existe também um environment 'production' (minúsculo) — provavelmente lixo"
  manual "Conferir e remover o environment 'production' minúsculo: gh api -X DELETE repos/$REPO/environments/production"
fi

# ═════════════════════════════════════════════════════════════════════════════
# 5. VERCEL_TOKEN (opcional, nunca por argumento)
# ═════════════════════════════════════════════════════════════════════════════
step "Secret VERCEL_TOKEN"

if (( WITH_TOKEN )); then
  if [[ -t 0 ]]; then
    printf '  Cole o VERCEL_TOKEN (não será ecoado): '
    read -rs VERCEL_TOKEN
    printf '\n'
  else
    read -r VERCEL_TOKEN
  fi
  [[ -n "${VERCEL_TOKEN:-}" ]] || die "token vazio."

  for env_name in dev Production; do
    if (( DRY_RUN )); then
      printf '  %s[dry-run]%s gh secret set VERCEL_TOKEN --env %s (valor via stdin)\n' \
        "$C_DIM" "$C_RESET" "$env_name"
    else
      # O valor vai por stdin: nunca aparece em `ps`, no histórico ou em log.
      printf '%s' "$VERCEL_TOKEN" \
        | gh secret set VERCEL_TOKEN --env "$env_name" --repo "$REPO" >/dev/null
      ok "VERCEL_TOKEN gravado no environment '$env_name'"
    fi
  done
  unset VERCEL_TOKEN
else
  skip "não gravado (rode com --with-token, ou use a UI do GitHub)"
  manual "Gravar o secret VERCEL_TOKEN nos environments 'dev' e 'Production' (Settings → Environments → <env> → Add secret). Nunca use 'gh secret set --body <token>': o valor fica no histórico do shell."
fi

# ═════════════════════════════════════════════════════════════════════════════
# 6. Permissões de Actions
# ═════════════════════════════════════════════════════════════════════════════
step "Permissões de Actions"

# can_approve_pull_request_reviews = "Allow GitHub Actions to create and approve
# pull requests". Sem isso o release-please não consegue abrir o Release PR.
# default_workflow_permissions pode ficar em `read`: o job `release` do workflow
# central declara os writes que precisa no nível do job.
if run gh api -X PUT "repos/$REPO/actions/permissions/workflow" \
      -f default_workflow_permissions=read \
      -F can_approve_pull_request_reviews=true; then
  (( DRY_RUN )) || ok "Actions pode criar PRs; default_workflow_permissions=read"
else
  warn "falha ao ajustar as permissões de Actions"
  manual "Settings → Actions → General → marcar 'Allow GitHub Actions to create and approve pull requests'."
fi

# ═════════════════════════════════════════════════════════════════════════════
# 7. Settings de merge do repositório
# ═════════════════════════════════════════════════════════════════════════════
step "Settings de merge do repositório"

# As settings do repo e o ruleset são gates DIFERENTES: as settings dizem quais
# botões existem na tela de merge, o ruleset diz o que é aceito. Os dois
# precisam concordar em rebase-only.
#
# A ordem importa: habilitar o rebase ANTES de o ruleset restringir a
# ["rebase"]. Invertendo, existe uma janela em que nenhum método de merge é
# permitido e todo PR do repositório fica travado.
if run gh api -X PATCH "repos/$REPO" \
      -F allow_rebase_merge=true \
      -F allow_squash_merge=false \
      -F allow_merge_commit=false; then
  (( DRY_RUN )) || ok "merge rebase-only (squash e merge commit desabilitados)"
else
  warn "falha ao ajustar as settings de merge"
  manual "Settings → General → Pull Requests: deixar apenas 'Allow rebase merging' marcado. Merge commit duplica cada mudança no CHANGELOG (armadilhas.md #17)."
fi

# ═════════════════════════════════════════════════════════════════════════════
# 8. Ruleset da main
# ═════════════════════════════════════════════════════════════════════════════
step "Ruleset da main"

existing_ruleset="$(gh api "repos/$REPO/rulesets" -q ".[] | select(.name==\"$RULESET_NAME\") | .id" 2>/dev/null || true)"

if [[ -n "$existing_ruleset" ]]; then
  skip "ruleset '$RULESET_NAME' já existe (id $existing_ruleset) — não será alterado"

  # Não mutar um ruleset pré-existente é deliberado. Mas pular sem OLHAR o
  # conteúdo esconde o caso perigoso: um 'main-protected' legado com ["squash"]
  # ou ["merge"] passaria batido, e merge commit duplica entradas do CHANGELOG
  # (armadilhas.md #17). Então lê e avisa.
  existing_methods="$(gh api "repos/$REPO/rulesets/$existing_ruleset" \
    -q '[.rules[] | select(.type=="pull_request") | .parameters.allowed_merge_methods // empty] | first | @json' \
    2>/dev/null || true)"

  if [[ -z "$existing_methods" || "$existing_methods" == "null" ]]; then
    warn "não consegui ler allowed_merge_methods do ruleset '$RULESET_NAME'"
    manual "Conferir à mão o allowed_merge_methods do ruleset '$RULESET_NAME': gh api repos/$REPO/rulesets/$existing_ruleset --jq '.rules[] | select(.type==\"pull_request\") | .parameters.allowed_merge_methods'"
  elif [[ "$existing_methods" == '["rebase"]' ]]; then
    ok "allowed_merge_methods do ruleset existente = [\"rebase\"]"
  else
    warn "ruleset '$RULESET_NAME' tem allowed_merge_methods = $existing_methods (esperado: [\"rebase\"])"
    manual "Ajustar o ruleset '$RULESET_NAME' para allowed_merge_methods: [\"rebase\"] (id $existing_ruleset). Com 'merge' habilitado o CHANGELOG ganha entradas duplicadas (armadilhas.md #17); com 'squash' o dev passa a ter duas regras conflitantes (tutorial-devs.md §3)."
  fi
else
  # required_approving_review_count: 0 — o PR é obrigatório, a aprovação não.
  # O gate de verdade é o required reviewer do environment Production.
  # Nenhum status check obrigatório ('Lint & Build' nem 'Conventional Commits'):
  # PRs abertos pelo GITHUB_TOKEN não disparam workflows, então o Release PR
  # nunca receberia os checks e ficaria immergeável. Ver armadilhas.md #9.
  # non_fast_forward continua: bloqueia force-push na main. Não conflita com o
  # "rebase and merge", que é operação server-side do GitHub.
  RULESET_PAYLOAD="$(jq -n --arg name "$RULESET_NAME" '{
    name: $name,
    target: "branch",
    enforcement: "active",
    bypass_actors: [],
    conditions: { ref_name: { include: ["~DEFAULT_BRANCH"], exclude: [] } },
    rules: [
      { type: "deletion" },
      { type: "non_fast_forward" },
      { type: "pull_request", parameters: {
          required_approving_review_count: 0,
          dismiss_stale_reviews_on_push: false,
          require_code_owner_review: false,
          require_last_push_approval: false,
          required_review_thread_resolution: false,
          allowed_merge_methods: ["rebase"]
      } }
    ]
  }')"
  if run gh api -X POST "repos/$REPO/rulesets" --input - <<< "$RULESET_PAYLOAD"; then
    (( DRY_RUN )) || ok "ruleset '$RULESET_NAME' criado (PR obrigatório, rebase-only, sem bypass)"
  else
    warn "falha ao criar o ruleset"
    manual "Criar manualmente o ruleset da main: PR obrigatório, bloquear deleção e force-push, sem bypass actors."
  fi
fi

# ═════════════════════════════════════════════════════════════════════════════
# 9. Custom environment `dev` na Vercel
# ═════════════════════════════════════════════════════════════════════════════
step "Custom environment 'dev' na Vercel"

# A CLI da Vercel escreve a tabela em stderr, não em stdout — daí o 2>&1.
# O padrão casa a linha da tabela ('  dev   main   Preview'), não a palavra
# solta: 'Development' e 'dev-portal' não devem contar como o target 'dev'.
if "${VERCEL[@]}" target ls 2>&1 | grep -qE '^[[:space:]]+dev[[:space:]]'; then
  ok "target 'dev' existe no projeto Vercel"
else
  warn "target 'dev' não encontrado"
  manual "Vercel → Project Settings → Environments → Create Environment: nome 'dev', Type 'Preview', Branch Tracking 'main'. Conferir com: vercel target ls"
fi

# ═════════════════════════════════════════════════════════════════════════════
# 10. Arquivos do repositório
# ═════════════════════════════════════════════════════════════════════════════
step "Arquivos do repositório"

write_file() {
  local dest="$1" content="$2"
  if [[ -f "$dest" ]] && (( ! FORCE )); then
    skip "$dest já existe (use --force para sobrescrever)"
    return 0
  fi
  if (( DRY_RUN )); then
    printf '  %s[dry-run]%s escreveria %s (%s linhas)\n' \
      "$C_DIM" "$C_RESET" "$dest" "$(wc -l <<< "$content" | tr -d ' ')"
    return 0
  fi
  mkdir -p -- "$(dirname -- "$dest")"
  printf '%s\n' "$content" > "$dest"
  ok "$dest escrito"
}

# .github/workflows/ci.yml — stub com os placeholders substituídos.
CI_YML="$(sed \
  -e "s|acme/ci-workflows/.github/workflows/vercel-release.yml@v1|$CENTRAL_REPO/.github/workflows/vercel-release.yml@$CENTRAL_REF|" \
  -e "s|prj_XXXXXXXXXXXX|$VERCEL_PROJECT_ID|" \
  -e "s|team_XXXXXXXXXXXX|$VERCEL_ORG_ID|" \
  -e "s|https://loja.acme.com|$PRODUCTION_URL|" \
  -e "s|^#  <PROJETO> —|#  $REPO —|" \
  "$TEMPLATES_DIR/projeto-ci.yml")"
write_file ".github/workflows/ci.yml" "$CI_YML"

write_file "vercel.json"                  "$(cat "$TEMPLATES_DIR/vercel.json")"
write_file "release-please-config.json"   "$(cat "$TEMPLATES_DIR/release-please-config.json")"

# O job `commits` do workflow central dá checkout no repo do CALLER, então este
# arquivo precisa existir aqui. O type-enum dele e o changelog-sections do
# release-please-config.json são duas listas que têm que ficar sincronizadas.
write_file "commitlint.config.mjs"        "$(cat "$TEMPLATES_DIR/commitlint.config.mjs")"

# O manifest tem que bater com package.json/version.
PKG_VERSION="$(jq -r '.version // "0.0.0"' package.json 2>/dev/null || echo "0.0.0")"
skip "package.json/version = $PKG_VERSION → é o valor que vai no manifest"
write_file ".release-please-manifest.json" "$(jq -n --arg v "$PKG_VERSION" '{".": $v}')"

# Se o manifest já existia e foi preservado, ele pode estar dessincronizado.
if [[ -f .release-please-manifest.json ]]; then
  MANIFEST_VERSION="$(jq -r '.["."] // empty' .release-please-manifest.json 2>/dev/null || true)"
  if [[ -n "$MANIFEST_VERSION" && "$MANIFEST_VERSION" != "$PKG_VERSION" ]]; then
    warn "manifest ($MANIFEST_VERSION) ≠ package.json ($PKG_VERSION)"
    manual "Sincronizar .release-please-manifest.json com package.json/version — divergência faz o release-please calcular a próxima versão errada."
  fi
fi

# packageManager: pnpm/action-setup lê daqui em vez de um input `version`.
PKG_MANAGER="$(jq -r '.packageManager // empty' package.json 2>/dev/null || true)"
if [[ -z "$PKG_MANAGER" ]]; then
  warn "package.json sem campo 'packageManager'"
  manual "Adicionar \"packageManager\": \"pnpm@<X.Y.Z>\" ao package.json — pnpm/action-setup falha sem ele. Rode: corepack use pnpm@latest"
elif [[ "$PKG_MANAGER" != pnpm@* ]]; then
  warn "packageManager = '$PKG_MANAGER' (o pipeline assume pnpm)"
  manual "O workflow central usa pnpm. Ajuste o packageManager ou adapte o workflow."
else
  ok "packageManager = $PKG_MANAGER"
fi

if [[ "$NODE_VERSION" != "24" ]]; then
  manual "node-version pedido: $NODE_VERSION. Adicione 'node-version: \"$NODE_VERSION\"' no bloco 'with:' de .github/workflows/ci.yml."
fi

# ═════════════════════════════════════════════════════════════════════════════
# 11. Pendências manuais
# ═════════════════════════════════════════════════════════════════════════════
manual "Conferir na Vercel: Production Branch = 'main' e 'Auto-assign Custom Production Domains' = ON. São as duas coisas que fazem o --prod ir realmente ao ar."
manual "Revisar o diff, commitar com 'chore: adiciona pipeline de CI' e abrir PR."
manual "Rodar a verificação de aceite: docs/ci/implementacao.md §6 (testes 0–8)."

printf '\n%s─── Pendências manuais ───%s\n' "$C_BOLD" "$C_RESET"
i=1
for m in "${MANUAL_STEPS[@]}"; do
  printf '  %s%2d.%s %s\n' "$C_YELLOW" "$i" "$C_RESET" "$m"
  i=$((i + 1))
done

printf '\n%s✓ setup-ci.sh concluído em %s%s\n' "$C_GREEN$C_BOLD" "$REPO" "$C_RESET"
