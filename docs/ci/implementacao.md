# DOC 1 — Implementação do pipeline em um projeto novo

Guia para quem **instala** o pipeline. Se você vai apenas desenvolver no projeto,
leia o [tutorial dos devs](./tutorial-devs.md) em vez deste.

Este documento é executável de cima a baixo. Todos os nomes de org, repositório,
team e domínio são **fictícios** — a tabela abaixo diz o que substituir.

| Papel | Valor no doc | Substitua por |
|---|---|---|
| Org GitHub | `acme` | sua org |
| Repo central | `acme/ci-workflows` | seu repo central |
| Projeto exemplo | `acme/loja-web` | o projeto sendo instalado |
| Team Vercel | `acme-team` | seu team |
| URL de produção | `https://loja.acme.com` | o domínio do projeto |
| ID do projeto Vercel | `prj_XXXXXXXXXXXX` | o `projectId` real |
| ID do team Vercel | `team_XXXXXXXXXXXX` | o `orgId` real |

Placeholders no texto corrido aparecem como `<ASSIM>`.

---

## Sumário

- [0. Pré-requisitos](#0-pré-requisitos)
- [1. Arquitetura](#1-arquitetura)
- [2. Por que CLI e não Deploy Hook](#2-por-que-cli-e-não-deploy-hook)
- [3. Parte A — repo central (uma vez por org)](#3-parte-a--repo-central-uma-vez-por-org)
- [4. Parte B — por projeto (o checklist ×10)](#4-parte-b--por-projeto-o-checklist-10)
- [5. Parte C — o script `setup-ci.sh`](#5-parte-c--o-script-setup-cish)
- [6. Parte D — verificação de aceite](#6-parte-d--verificação-de-aceite)
- [7. ⚠️ Validação obrigatória no projeto piloto](#7-️-validação-obrigatória-no-projeto-piloto)

---

## 0. Pré-requisitos

**Na sua máquina:**

```bash
gh --version          # GitHub CLI ≥ 2.40
vercel --version      # Vercel CLI (ou use npx vercel@54)
jq --version          # usado pelo setup-ci.sh
git --version
```

```bash
gh auth login         # precisa de escopo admin:org se for usar reviewers de team
vercel login
```

**Permissões que você precisa ter:**

| Onde | Papel mínimo | Para quê |
|---|---|---|
| GitHub — repo do projeto | **Admin** | criar environments, rulesets, ajustar Actions |
| GitHub — org | ler teams | resolver o team de reviewers |
| Vercel — team | **Member** com acesso ao projeto | criar o custom environment e gerar token |

**No projeto:**

- Next.js (ou qualquer app Node) com scripts `lint` e `build` no `package.json`.
- `pnpm` como gerenciador, com o campo `packageManager` preenchido.
- Projeto já criado e linkado na Vercel (`vercel link` → gera `.vercel/project.json`).
- Branch default = `main`.

**Repositório privado?** Environments do GitHub em repos privados exigem plano
**Team** ou superior. Em repos públicos são gratuitos. Sem environments não há
gate de produção — o pipeline inteiro depende disso.

---

## 1. Arquitetura

```mermaid
flowchart TD
    A[branch de feature] -->|PR| B[Preview automático da Vercel<br/>QA do PR]
    B -->|rebase merge| C[main]
    C --> D["validate<br/>lint + build"]
    D --> E["deploy-dev<br/>vercel --target=dev<br/>automático, sem gate"]
    D --> F["release<br/>release-please abre/atualiza<br/>chore(main): release X.Y.Z"]
    F -->|merge do Release PR| G["tag vX.Y.Z<br/>+ GitHub Release"]
    G --> H{{"environment Production<br/>required reviewer — 2ª pessoa"}}
    H -->|aprovado| I["vercel deploy --prod<br/>no SHA da tag"]
    I --> J([PRODUÇÃO 🚀])
```

<details>
<summary>Mesma coisa em ASCII (para quem lê no terminal)</summary>

```
branch de feature ──PR──▶ Preview automático da Vercel (QA do PR)
                     │
                     └── merge (rebase) ──▶ main ──▶ [validate] lint + build
                                                        │
                                        ┌───────────────┴───────────────┐
                                        │                               │
                                  [deploy-dev]                     [release]
                                  vercel --target=dev        release-please abre/atualiza
                                  automático, sem gate       "chore(main): release X.Y.Z"
                                                                        │
                                                          merge do Release PR
                                                                        │
                                                            tag vX.Y.Z + GitHub Release
                                                                        │
                                                     ┌──────────────────┴─────────────┐
                                                     │ environment "Production"       │
                                                     │ required reviewer (2ª pessoa)  │
                                                     └──────────────────┬─────────────┘
                                                                        │
                                                        vercel deploy --prod no SHA da tag
                                                                        │
                                                                  PRODUÇÃO 🚀
```

</details>

### O princípio central

> **"código na `main`" ≠ "código em produção"**

A `main` é integração validada: tudo que está lá passou por lint, build e review,
e está publicado em `dev`. A promoção para produção é um **ato explícito e
versionado** — nasce de uma tag e passa por uma segunda pessoa.

Consequências de projeto:

- **Uma única branch permanente.** Não existe `develop`, `staging` ou `release/*`.
  O que separa ambientes é a *tag*, não a *branch*.
- **Três controles independentes.** Versão (release-please), deploy em dev
  (automático) e deploy em produção (gated) podem ser exercidos separadamente.
- **A `main` é sempre publicável.** É isso que torna o hotfix trivial — veja
  [tutorial-devs.md §5](./tutorial-devs.md#5-hotfix--o-jeito-certo-e-o-jeito-que-quebra).

### Os cinco jobs

| Job | Roda quando | Gate | O que faz |
|---|---|---|---|
| `validate` | PR, push na `main`, dispatch | — | `pnpm lint` + `pnpm build` |
| `commits` | só PR | — | valida cada commit do PR como Conventional Commit |
| `deploy-dev` | só push na `main` | environment `dev`, sem proteção | `vercel deploy --target=dev` |
| `release` | só push na `main` | — | abre/atualiza o Release PR; ao mergear, cria a tag |
| `deploy-production` | quando nasce uma release **ou** dispatch manual | environment `Production`, required reviewer | `vercel deploy --prod` no SHA da tag |

---

## 2. Por que CLI e não Deploy Hook

Essa é a primeira pergunta que aparece — "a Vercel já tem Deploy Hook, por que
chamar a CLI?". As quatro razões abaixo foram verificadas na prática, não são
preferência de estilo.

**1. Deploy Hook não tem campo de target.** A API de criação aceita apenas `ref`
(uma branch). O target é *derivado* de `ref == productionBranch`. Como a
production branch é a `main`, um hook criado "para dev" com `ref: main` deploya
**produção**. Confirmado inspecionando os hooks existentes:

```bash
vercel deploy-hooks list
# → cada hook tem { id, name, ref, createdAt } — não existe campo de target
```

**2. Hook sempre builda o topo da branch, nunca uma tag ou SHA.** O que vai a
produção deixa de ser determinístico: se alguém mergeia na `main` entre a criação
da tag e o disparo do hook, produção recebe código que não está em nenhuma
release. Não há como reproduzir nem como fazer rollback por versão.

**3. A URL do hook é um gatilho de produção não autenticado.** Quem tiver a URL
deploya — ignorando CI, aprovação e versionamento. É um bypass permanente de todo
o controle que este pipeline existe para criar.

**4. `vercel deploy --prod` builda o commit que o job deu checkout.** O job faz
checkout do SHA exato da tag e a CLI envia *aquele* estado para build remoto.
Deploy determinístico, e re-deploy de qualquer release anterior é só rodar o
workflow com outro `ref`.

Bônus: Deploy Hooks têm limite de **60 disparos por hora por projeto**. Com 10+
projetos e CI ativo isso vira um teto real.

---

## 3. Parte A — repo central (uma vez por org)

A distribuição é por **reusable workflow**, não copy-paste. Corrigir um bug do
pipeline passa a ser 1 PR em vez de 10.

### A.1 Criar `acme/ci-workflows`

```bash
gh repo create acme/ci-workflows --private --description "Reusable workflows de CI/CD"
git clone git@github.com:acme/ci-workflows.git
cd ci-workflows
mkdir -p .github/workflows
```

Copie [`templates/central-vercel-release.yml`](./templates/central-vercel-release.yml)
para `.github/workflows/vercel-release.yml`.

```bash
cp <caminho>/docs/ci/templates/central-vercel-release.yml \
   .github/workflows/vercel-release.yml
git add -A && git commit -m "feat: pipeline vercel + release-please" && git push
```

O arquivo usa `on: workflow_call`, então **não roda sozinho** — só é acionado
pelo stub de cada projeto.

**Contrato de inputs:**

| Input | Obrigatório | Default | Exemplo |
|---|---|---|---|
| `vercel-project-id` | sim | — | `prj_XXXXXXXXXXXX` |
| `vercel-org-id` | sim | — | `team_XXXXXXXXXXXX` |
| `production-url` | sim | — | `https://loja.acme.com` |
| `node-version` | não | `24` | `24` |
| `ref` | não | `''` | repassa o `inputs.ref` do `workflow_dispatch` do caller |

Nenhum input é segredo: `vercel-project-id` e `vercel-org-id` são
identificadores públicos e ficam em texto claro no workflow do projeto.

### A.2 Liberar acesso ao repo central

**Obrigatório se o repo central for privado.**

`Settings → Actions → General → Access` → **Accessible from repositories in the
`acme` organization**

```bash
gh api -X PUT repos/acme/ci-workflows/actions/permissions/access \
  -f access_level=organization
```

Sem isso **todos** os callers falham com `workflow was not found`, e a mensagem
não menciona permissão — é fácil perder meia hora achando que errou o caminho do
arquivo.

### A.3 Versionamento do workflow central

Tags imutáveis por release + uma tag móvel `v1` que os callers referenciam:

```bash
# release nova do pipeline
git tag v1.3.0 && git push origin v1.3.0
# move o ponteiro que os projetos seguem
git tag -f v1 && git push -f origin v1
```

Os projetos referenciam `@v1`:

```yaml
uses: acme/ci-workflows/.github/workflows/vercel-release.yml@v1
```

**O trade-off, explícito:**

| Ref | Propaga correções | Imune a comprometimento do repo central |
|---|---|---|
| `@v1` (móvel) | sim, automático | **não** — mover a tag muda o que roda em todos os projetos |
| `@v1.3.0` (imutável) | não, precisa de PR em cada projeto | não — tags podem ser reescritas |
| `@<sha>` | não | **sim** — é o único ref não reescrevível |

Recomendação: `@v1` nos 10+ projetos, porque o ganho operacional é o motivo da
centralização. Use `@<sha>` se algum projeto for regulado ou tiver requisito de
supply chain.

### A.4 Proteger o repo central

Quem tem write em `acme/ci-workflows` **deploya produção de todos os projetos ao
mesmo tempo**. Este é o principal risco introduzido pela centralização e precisa
estar escrito em algum lugar — está aqui.

Mínimo:

```bash
# PR obrigatório com aprovação de um segundo mantenedor, sem bypass
gh api -X POST repos/acme/ci-workflows/rulesets --input - <<'JSON'
{
  "name": "central-protected",
  "target": "branch",
  "enforcement": "active",
  "bypass_actors": [],
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "pull_request", "parameters": {
        "required_approving_review_count": 1,
        "dismiss_stale_reviews_on_push": true,
        "require_code_owner_review": true,
        "require_last_push_approval": true,
        "required_review_thread_resolution": false,
        "allowed_merge_methods": ["rebase"]
    } }
  ]
}
JSON
```

E um `CODEOWNERS`:

```
# .github/CODEOWNERS
/.github/workflows/  @acme/plataforma
```

Note a assimetria deliberada: no repo central a aprovação de PR é obrigatória
(`required_approving_review_count: 1`); nos projetos, não (é `0` — quem trava é o
reviewer do environment `Production`). No central não existe gate de environment,
então o PR é o único ponto de controle.

---

## 4. Parte B — por projeto (o checklist ×10)

Tudo nesta seção está automatizado no [`setup-ci.sh`](#5-parte-c--o-script-setup-cish).
Leia mesmo assim: o script imprime pendências que só você pode resolver, e
quando algo falhar você vai precisar saber o que ele tentou fazer.

### B.1 Seis arquivos no repositório

| Arquivo | Papel | Atenção |
|---|---|---|
| `.github/workflows/ci.yml` | stub que chama o workflow central | só os 3 inputs mudam entre projetos |
| `vercel.json` | `git.deploymentEnabled: { main: false }` | desliga o build por commit **sem** desligar a CLI |
| `release-please-config.json` | `release-type: node`, `include-component-in-tag: false`, 12 `changelog-sections` | copie inteiro — cada campo tem motivo, ver [DOC 3](./armadilhas.md) |
| `commitlint.config.mjs` | os mesmos 12 tipos, validados por commit no PR | **tem que ficar sincronizado** com o `changelog-sections` |
| `.release-please-manifest.json` | versão atual do projeto | **tem que bater** com `package.json` → `version` |
| `package.json` | campo `packageManager: "pnpm@X.Y.Z"` | `pnpm/action-setup` sem input `version` lê daqui |

Templates prontos em [`templates/`](./templates/).

**`.github/workflows/ci.yml`** — [`templates/projeto-ci.yml`](./templates/projeto-ci.yml):

```yaml
jobs:
  pipeline:
    uses: acme/ci-workflows/.github/workflows/vercel-release.yml@v1
    permissions:
      contents: write
      pull-requests: write
      issues: write
    with:
      vercel-project-id: prj_XXXXXXXXXXXX
      vercel-org-id: team_XXXXXXXXXXXX
      production-url: https://loja.acme.com
      ref: ${{ inputs.ref }}
```

O bloco `permissions:` no **caller** não é opcional e não é redundante com o que
o workflow central declara: um workflow chamado só consegue **restringir** o que
o caller concedeu, nunca elevar. Sem os três `write` aqui, o job `release` do
workflow central não consegue abrir o Release PR nem criar a tag.

**`vercel.json`** — desliga o deploy automático por commit na `main`:

```json
{
  "$schema": "https://openapi.vercel.sh/vercel.json",
  "git": { "deploymentEnabled": { "main": false } }
}
```

Sem isso, cada push na `main` gera um deploy de produção pela integração Git da
Vercel — exatamente o que o pipeline existe para impedir. Note que a chave é
`git.deploymentEnabled`, **não** `github.enabled` (ver [DOC 3 #5](./armadilhas.md#5-githubenabled-false-mata-deploy-hooks-e-não-era-o-que-você-queria)).

**`commitlint.config.mjs`** — [`templates/commitlint.config.mjs`](./templates/commitlint.config.mjs):

```js
export default {
  extends: ['@commitlint/config-conventional'],
  rules: {
    'type-enum': [2, 'always', [
      'feat', 'fix', 'hotfix', 'chore', 'perf', 'revert',
      'docs', 'style', 'refactor', 'test', 'build', 'ci',
    ]],
  },
};
```

⚠️ **Este `type-enum` e o `changelog-sections` são duas listas que precisam
permanecer sincronizadas.** Mexeu em uma, mexa na outra. Um tipo que passa no
commitlint mas está ausente do `changelog-sections` é **descartado** pelo
`filterCommits` antes do cálculo de versão — o commit entra na `main` com o
check verde e simplesmente não existe para o release-please
([DOC 3 #3](./armadilhas.md#3-commits-hotfix-são-ignorados-pelo-release-please)).
O `hotfix` é o caso concreto: ele **não** existe no
`@commitlint/config-conventional`, e é por isso que o enum é declarado por
extenso em vez de herdado.

```bash
# devem imprimir a mesma lista
jq -r '.["changelog-sections"][].type' release-please-config.json | sort
node -e "import('./commitlint.config.mjs').then(m=>console.log(m.default.rules['type-enum'][2].join('\n')))" | sort
```

**Por que o arquivo mora em cada projeto e não no repo central.** O
`actions/checkout` dentro de um reusable workflow traz o repositório do
**caller**, então é o `commitlint.config.mjs` do projeto que o job lê. A lógica
do pipeline continua centralizada (1 PR, não 10); só a lista de tipos é
replicada — e ela já era, junto com o `release-please-config.json`. O
`setup-ci.sh` copia os dois.

**Não adicione `@commitlint/*` como devDependency.** A action
`wagoid/commitlint-github-action` roda em container Docker e já traz o
commitlint e o `config-conventional` embutidos; o `extends` resolve contra o
`node_modules` da imagem.

**`.release-please-manifest.json`** tem que estar sincronizado com o
`package.json`. Se divergirem, o release-please calcula a próxima versão a partir
do manifest e reescreve o `package.json`, o que pode gerar um "downgrade":

```bash
# devem imprimir o mesmo valor
jq -r '.["."]' .release-please-manifest.json
jq -r '.version' package.json
```

**`packageManager`** — se estiver ausente, o `pnpm/action-setup@v6` falha com
`Multiple versions of pnpm specified` ou `No pnpm version is specified`:

```bash
corepack use pnpm@latest   # grava packageManager no package.json
```

### B.2 Configuração no GitHub

| # | Ação | Caminho na UI | `gh` equivalente |
|---|---|---|---|
| 1 | Environment **`dev`**, sem proteção | Settings → Environments → New environment → `dev` | `gh api -X PUT repos/acme/loja-web/environments/dev` |
| 2 | Secret `VERCEL_TOKEN` no `dev` | ↳ Add environment secret | ver [B.4](#b4-como-gravar-o-vercel_token) |
| 3 | Environment **`Production`** com required reviewers + `prevent_self_review` | Settings → Environments → `Production` | payload abaixo |
| 4 | Secret `VERCEL_TOKEN` no `Production` | ↳ Add environment secret | ver [B.4](#b4-como-gravar-o-vercel_token) |
| 5 | **Allow GitHub Actions to create and approve pull requests** = ON | Settings → Actions → General → Workflow permissions | `gh api -X PUT repos/acme/loja-web/actions/permissions/workflow -f default_workflow_permissions=read -F can_approve_pull_request_reviews=true` |
| 6 | Ruleset na `main` | Settings → Rules → Rulesets | payload abaixo |

**⚠️ `Production` com `P` maiúsculo.** O GitHub **não normaliza case** na criação
de environments — verificado: um environment criado como `dev` permanece
minúsculo. E a integração da Vercel já cria `Production` e `Preview` com
maiúscula. Se você criar `production`, vai existir um segundo environment, sem
reviewers e sem o secret, e o job vai falhar com
`You defined "--token", but it's missing a value`. Ver
[DOC 3 #7](./armadilhas.md#7-environment-production--production).

**#3 — environment `Production`:**

```bash
TEAM_ID=$(gh api orgs/acme/teams/plataforma -q .id)

gh api -X PUT repos/acme/loja-web/environments/Production --input - <<JSON
{
  "wait_timer": 0,
  "prevent_self_review": true,
  "reviewers": [{ "type": "Team", "id": $TEAM_ID }],
  "deployment_branch_policy": null
}
JSON
```

`prevent_self_review: true` é a decisão que dá teor ao gate: sem ele, quem
mergeia o Release PR aprova o próprio deploy e o "required reviewer" não exige
ninguém. Com ele, produção sempre passa por uma segunda pessoa.

**#5 — por que `default_workflow_permissions` pode ficar em `read`:** o job
`release` do workflow central declara `contents`, `pull-requests` e `issues` como
`write` no nível do job, e permissão declarada explicitamente sobrepõe o default
do repositório. O que **não** é opcional é o
`can_approve_pull_request_reviews` (o checkbox "Allow GitHub Actions to create
and approve pull requests") — sem ele o release-please não consegue abrir o
Release PR.

**#6 — ruleset na `main`.** Antes do ruleset, ajuste as **settings do
repositório** — são dois gates diferentes: o ruleset diz o que é *aceito*, as
settings dizem quais *botões existem* na tela de merge.

```bash
gh api -X PATCH repos/acme/loja-web \
  -F allow_rebase_merge=true -F allow_squash_merge=false -F allow_merge_commit=false
```

⚠️ **A ordem importa.** Habilite o rebase **antes** de restringir o ruleset a
`["rebase"]`. Invertendo, existe uma janela em que nenhum método de merge é
permitido e todo PR do repositório fica travado.

```bash
gh api -X POST repos/acme/loja-web/rulesets --input - <<'JSON'
{
  "name": "main-protected",
  "target": "branch",
  "enforcement": "active",
  "bypass_actors": [],
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "pull_request", "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": false,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": false,
        "allowed_merge_methods": ["rebase"]
    } }
  ]
}
JSON
```

Três escolhas que merecem justificativa:

- **`required_approving_review_count: 0`.** O PR é obrigatório; a aprovação, não.
  O gate de verdade é o required reviewer do environment `Production`, que
  bloqueia o que importa (produção) em vez de bloquear a integração. Se o time
  quiser review obrigatório de código, suba para `1` — mas saiba que o Release PR
  também vai passar a exigir aprovação.
- **`allowed_merge_methods: ["rebase"]`.** Três decisões numa linha:

  **Rebase entra** porque é o que os projetos da org já usam, e porque o
  release-please o suporta: ele lê a **mensagem de cada commit** do histórico da
  branch alvo (`mergeCommitIterator` → `mergeCommitsGraphQL` → `history()`),
  nunca o título do PR. O título só conta sob squash porque o GitHub o
  transforma na mensagem do commit único — é consequência, não requisito. O
  próprio código trata rebase explicitamente: o guard `mergeCommitCount[oid] === 1`
  em `src/github.ts` existe para atribuir arquivos por commit em PRs
  rebase-merged.

  **Merge commit fica fora** porque duplica tudo: o `history()` percorre os dois
  pais do merge commit e o corpo default do GitHub carrega o título do PR, então
  as duas mensagens parseiam e a mudança é contada duas vezes. É *won't fix*
  upstream ([issue #2476](https://github.com/googleapis/release-please/issues/2476)),
  e este repositório tem o sintoma gravado em `CHANGELOG.md` — duas entradas
  idênticas para um único fix. Ver
  [DOC 3 #17](./armadilhas.md#17-o-changelog-tem-a-mesma-mudança-duas-vezes).

  **Squash fica fora** por simetria pedagógica: com dois métodos habilitados, a
  regra do dev passaria a depender de qual botão ele apertou. Um método só = uma
  regra só ("toda mensagem de commit é Conventional Commit"). Ver
  [tutorial-devs.md §3](./tutorial-devs.md#3--a-regra-que-mais-gera-confusão).
- **`bypass_actors: []`.** Nenhum bypass — inclusive para admins. Um bypass de
  admin torna o ruleset decorativo.

> **`non_fast_forward` + "rebase and merge" não são contraditórios,** apesar dos
> nomes. A regra `non_fast_forward` bloqueia **force-push** na `main`; o "rebase
> and merge" é uma operação server-side do GitHub, que avança a `main` de forma
> fast-forward com commits novos. A regra continua no payload e continua
> necessária.

**Por que não exigir status check obrigatório.** É tentador adicionar
`required_status_checks` com `Lint & Build` e `Conventional Commits`. Não faça:
PRs criados com o `GITHUB_TOKEN` **não disparam workflows** (proteção do GitHub
contra loops de CI). O Release PR nunca receberia os checks e ficaria
permanentemente immergeável — o pipeline travaria no primeiro release.

Isso vale igualmente para o job `commits`, e o trade-off precisa ser dito em voz
alta: **a validação de commits é mais fraca do que a rede de segurança que o
squash tinha.** Sob squash, o dev relia o título na tela de merge — humano, mas
bloqueante. Aqui o check fica vermelho com annotations nomeando os commits
inválidos, e quem trava é o **reviewer**. O custo de deixar passar é conhecido e
limitado: um commit invisível para o versionamento, corrigível com um commit
vazio no PR seguinte.

Alternativa, se o check obrigatório for requisito: passe um PAT ou token de
GitHub App no input `token:` do `release-please-action`. PR criado por uma
identidade que não é o `GITHUB_TOKEN` dispara workflows normalmente, e aí o
status check volta a ser viável — para `Lint & Build` e para
`Conventional Commits`. Custo: mais um secret para rotacionar. Não faz parte
desta configuração; fica registrado como upgrade.

### B.3 Configuração na Vercel

**Criar o custom environment `dev`:**

`Project Settings → Environments → Create Environment`

- **Name:** `dev`
- **Type:** **Preview** (não Production — é o que mantém o `dev` fora do domínio de produção)
- **Branch Tracking:** `main`

Confirme:

```bash
vercel target ls
# deve listar: production, preview e dev
```

Sem esse target, `vercel deploy --target=dev` falha com
`The specified target is not valid`.

**Não mexa nessas duas:**

| Configuração | Valor | Por quê |
|---|---|---|
| Production Branch | `main` | é o que faz o `--prod` ser aceito |
| Auto-assign Custom Production Domains | **ON** | é o que faz o deploy de produção assumir o domínio; com OFF o deploy sobe e ninguém vê |

**Token:** `Account Settings → Tokens → Create` — escopo do team `acme-team`.

> **Tokens da Vercel são account/team-wide. Não existe token por projeto.**

Essa é a razão pela qual o token vive num **environment secret** protegido por
required reviewer, e não num secret de repositório: o escopo que a Vercel não
oferece, o GitHub oferece. Um token vazado de um repositório dá acesso a *todos*
os projetos do team.

`VERCEL_ORG_ID` e `VERCEL_PROJECT_ID` **não são segredos** — são identificadores
públicos e ficam em texto claro no workflow, como inputs.

### B.4 Como gravar o `VERCEL_TOKEN`

Pela **UI do GitHub** (Settings → Environments → `<env>` → Add environment
secret), ou por stdin. **Nunca** assim:

```bash
# ❌ o token fica no histórico do shell, em `ps` e em qualquer transcript
gh secret set VERCEL_TOKEN --env Production --body "vercel_xxx..."
```

```bash
# ✅ valor por stdin, nada no histórico
printf '%s' "$TOKEN" | gh secret set VERCEL_TOKEN --env Production --repo acme/loja-web
```

O `setup-ci.sh` usa `read -rs` (não ecoa) e escreve o valor apenas por stdin.

O mesmo token vai nos **dois** environments (`dev` e `Production`). São dois
secrets distintos com o mesmo valor — não há herança entre environments.

---

## 5. Parte C — o script `setup-ci.sh`

[`scripts/setup-ci.sh`](./scripts/setup-ci.sh) automatiza a Parte B. É
idempotente: rodar duas vezes não duplica recursos.

```bash
cd ~/projetos/loja-web

# 1. veja o plano sem alterar nada
~/docs/ci/scripts/setup-ci.sh \
  --production-url https://loja.acme.com \
  --reviewers team:plataforma \
  --dry-run

# 2. execute
~/docs/ci/scripts/setup-ci.sh \
  --production-url https://loja.acme.com \
  --reviewers team:plataforma \
  --with-token
```

**Ordem de execução:**

1. **Pré-flight** — `gh`/`jq`/`git` no PATH, `gh auth status`, `vercel whoami`,
   working tree limpa, templates encontrados.
2. **Detecta** `VERCEL_PROJECT_ID` e `VERCEL_ORG_ID` de `.vercel/project.json`.
3. **Resolve reviewers** (`team:<slug>` / `user:<login>`) para IDs numéricos.
4. **Cria/atualiza** os environments `dev` e `Production`, este com reviewers e
   `prevent_self_review: true`. Avisa se existir um `production` minúsculo.
5. **Grava o `VERCEL_TOKEN`** — somente com `--with-token`, lido por `read -rs`.
6. **Ajusta as permissões de Actions** (`can_approve_pull_request_reviews`).
7. **Ajusta as settings de merge** do repositório: rebase ON, squash e merge
   commit OFF. Roda **antes** do ruleset, de propósito.
8. **Cria o ruleset** da `main` — apenas se ainda não existir um com o mesmo
   nome. Se já existir, não altera, mas **lê** o `allowed_merge_methods` e avisa
   quando não for `["rebase"]`.
9. **Verifica** o custom environment `dev` na Vercel (não cria: só existe na UI).
10. **Escreve os 6 arquivos**, substituindo os placeholders.
11. **Imprime as pendências manuais.**

**Flags:**

| Flag | Efeito |
|---|---|
| `--production-url <url>` | obrigatória |
| `--reviewers team:<slug>,user:<login>` | obrigatória; aceita lista |
| `--dry-run` | mostra o plano, não altera nada |
| `--force` | sobrescreve arquivos existentes (sem ela, arquivo existente é preservado) |
| `--with-token` | pede o `VERCEL_TOKEN` por `read -rs` e grava nos dois environments |
| `--central-repo` / `--central-ref` | default `acme/ci-workflows` / `v1` |
| `--node-version` | default `24` |
| `--target <dir>` | raiz do projeto; default `.` |
| `--templates <dir>` | onde estão os templates; default `../templates` relativo ao script |

**Garantias:**

- nunca sobrescreve arquivo existente sem `--force`;
- nunca grava o `VERCEL_TOKEN` sem `--with-token`, e nunca ecoa o valor;
- não commita e não dá push — o diff fica para você revisar;
- aborta antes de qualquer mutação se a working tree estiver suja.

---

## 6. Parte D — verificação de aceite

Nove testes, mais uma checagem de gates por API. Rode **todos** no primeiro
projeto; nos seguintes, os testes 4–6 são suficientes se nada mudou no workflow
central.

### Teste 0 — os gates de merge estão como devem

Rode **antes** de qualquer outro: se o rebase não estiver habilitado, os testes
2, 4 e 5 falham por um motivo que não é o que eles medem.

```bash
REPO=acme/loja-web

gh api "repos/$REPO" --jq '{allow_rebase_merge, allow_squash_merge, allow_merge_commit}'
# esperado: true, false, false

gh api "repos/$REPO/rulesets" --jq '.[] | select(.name=="main-protected") | .id' \
  | xargs -I{} gh api "repos/$REPO/rulesets/{}" \
      --jq '.rules[] | select(.type=="pull_request") | .parameters.allowed_merge_methods'
# esperado: ["rebase"]
```

São dois gates independentes: as settings do repositório dizem quais botões
existem, o ruleset diz o que é aceito. Os dois precisam concordar.

### Teste 1 — PR gera Preview e o check passa

```bash
git switch -c test/aceite-1
echo "// aceite" >> src/app/page.tsx
git commit -am "chore: teste de aceite"
git push -u origin test/aceite-1
gh pr create --fill
gh pr checks --watch
```

**Esperado:** checks `Lint & Build` e `Conventional Commits` com ✓, e um
comentário/status do bot da Vercel com a URL do Preview.

**Se falhar:** sem check → o `ci.yml` não está na `main` ainda (workflows de PR
são lidos da branch do PR, mas o `on:` precisa existir); `workflow was not found`
→ [A.2](#a2-liberar-acesso-ao-repo-central); sem Preview →
[DOC 3 #5](./armadilhas.md#5-githubenabled-false-mata-deploy-hooks-e-não-era-o-que-você-queria).

### Teste 2 — push na `main` **não** cria deployment de produção

```bash
gh pr merge --rebase --delete-branch
sleep 30
vercel ls --prod | head -5
```

**Esperado:** o deployment de produção mais recente continua sendo o anterior ao
merge. Este é o teste que prova que o `vercel.json` pegou.

**Se falhar** (apareceu um deployment de produção novo): o `vercel.json` não está
na `main`, ou a chave está errada — tem que ser `git.deploymentEnabled`, não
`github.enabled`.

### Teste 3 — push na `main` atualiza o `dev`

```bash
gh run list --limit 1
gh run view --job "Deploy to Vercel dev" --log | tail -20
vercel ls --environment=dev | head -5
```

**Esperado:** job `Deploy to Vercel dev` verde, e um deployment novo no target
`dev`. O step summary do run traz a URL.

**Se falhar** com `You defined "--token", but it's missing a value`: o secret
`VERCEL_TOKEN` não existe no environment `dev` ([DOC 3 #8](./armadilhas.md#8-error-you-defined---token-but-its-missing-a-value)).
Com `The specified target is not valid`: falta o custom environment na Vercel
([B.3](#b3-configuração-na-vercel)).

### Teste 4 — o rebase preserva os commits e agrega a versão

O teste mais importante do modelo rebase: dois commits de tipos diferentes num
PR só.

```bash
git switch -c feat/aceite-4
git commit --allow-empty -m "feat: primeiro"
git commit --allow-empty -m "fix: segundo"
git push -u origin feat/aceite-4
gh pr create --title "feat: aceite rebase" --fill
gh pr merge --rebase --delete-branch

git switch main && git pull
git log --oneline -2      # DOIS commits distintos, com as mensagens originais

sleep 60
gh pr list --search "chore(main): release"
```

**Esperado:** **um** PR aberto pelo `github-actions[bot]` chamado
`chore(main): release X.Y.0`, com `CHANGELOG.md`, `package.json` e
`.release-please-manifest.json` alterados. Dentro do CHANGELOG proposto:

- bump **minor** — a maior entre `feat:` e `fix:`, agregada num número só;
- **duas linhas**: `primeiro` em *Features* e `segundo` em *Bug Fixes*.

As duas linhas são o comportamento novo. Sob squash haveria uma só, porque só o
título do PR chegava à `main`. Se o CHANGELOG trouxer uma linha só, o merge não
foi rebase — recheque o [Teste 0](#teste-0--os-gates-de-merge-estão-como-devem).

**Se falhar:**
- **nenhum PR** e o log diz `No user facing commits found` → nenhum commit do
  intervalo era Conventional Commit, ou os tipos presentes não estão visíveis no
  `changelog-sections`. Varra o intervalo inteiro, não o último commit
  ([DOC 3 #2](./armadilhas.md#2-no-user-facing-commits-found)).
- **cada mudança aparece duas vezes** no CHANGELOG → o merge foi merge commit,
  não rebase ([DOC 3 #17](./armadilhas.md#17-o-changelog-tem-a-mesma-mudança-duas-vezes)).
- **nenhum PR** e o log diz `GitHub Actions is not permitted to create or approve
  pull requests` → item 5 de [B.2](#b2-configuração-no-github).
- **erro 403** → falta o bloco `permissions:` no caller ([B.1](#b1-seis-arquivos-no-repositório)).

### Teste 5 — merge do Release PR cria a tag e o job de produção pausa

É o único ponto onde o rebase poderia falhar, e o que valida a inferência sobre
`merge_commit_sha`: o release-please detecta o Release PR mergeado por label +
título + branch, e taguea o `pull.merge_commit_sha` — que sob rebase é o commit
para o qual a base foi atualizada.

```bash
gh pr merge <numero-do-release-pr> --rebase
sleep 90
git fetch --tags && git tag --sort=-creatordate | head -3
gh run list --limit 1

TAG=$(git tag --sort=-creatordate | head -1)
git fetch origin main
test "$(git rev-parse "$TAG")" = "$(git rev-parse origin/main)" \
  && echo "tag no commit certo"

gh pr view <numero-do-release-pr> --json labels --jq '.labels[].name'
```

**Esperado:**
- tag no formato `vX.Y.0` — **sem prefixo de componente**. Se saiu
  `loja-web-v0.3.0`, o `include-component-in-tag` não está `false`
  ([DOC 3 #1](./armadilhas.md#1-a-tag-saiu-como-meu-projeto-v010));
- a tag aponta para o **topo da `main`**. O Release PR tem um único commit, então
  o rebase produz exatamente um commit novo e o SHA é inequívoco;
- GitHub Release publicado com o corpo do CHANGELOG;
- a label `autorelease: pending` **removida**, trocada por `autorelease: tagged`;
- o job `Deploy to Vercel Production` em **`Waiting for review`**;
- notificação de review pendente para o time configurado.

**Se a label `autorelease: pending` ficar presa:** o próximo push aborta com
`There are untagged, merged release PRs outstanding`. Remova a label à mão e
dispare de novo com o label `release-please:force-run`
([DOC 3 #9](./armadilhas.md#9-o-release-pr-ficou-immergeável)).

**Se o job não pausou** e deployou direto: os required reviewers não estão no
environment que o workflow usa — quase sempre é o caso `Production` vs
`production` ([DOC 3 #7](./armadilhas.md#7-environment-production--production)),
ou o environment está sendo resolvido no repo central
([§7](#7-️-validação-obrigatória-no-projeto-piloto)).

### Teste 6 — aprovação → deploy, no SHA exato da tag

Peça a uma **segunda pessoa** para aprovar (com `prevent_self_review: true` você
não consegue aprovar o próprio). Depois:

```bash
TAG=$(git tag --sort=-creatordate | head -1)
URL=$(gh run view --job "Deploy to Vercel Production" --log \
      | grep -Eo 'https://[a-z0-9-]+\.vercel\.app' | tail -1)

vercel inspect "$URL" 2>&1 | grep -i 'commit\|sha'
git rev-parse "$TAG"
```

**Esperado:** o SHA no `vercel inspect` e o `git rev-parse` da tag são o **mesmo
commit**. É essa igualdade que garante que produção roda exatamente a versão
publicada. Confirme também que `https://loja.acme.com` serve o novo conteúdo.

**Se a aprovação foi possível por você mesmo:** `prevent_self_review` não está
`true` — recheque com
`gh api repos/acme/loja-web/environments/Production -q .prevent_self_review`.

**Se o deploy subiu mas o domínio não mudou:** *Auto-assign Custom Production
Domains* está OFF ([B.3](#b3-configuração-na-vercel)).

### Teste 7 — `workflow_dispatch` restaura uma versão antiga

```bash
PREV=$(git tag --sort=-creatordate | sed -n 2p)
gh workflow run ci.yml --ref main -f ref="$PREV"
gh run watch
```

**Esperado:** `validate` roda no código da tag antiga, `release` é **skipado**
(não é um push), `deploy-production` pausa para aprovação e, aprovado, publica a
versão anterior. Confirme com `vercel inspect` como no teste 6.

Este teste valida o caminho de rollback auditável descrito em
[tutorial-devs.md §6](./tutorial-devs.md#6-rollback--duas-ferramentas-critérios-diferentes).

**Se `deploy-production` também foi skipado:** a condição `if:` do job perdeu o
`always()` — sem ele o skip de `release` propaga para o job dependente.

### Teste 8 — o commitlint reprova um commit sem prefixo

A rede de segurança que substitui a releitura do título na tela de merge.

```bash
git switch -c test/commitlint
git commit --allow-empty -m "mensagem sem prefixo"
git push -u origin test/commitlint
gh pr create --title "chore: teste commitlint" --fill
gh pr checks --watch
```

**Esperado:** o job `Conventional Commits` **vermelho**, com uma annotation
nomeando o commit e a regra violada (`type-empty` / `subject-empty`). Note que o
título do PR está correto e **não** salva o PR — é justamente o ponto.

Vale também validar o tipo que não é padrão:

```bash
git commit --allow-empty -m "hotfix: teste do enum"
git push
```

Esse tem que passar **verde**. Se ele reprovar com `type must be one of [...]`,
o `commitlint.config.mjs` não está sendo lido — confira que o arquivo está na
raiz do repositório do projeto (não no repo central), porque o `actions/checkout`
do job traz o repo do caller.

**Se o job falhar com erro de resolução de módulo**
(`Cannot find module '@commitlint/config-conventional'`), o `extends` não
resolveu dentro do container da action. O fallback é declarar as regras sem
`extends` — auto-contido, sem resolução de módulo:

```js
export default {
  rules: {
    'type-enum': [2, 'always', [
      'feat', 'fix', 'hotfix', 'chore', 'perf', 'revert',
      'docs', 'style', 'refactor', 'test', 'build', 'ci',
    ]],
    'type-empty': [2, 'never'],
    'subject-empty': [2, 'never'],
    'header-max-length': [2, 'always', 100],
  },
};
```

**Limpeza:** `gh pr close --delete-branch` — este PR não deve ser mergeado.

---

## 7. ⚠️ Validação obrigatória no projeto piloto

Há um ponto do comportamento do GitHub Actions que **não está documentado de
forma conclusiva** e do qual o gate de produção inteiro depende.

A documentação do GitHub afirma que *"if you include `environment` in the
reusable workflow at the job level, the environment secret will be used"*, mas
**não declara qual repositório resolve o environment** — o do caller (o projeto)
ou o do workflow chamado (o repo central). A
[issue actions/runner#1490](https://github.com/actions/runner/issues/1490), que
pedia exatamente esse esclarecimento, foi fechada como *not planned*, sem
resposta oficial.

Se a resolução acontecesse no repo central, o `environment: Production` do
workflow chamado procuraria reviewers e secrets em `acme/ci-workflows` — que não
os tem. O resultado seria um pipeline que **deploya produção sem pausar para
aprovação**: exatamente a falha que este desenho existe para impedir, e silenciosa.

**Portanto: no primeiro projeto, confirme os dois comportamentos antes de
replicar nos outros nove.**

**Validação 1 — o gate usa os reviewers do repo do projeto.** É o
[Teste 5](#teste-5--merge-do-release-pr-cria-a-tag-e-o-job-de-produção-pausa).
O job precisa aparecer como `Waiting for review` e a notificação precisa ir para
o time configurado em `acme/loja-web`, não em `acme/ci-workflows`.

```bash
# prova positiva: o deployment está pendente no repo do projeto
gh api repos/acme/loja-web/actions/runs/<run-id>/pending_deployments \
  -q '.[] | {environment: .environment.name, reviewers: [.reviewers[].reviewer.login // .reviewers[].reviewer.slug]}'
```

**Validação 2 — o environment secret do projeto resolve dentro do workflow
central.** É o [Teste 6](#teste-6--aprovação--deploy-no-sha-exato-da-tag): se o
job passa do step de guarda sem imprimir
`::error::secret VERCEL_TOKEN ausente`, o secret resolveu.

O step de guarda existe exatamente para transformar essa falha, que de outro modo
apareceria como um erro obscuro da CLI da Vercel, em uma mensagem acionável.

### Fallback, se alguma validação falhar

Passe o token explicitamente pelo caller, mantendo o `environment:` no job
chamado:

1. No **workflow central**, descomente o bloco `secrets:` do `workflow_call`:

   ```yaml
   on:
     workflow_call:
       secrets:
         VERCEL_TOKEN:
           required: true
   ```

2. No **caller**, passe o secret:

   ```yaml
   jobs:
     pipeline:
       uses: acme/ci-workflows/.github/workflows/vercel-release.yml@v1
       secrets:
         VERCEL_TOKEN: ${{ secrets.VERCEL_TOKEN }}
   ```

**Custo do fallback, que precisa ser aceito consciente:** um job com `uses:` não
aceita `environment:`, então o `${{ secrets.VERCEL_TOKEN }}` acima é lido no
escopo do **caller** — o token passa a precisar existir como secret de
**repositório** (ou de org), não apenas do environment. O gate de aprovação
continua valendo (quem pausa é o `environment:` do job chamado), mas o token
deixa de estar protegido por ele.

`secrets: inherit` **não** resolve: `inherit` transporta secrets de repositório e
de organização, nunca environment secrets — e `on.workflow_call` não aceita a
chave `environment` no nível do workflow. Ver
[DOC 3 #13](./armadilhas.md#13-secrets-inherit-não-transporta-environment-secrets).

Se o fallback for necessário, o mais seguro é criar um **segundo token da Vercel**
só para isso, com o secret de repositório, e manter o token do environment
`Production` para outros usos — assim um vazamento do secret de repositório é
revogável sem parar o pipeline.

---

## Próximos passos

- Devs do projeto: [tutorial-devs.md](./tutorial-devs.md)
- Algo quebrou: [armadilhas.md](./armadilhas.md)
