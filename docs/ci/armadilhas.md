# DOC 3 — Armadilhas: sintoma → causa → correção

Catálogo de tudo que quebrou enquanto este pipeline era construído. Cada item traz
o **comando que prova o diagnóstico** — porque a maioria desses erros tem sintoma
enganoso, e adivinhar custa horas.

**Parte I** (#1–#13, #17–#18) são armadilhas **vividas na validação** do
pipeline: cada uma aponta para o commit, a saída de comando ou o trecho de
código-fonte que a comprovou. **Parte II** são armadilhas **introduzidas pela centralização** em
reusable workflow — deduzidas da documentação do GitHub, ainda não exercitadas em
produção, e marcadas como tal.

---

## Índice

**Parte I — vividas na validação**

| # | Sintoma |
|---|---|
| [1](#1-a-tag-saiu-como-meu-projeto-v010) | A tag saiu como `meu-projeto-v0.1.0` |
| [2](#2-no-user-facing-commits-found) | `No user facing commits found` |
| [3](#3-commits-hotfix-são-ignorados-pelo-release-please) | Commits `hotfix:` são ignorados |
| [4](#4-defini-changelog-sections-e-tipos-que-funcionavam-pararam-de-aparecer) | Tipos que funcionavam pararam de aparecer |
| [5](#5-githubenabled-false-mata-deploy-hooks-e-não-era-o-que-você-queria) | `github.enabled: false` matou os Deploy Hooks |
| [6](#6-o-deploy-hook-de-dev-deployou-produção) | O Deploy Hook "de dev" deployou produção |
| [7](#7-environment-production--production) | Environment `production` ≠ `Production` |
| [8](#8-error-you-defined---token-but-its-missing-a-value) | `Error: You defined "--token", but it's missing a value` |
| [9](#9-o-release-pr-ficou-immergeável) | O Release PR ficou immergeável |
| [10](#10-actionscheckout-com-ref-vazio) | `actions/checkout` com `ref:` vazio |
| [11](#11-não-consigo-limitar-o-token-da-vercel-a-um-projeto) | Não consigo limitar o token da Vercel a um projeto |
| [12](#12-deploy-hook-parou-de-responder-depois-de-muitos-disparos) | Deploy Hook parou de responder |
| [13](#13-secrets-inherit-não-transporta-environment-secrets) | `secrets: inherit` não transporta environment secrets |
| [17](#17-o-changelog-tem-a-mesma-mudança-duas-vezes) | O CHANGELOG tem a mesma mudança duas vezes |
| [18](#18-mergeei-com-rebase-e-o-changelog-ficou-cheio-de-commit-intermediário) | Mergeei com rebase e o CHANGELOG ficou cheio de commit intermediário |

**Parte II — introduzidas pela centralização**

| # | Sintoma |
|---|---|
| [14](#14-workflow-was-not-found) | `workflow was not found` |
| [15](#15-resource-not-accessible-by-integration-no-job-release) | `Resource not accessible by integration` no job `release` |
| [16](#16-o-gate-de-produção-pode-não-pausar) | O gate de produção pode não pausar |

---

# Parte I — vividas na validação

## 1. A tag saiu como `meu-projeto-v0.1.0`

**Sintoma.** O release-please funcionou, mas a tag criada tem o nome do projeto
como prefixo: `loja-web-v0.1.0` em vez de `v0.1.0`. O branch do Release PR também
sai com sufixo estranho: `release-please--branches--main--components--<projeto>`.

**Causa.** Em *manifest mode* — que é o que você usa ao passar `config-file` e
`manifest-file` — o `include-component-in-tag` tem default **`true`**. O
release-please assume que um manifest implica monorepo, e prefixa a tag com o
nome do componente para evitar colisão entre pacotes. Em repositório de pacote
único, isso só polui.

**Prova do diagnóstico.**

```bash
# o nome da branch do Release PR delata o componente ativo
git log --oneline --all | grep release-please
# → ... release-please--branches--main--components--<projeto>

jq '.["include-component-in-tag"]' release-please-config.json
# → null   (ou seja: default true)
```

**Correção.**

```json
{
  "release-type": "node",
  "include-component-in-tag": false
}
```

**Evidência.** Neste repositório de validação, a tag `v0.1.0` não existe no
remoto embora o `CHANGELOG.md` compare a partir dela
(`compare/v0.1.0...v0.1.1`) — resíduo da primeira tag, componentizada, que foi
descartada. O nome do branch do Release PR da `v0.1.1` (merge `bf88338`) ainda
carrega `--components--<projeto>`.

**Se você já criou tags componentizadas:** apague-as e alinhe o manifest antes de
rodar de novo, senão o release-please continua contando a partir delas.

```bash
git push origin :refs/tags/loja-web-v0.1.0
git tag -d loja-web-v0.1.0
```

---

## 2. `No user facing commits found`

**Sintoma.** Push na `main` com mudanças reais, job `Release` **verde**, e nenhum
Release PR. O log diz:

```
No user facing commits found since <sha> - skipping release
```

**Causa.** Não é bug e não é erro de configuração do Actions. O release-please
montou o changelog do intervalo e ele saiu **vazio** — então não há release a
propor. Duas razões possíveis:

1. as mensagens de commit não têm prefixo Conventional Commit (nenhum tipo);
2. têm tipo, mas todos os tipos presentes estão **invisíveis** — `hidden: true`,
   ou ausentes do `changelog-sections` (ver [#3](#3-commits-hotfix-são-ignorados-pelo-release-please)).

No código do release-please, a decisão vem da checagem de changelog vazio na
estratégia base (`src/strategies/base.ts`, por volta da linha 331 na v17): se o
corpo do changelog é vazio, o release é pulado com essa mensagem.

**Prova do diagnóstico.** Sob rebase, **todos** os commits do intervalo entram na
`main` e todos são lidos — então varra o intervalo inteiro, não o último commit.
`git log -1` responde a pergunta errada:

```bash
# o que realmente entrou na main desde a última tag — TODAS as mensagens
git log --oneline "$(git describe --tags --abbrev=0)"..main --pretty=%s

# os tipos visíveis na configuração
jq -r '.["changelog-sections"][] | select(.hidden != true) | .type' release-please-config.json
```

Se **nenhuma** das mensagens começa com um dos tipos listados, o comportamento
está correto — o problema é a mensagem. Basta **uma** com tipo visível para
nascer release.

**Correção.** Um commit com tipo visível. Se a release precisa sair agora e não
há mudança de código pendente:

```bash
git commit --allow-empty -m "fix: publica correção do carrinho"
```

**Prevenção.** É o job `commits` do pipeline: o
`wagoid/commitlint-github-action` valida cada commit do PR e reprova antes do
merge. Ver
[implementacao.md B.1](./implementacao.md#b1-seis-arquivos-no-repositório).

**Evidência.** Commit `ec84883` (`hello world`, branch `feat/hello-world`,
mergeado em `cdff55e`): o `feat/` estava no **nome da branch**, não na mensagem.
Nenhuma release nasceu.

Esse caso é **da era squash** deste repositório, quando o PR virava um commit só
e olhar o último commit bastava para diagnosticar. O mecanismo continua idêntico
— mensagem sem tipo é invisível —, mas o diagnóstico mudou de escopo: hoje são N
commits a conferir, e é por isso que o comando acima varre o intervalo. Ver
[tutorial-devs.md §3](./tutorial-devs.md#3--a-regra-que-mais-gera-confusão).

---

## 3. Commits `hotfix:` são ignorados pelo release-please

**Sintoma.** Um commit `hotfix: corrige X` na `main` não gera versão nova e não
aparece em lugar nenhum do CHANGELOG. Nem numa seção oculta — simplesmente não
existe.

**Causa.** Esta é a armadilha mais contra-intuitiva do conjunto. Um tipo de
commit **ausente** do array `changelog-sections` não é o mesmo que um tipo com
`hidden: true`:

| Configuração | Conta para a versão? | Aparece no CHANGELOG? |
|---|---|---|
| tipo listado, sem `hidden` | sim | sim |
| tipo listado, `hidden: true` | **sim** | não |
| **tipo ausente do array** | **não** | **não** |

O `filterCommits` do release-please **descarta** commits cujo tipo não está no
array de seções, antes de qualquer cálculo de versão. `hidden: true` mantém o
commit na contabilidade e só o omite da renderização. `hotfix` não é um tipo do
Conventional Commits padrão, então não está no array default — e é descartado por
completo.

**Prova do diagnóstico.**

```bash
git log --oneline --pretty=%s | grep '^hotfix'          # o commit existe
grep -c '"type": "hotfix"' release-please-config.json   # → 0: não está declarado
```

**Correção.** Declarar o tipo explicitamente:

```json
{ "type": "hotfix", "section": "Hotfixes" }
```

**Evidência.** O commit `bee4981` (`hotfix: fixing readme file`) foi inicialmente
descartado. Depois de adicionar a seção `Hotfixes` ao config, ele passou a
aparecer no `CHANGELOG.md` da `v0.2.1`, sob o título **Hotfixes** — e a versão
`0.2.1` só nasceu por causa dele.

**Corolário:** se você quer um tipo que conta versão mas não suja o CHANGELOG
(`chore` de infra, por exemplo), use `hidden: true`. Se você quer que o tipo seja
ignorado por completo, deixe-o fora do array. As duas coisas são configuráveis —
só não são a mesma.

---

## 4. Defini `changelog-sections` e tipos que funcionavam pararam de aparecer

**Sintoma.** Antes de mexer no config, `feat:` e `fix:` apareciam no CHANGELOG.
Depois de adicionar `changelog-sections` com dois ou três tipos, os outros
desapareceram.

**Causa.** `changelog-sections` **substitui o array default inteiro**. Não é
merge, não é append. Ao declarar

```json
"changelog-sections": [
  { "type": "hotfix", "section": "Hotfixes" }
]
```

você não adicionou `hotfix` ao conjunto padrão — você declarou que o conjunto
inteiro é só `hotfix`. Todos os outros tipos passam a estar *ausentes*, e ausente
significa descartado ([#3](#3-commits-hotfix-são-ignorados-pelo-release-please)).

**Prova do diagnóstico.**

```bash
jq -r '.["changelog-sections"][].type' release-please-config.json | sort
# compare com o que você espera: feat fix hotfix chore perf revert docs style
#                                refactor test build ci
```

**Correção.** Declare os **12** tipos, sempre — os seis visíveis e os seis
ocultos. É o que
[`templates/release-please-config.json`](./templates/release-please-config.json)
faz. Copie inteiro em vez de escrever por partes:

```bash
diff <(jq -S . release-please-config.json) \
     <(jq -S . docs/ci/templates/release-please-config.json)
```

Os seis ocultos (`docs`, `style`, `refactor`, `test`, `build`, `ci`) estão
listados com `hidden: true` de propósito: assim eles **contam** como mudança
válida (não disparam o [#2](#2-no-user-facing-commits-found)) sem poluir o
CHANGELOG do usuário final.

---

## 5. `github.enabled: false` mata Deploy Hooks (e não era o que você queria)

**Sintoma.** Depois de editar o `vercel.json` para parar o deploy automático,
*nenhum* deploy funciona mais — nem os disparados manualmente, nem os Previews de
PR.

**Causa.** Confusão entre duas chaves parecidas e muito diferentes:

| Chave | Efeito |
|---|---|
| `github.enabled: false` | desliga **toda** a integração Git do projeto: Previews de PR, comentários do bot e Deploy Hooks |
| `git.deploymentEnabled: { main: false }` | desliga apenas o build automático **da branch listada**, preservando Previews das outras branches e a CLI |

Você quer a segunda. O objetivo é "não deploye por commit na `main`", não
"desligue a integração Git".

**Prova do diagnóstico.**

```bash
jq '.github, .git' vercel.json
# github deve ser null; git.deploymentEnabled deve ter { "main": false }
```

**Correção.**

```json
{
  "$schema": "https://openapi.vercel.sh/vercel.json",
  "git": { "deploymentEnabled": { "main": false } }
}
```

**Nota importante:** `deploymentEnabled` é **por branch**. `{"main": false}`
desliga só a `main` — branches de feature continuam gerando Preview, que é
exatamente o desejado. Não é um switch global.

---

## 6. O Deploy Hook "de dev" deployou produção

**Sintoma.** Um Deploy Hook foi criado com a intenção de atualizar o ambiente de
staging. Ao ser disparado, publicou em **produção**.

**Causa.** A API de Deploy Hook aceita apenas `ref` (uma branch). **Não existe
campo de target.** O target é *derivado*: se `ref == productionBranch`, o deploy
é de produção. Como a production branch é a `main`, um hook com `ref: main` é um
gatilho de produção — independentemente do nome que você deu a ele.

**Prova do diagnóstico.**

```bash
vercel deploy-hooks list
# cada hook tem { id, name, ref, createdAt } — nenhum campo de target
```

O `name` é decorativo. Só o `ref` importa.

**Correção.** Não use Deploy Hook para controlar target. Use a CLI, que aceita
target explicitamente:

```bash
vercel deploy --target=dev --token="$VERCEL_TOKEN"   # dev
vercel deploy --prod       --token="$VERCEL_TOKEN"   # produção
```

E apague os hooks existentes — enquanto a URL existir, é um gatilho de produção
não autenticado que ignora CI, aprovação e versionamento.

**Evidência.** Os dois Deploy Hooks deste repositório foram removidos;
`vercel deploy-hooks list` passou a retornar `hooks: []`. Ver
[implementacao.md §2](./implementacao.md#2-por-que-cli-e-não-deploy-hook).

---

## 7. Environment `production` ≠ `Production`

**Sintoma.** O environment tem required reviewers configurados e o secret
gravado, mas o job deploya **sem pausar** — ou falha por secret ausente. Na
listagem de environments aparecem dois nomes quase iguais.

**Causa.** O GitHub **não normaliza case** ao criar environments: `production` e
`Production` são dois recursos distintos e independentes. E a integração da Vercel
**já cria** `Production` e `Preview` (com maiúscula) no repositório quando é
conectada. Se o seu workflow diz `environment: production` e as proteções estão
em `Production`, o job usa um environment vazio: sem reviewers, sem secret.

**Prova do diagnóstico.**

```bash
gh api repos/<owner>/<repo>/environments -q '.environments[].name'
# → Production
# → Preview
# → dev
# → production      ← o intruso

# e o que o workflow realmente pede:
grep -A1 'environment:' .github/workflows/ci.yml
```

**Correção.** Padronize em `Production` (com `P`), que é o que a integração da
Vercel cria, e apague o duplicado:

```bash
gh api -X DELETE repos/<owner>/<repo>/environments/production
```

**Evidência.** Verificado neste repositório: um environment criado com o nome
`dev` **permaneceu minúsculo** na listagem da API — o GitHub preserva o case
exatamente como recebido. Não há normalização em que se apoiar.

**Consequência de projeto:** o `dev` deste pipeline é minúsculo (nome nosso) e o
`Production` é maiúsculo (nome da Vercel). A inconsistência é feia e deliberada:
renomear o `Production` significaria brigar com a integração.

---

## 8. `Error: You defined "--token", but it's missing a value`

**Sintoma.** O job de deploy falha na chamada da CLI da Vercel com essa mensagem.
Ela sugere erro de sintaxe do comando, e não é.

**Causa.** O secret `VERCEL_TOKEN` **não existe no environment que aquele job
usa**. `${{ secrets.VERCEL_TOKEN }}` expandiu para string vazia, e a CLI recebeu
`--token=""`. Causas concretas, em ordem de frequência:

1. o secret foi gravado como secret de **repositório**, não de **environment**;
2. foi gravado em um environment só (`Production`) e o job que falhou é o outro
   (`dev`) — não há herança entre environments;
3. o nome do environment no workflow não corresponde a nenhum existente
   ([#7](#7-environment-production--production));
4. o job está num reusable workflow e o environment secret não resolveu
   ([#16](#16-o-gate-de-produção-pode-não-pausar)).

**Prova do diagnóstico.**

```bash
gh api repos/<owner>/<repo>/environments/dev/secrets        -q '.secrets[].name'
gh api repos/<owner>/<repo>/environments/Production/secrets -q '.secrets[].name'
# VERCEL_TOKEN precisa aparecer nos DOIS
```

**Correção.** Gravar o secret nos dois environments — pela UI ou por stdio,
[nunca por `--body`](./implementacao.md#b4-como-gravar-o-vercel_token):

```bash
printf '%s' "$TOKEN" | gh secret set VERCEL_TOKEN --env dev        --repo <owner>/<repo>
printf '%s' "$TOKEN" | gh secret set VERCEL_TOKEN --env Production --repo <owner>/<repo>
```

**Prevenção — incluída nos templates.** Um step de guarda transforma esse erro
obscuro numa mensagem acionável:

```bash
if [ -z "$VERCEL_TOKEN" ]; then
  echo "::error::secret VERCEL_TOKEN ausente no environment 'dev' (Settings → Environments → dev → Add secret)"
  exit 1
fi
```

O ganho não é cosmético: sem o guarda, o sintoma aponta para o comando errado.

---

## 9. O Release PR ficou immergeável

**Sintoma.** O Release PR foi criado corretamente, mas o botão de merge está
bloqueado: *"Required status check `Lint & Build` is expected"*. O check nunca
chega — nem depois de horas, nem com re-run.

**Causa.** PRs criados com o `GITHUB_TOKEN` **não disparam workflows**. É uma
proteção do GitHub contra loops de CI (um workflow que abre um PR que dispara o
mesmo workflow). Como o release-please usa o `GITHUB_TOKEN` por default, o Release
PR nasce sem nenhum check — e se o ruleset exige um check obrigatório, ele fica
travado **para sempre**. O pipeline inteiro para no primeiro release.

**Prova do diagnóstico.**

```bash
gh pr checks <numero-do-release-pr>
# → "no checks reported on the ... branch"

gh api repos/<owner>/<repo>/rulesets --jq \
  '.[] | .name as $n | ($n, (.id))' 
# depois, no ruleset relevante:
gh api repos/<owner>/<repo>/rulesets/<id> -q \
  '.rules[] | select(.type=="required_status_checks")'
```

**Correção (recomendada).** Não exija status check obrigatório na `main`. O código
do Release PR já foi validado quando cada PR de feature passou pelo check — o
Release PR só altera CHANGELOG, `package.json` e manifest.

**Correção alternativa**, se o check obrigatório for requisito organizacional:
passe um PAT ou token de GitHub App ao release-please. Um PR criado por
identidade diferente do `GITHUB_TOKEN` dispara workflows normalmente.

```yaml
- uses: googleapis/release-please-action@v5
  with:
    token: ${{ secrets.RELEASE_PLEASE_PAT }}
    config-file: release-please-config.json
    manifest-file: .release-please-manifest.json
```

Custo: mais um secret com escopo amplo para rotacionar e proteger. Vale se a
política exige; não vale "por segurança" genérica.

---

## 10. `actions/checkout` com `ref:` vazio

Este não é um erro — é o truque que faz um único job atender `push`,
`pull_request` e `workflow_dispatch`. Está aqui porque parece um bug quando você
o encontra pela primeira vez.

**Observação.** O workflow tem:

```yaml
- uses: actions/checkout@v7
  with:
    ref: ${{ inputs.ref }}
```

Em um `push`, o contexto `inputs` não existe e a expressão renderiza **string
vazia**. Parece que vai quebrar.

**Comportamento real.** `actions/checkout` trata `ref: ''` como "não especificado"
e cai no default: o ref do evento (o SHA do push, o merge ref do PR). Ou seja:

| Evento | `inputs.ref` | Commit checkoutado |
|---|---|---|
| `push` na `main` | `''` | o SHA do push |
| `pull_request` | `''` | o merge ref do PR |
| `workflow_dispatch` com `ref: v0.2.0` | `v0.2.0` | a tag `v0.2.0` |
| `workflow_dispatch` sem `ref` | `''` | topo da branch escolhida em *Use workflow from* |

**Por que importa.** É isso que permite não duplicar jobs por evento. No job de
produção o mesmo mecanismo aparece com fallback encadeado:

```yaml
ref: ${{ needs.release.outputs.sha || inputs.ref }}
```

Release → o SHA exato da tag. Dispatch → o ref informado (e `release` foi
skipado, então o output é vazio). Nunca ambíguo.

**Cuidado ao mexer:** trocar por `ref: ${{ inputs.ref || github.sha }}` parece
equivalente e **quebra os PRs** — em `pull_request`, `github.sha` é o merge
commit sintético, não o que você quer validar. Deixe vazio.

---

## 11. Não consigo limitar o token da Vercel a um projeto

**Sintoma.** Você procura, na UI e na API da Vercel, como criar um token com
acesso a um único projeto. Não encontra.

**Causa.** Não existe. **Tokens da Vercel são account-wide ou team-wide.** Um
token com escopo do team `acme-team` pode deployar, inspecionar e alterar
**qualquer** projeto do team.

**Prova do diagnóstico.**

```bash
# um token "de um projeto" lista todos os projetos do team
VERCEL_TOKEN=<token> vercel project ls
```

**Consequência de projeto — e é por isso que o pipeline é desenhado assim.** O
escopo que a Vercel não oferece, o GitHub oferece: o token vive num **environment
secret** protegido por required reviewer, não num secret de repositório.

| Onde o token está | Quem consegue usá-lo |
|---|---|
| secret de repositório | qualquer workflow do repo, inclusive de um PR malicioso |
| secret de organização | qualquer workflow de qualquer repo com acesso |
| **environment secret com required reviewer** | só um job que passou por aprovação humana |

Um token vazado dá acesso a todos os projetos do team — então o vazamento é
sistêmico, não local. Isso muda a economia da proteção: vale gastar o
environment secret e a aprovação.

**Mitigações complementares:**

- rotacionar o token periodicamente (Account Settings → Tokens → Revoke + criar);
- se algum projeto for sensível, colocá-lo em um **team separado** na Vercel, com
  token próprio — é o único isolamento real disponível;
- nunca ecoar o token em log: os templates passam via `env:` e a guarda testa só
  se está vazio.

---

## 12. Deploy Hook parou de responder depois de muitos disparos

**Sintoma.** Deploy Hooks funcionavam e, num dia de muitos merges, passaram a ser
ignorados ou a retornar erro.

**Causa.** A Vercel limita **60 disparos de Deploy Hook por hora, por projeto**.
Com CI ativo em 10+ projetos e retries, esse teto é alcançável — e o
comportamento no limite é confuso, porque o hook responde mas o deploy não
acontece.

**Correção.** Mais um motivo para não usar Deploy Hooks
([#6](#6-o-deploy-hook-de-dev-deployou-produção)). `vercel deploy` pela CLI não
está sujeito a esse limite específico.

**Se você ainda depende de hooks em algum lugar:** agrupe disparos com
`concurrency` no workflow, para que pushes em rajada gerem um deploy e não dez.
Os templates fazem isso:

```yaml
concurrency:
  group: vercel-dev
  cancel-in-progress: true   # staging é latest-wins
```

---

## 13. `secrets: inherit` não transporta environment secrets

**Sintoma.** Ao mover o pipeline para um reusable workflow, você adiciona
`secrets: inherit` no caller esperando que o `VERCEL_TOKEN` do environment
`Production` chegue lá. O job falha com
[#8](#8-error-you-defined---token-but-its-missing-a-value).

**Causa.** Duas limitações que se somam:

1. **`secrets: inherit` transporta apenas secrets de repositório e de
   organização.** Environment secrets não estão incluídos — eles são resolvidos
   no momento em que um *job* declara `environment:`, e o `inherit` acontece
   antes disso, na passagem caller → called.
2. **`on.workflow_call` não aceita a chave `environment`** no nível do workflow.
   Não há como o workflow chamado declarar "eu pertenço ao environment X" de
   forma global; só job por job.

**Prova do diagnóstico.**

```bash
gh api repos/<owner>/<repo>/actions/secrets              -q '.secrets[].name'  # repo
gh api repos/<owner>/<repo>/environments/Production/secrets -q '.secrets[].name'  # env
```

Se `VERCEL_TOKEN` aparece só na segunda lista, `secrets: inherit` não vai vê-lo.

**Correção — a que os templates usam.** Cada job do workflow chamado declara o
seu próprio `environment:`, e o secret é resolvido dali:

```yaml
jobs:
  deploy-production:
    environment:
      name: Production
      url: ${{ inputs.production-url }}
    steps:
      - env:
          VERCEL_TOKEN: ${{ secrets.VERCEL_TOKEN }}   # resolvido pelo environment do job
```

Esta é exatamente a mecânica que
[implementacao.md §7](./implementacao.md#7-️-validação-obrigatória-no-projeto-piloto)
manda validar no projeto piloto — e o fallback documentado lá é o caminho se
falhar. Note que o fallback tem custo real: um job com `uses:` não aceita
`environment:`, então passar o token pelo caller obriga o token a existir como
secret de **repositório**.

---

## 17. O CHANGELOG tem a mesma mudança duas vezes

**Sintoma.** Uma única correção aparece **duas vezes** na mesma seção do
CHANGELOG, com o mesmo texto e SHAs diferentes:

```markdown
### Bug Fixes

* fixing ci for dev environment ([32f8ebb](...))
* fixing ci for dev environment ([f53bf27](...))
```

E a versão pode ter sido bumpada a mais do que devia, porque a mudança foi
contada duas vezes.

**Causa.** O PR foi mergeado com **merge commit**, e o release-please conta os
dois lados dele:

1. o `mergeCommitsGraphQL` percorre o histórico da branch alvo com o
   `history()` do GraphQL, que **atravessa os dois pais** do merge commit — o
   commit original da branch entra na contagem;
2. o corpo default que o GitHub gera para o merge commit carrega o **título do
   PR** (`Merge pull request #N from ...` no assunto, o título do PR no corpo).
   Se o título é Conventional Commit, a mensagem do merge commit **também**
   parseia.

Resultado: duas mensagens válidas para uma mudança só.

**Prova do diagnóstico.**

```bash
# o commit duplicado tem DOIS pais? então é merge commit
git log -1 --format='%h %p %s' <sha>
# → 32f8ebb cdff55e f53bf27 Merge pull request #4 from ...
#            ^^^^^^^^^^^^^^^ dois pais

# e o corpo carrega o título do PR, que parseia como Conventional Commit
git log -1 --format='%B' <sha>
# → Merge pull request #4 from felipereducino/fix/ci-dev-environment
# →
# → fix: fixing ci for dev environment
```

**Correção.** Não é configurável no release-please — é *won't fix* upstream. A
[issue #2476](https://github.com/googleapis/release-please/issues/2476) pediu
exatamente esse tratamento e foi fechada por `chingor13`: *"We recommend using
squash-merge and do not have current plans to attempt to handle merge commits"*.

A correção é no gate de merge: **não permita merge commit**. Nos dois níveis,
porque são gates independentes:

```bash
# settings do repositório: quais botões existem
gh api -X PATCH "repos/$REPO" \
  -F allow_rebase_merge=true -F allow_squash_merge=false -F allow_merge_commit=false

# ruleset: o que é aceito
# → "allowed_merge_methods": ["rebase"]
```

Ver [implementacao.md B.2](./implementacao.md#b2-configuração-no-github) → item
#6, e o [Teste 0](./implementacao.md#teste-0--os-gates-de-merge-estão-como-devem).

**Se o histórico já está sujo:** não reescreva a `main`. As entradas duplicadas
são cosméticas no CHANGELOG já publicado; edite o texto no **próximo Release
PR** se incomodar, e siga.

**Evidência.** Neste repositório: `CHANGELOG.md` da `v0.1.1` traz duas entradas
idênticas para `fixing ci for dev environment` — `32f8ebb` (o merge commit do PR
#4) e `f53bf27` (o commit da branch). Os PRs #1–#5 foram mergeados com merge
commit, antes de o ruleset existir.

---

## 18. Mergeei com rebase e o CHANGELOG ficou cheio de commit intermediário

**Sintoma.** Depois de mergear um PR com rebase, o CHANGELOG proposto traz
linhas que não deveriam existir para o usuário final:

```markdown
### Bug Fixes

* corrige o commit anterior (...)
* ajusta lint depois do review (...)
* corrige typo (...)
```

Um bug que nunca chegou a existir na `main` está documentado como se tivesse
existido.

**Causa.** **Não é bug — é o comportamento correto sob rebase.** O rebase
preserva cada commit do PR, e o release-please gera **uma entrada de CHANGELOG
por commit** com tipo visível. Sob squash havia uma linha por PR porque havia um
commit por PR; a granularidade mudou junto com a estratégia de merge.

O que mudou não é o release-please: é **onde mora a disciplina**. Sai "acerte o
título do PR", entra "acerte cada mensagem de commit — e não deixe ruído no
histórico".

**Prova do diagnóstico.**

```bash
# o que o release-please vai ler deste PR
git log --oneline main..HEAD --pretty=%s
```

Se a lista tem mensagens que você não assinaria num CHANGELOG lido por outra
pessoa, o problema está aí — e ainda dá tempo.

**Correção.** Limpar a branch **antes** do merge:

```bash
git commit --fixup <sha-do-commit-alvo>   # marca a correção
git rebase -i --autosquash main           # ordena e aplica os fixup
git push --force-with-lease
```

Ou `git rebase -i main` direto, usando `reword` para corrigir mensagens,
`fixup`/`squash` para juntar e `drop` para remover. Receita completa em
[tutorial-devs.md §4.4](./tutorial-devs.md#44-higiene-de-commits--limpe-antes-de-mergear).

Reescrever a **sua branch** é seguro; a `main` é protegida por `non_fast_forward`
e não aceita force-push.

**⚠️ `BEGIN_COMMIT_OVERRIDE` não resolve isso.** É o reflexo natural — usar o
override no corpo de um commit para ditar o que vai ao CHANGELOG. Sob rebase ele
é aplicado **uma vez por commit**, não uma vez por PR: você não consolida N
commits numa entrada, só troca o texto de cada uma. A
[issue #2355](https://github.com/googleapis/release-please/issues/2355) trata
disso e também está sem plano de correção. Este pipeline **não** usa o override —
a nota existe para ninguém o adotar depois achando que resolve.

---

# Parte II — introduzidas pela centralização

> Estas três **não foram exercitadas** na validação, que rodou com o workflow
> monolítico dentro do próprio projeto. São consequências documentadas do modelo
> de reusable workflow, derivadas da documentação do GitHub. Confirme-as no
> projeto piloto.

## 14. `workflow was not found`

**Sintoma.** O caller falha imediatamente, antes de qualquer job:

```
error parsing called workflow ".github/workflows/ci.yml"
-> acme/ci-workflows/.github/workflows/vercel-release.yml@v1:
   workflow was not found.
```

**Causa provável, em ordem.**

1. O repo central é **privado** e não liberou acesso — a mensagem é a mesma de
   "arquivo não existe", o que faz perder tempo conferindo o caminho.
2. O ref não existe (a tag `v1` não foi criada, ou não foi pushada).
3. O caminho está errado: tem que ser
   `<owner>/<repo>/.github/workflows/<arquivo>@<ref>`, com o `.github/workflows/`
   explícito.

**Prova do diagnóstico.**

```bash
# 1. o acesso está liberado?
gh api repos/acme/ci-workflows/actions/permissions/access -q .access_level
# esperado: "organization" (ou "user" em conta pessoal)

# 2. o ref existe?
gh api repos/acme/ci-workflows/git/refs/tags/v1 -q .object.sha

# 3. o arquivo existe nesse ref?
gh api "repos/acme/ci-workflows/contents/.github/workflows/vercel-release.yml?ref=v1" -q .name
```

**Correção.** Ver
[implementacao.md A.2](./implementacao.md#a2-liberar-acesso-ao-repo-central):

```bash
gh api -X PUT repos/acme/ci-workflows/actions/permissions/access \
  -f access_level=organization
```

---

## 15. `Resource not accessible by integration` no job `release`

**Sintoma.** O `validate` passa, mas o job `release` falha ao tentar abrir o
Release PR ou criar a tag, com erro 403.

**Causa.** Dentro de um mesmo workflow, `permissions` no nível do job
**substitui** o default e pode elevá-lo. **Atravessando a fronteira do
`workflow_call`, não:** o workflow chamado só consegue **restringir** o que o
caller concedeu. Se o caller não declara `contents: write`, o job `release` do
workflow central declara `contents: write` e recebe... `read`.

É contra-intuitivo justamente porque o mesmo YAML funcionava quando estava dentro
do projeto.

**Prova do diagnóstico.**

```bash
# no log do run, o bloco inicial de cada job lista as permissões concedidas
gh run view <run-id> --job "Release" --log | head -30 | grep -i -A10 'token permissions'
```

Se aparece `contents: read` onde o YAML pede `write`, é o teto do caller.

**Correção.** No caller, no job que chama:

```yaml
jobs:
  pipeline:
    uses: acme/ci-workflows/.github/workflows/vercel-release.yml@v1
    permissions:
      contents: write
      pull-requests: write
      issues: write
```

Já está em [`templates/projeto-ci.yml`](./templates/projeto-ci.yml). O workflow
central mantém `permissions: contents: read` no topo e eleva **apenas** no job
`release` — o teto do caller é generoso, o uso é mínimo.

**Não confundir** com o setting do repositório (Settings → Actions → General →
Workflow permissions). Aquele define o *default* quando o workflow não declara
nada, e pode continuar em **Read**: um `permissions:` explícito o sobrepõe.

---

## 16. O gate de produção pode não pausar

**Sintoma potencial.** O deploy de produção acontece **sem** pausar em
`Waiting for review`, mesmo com required reviewers configurados no environment
`Production` do projeto.

**Causa possível.** A documentação do GitHub diz que *"if you include
`environment` in the reusable workflow at the job level, the environment secret
will be used"* — mas **não declara em qual repositório o environment é
resolvido**: o do caller (o projeto) ou o do workflow chamado (o repo central).
A [issue actions/runner#1490](https://github.com/actions/runner/issues/1490),
que pedia esse esclarecimento, foi fechada como *not planned* sem resposta
oficial.

Se a resolução acontecesse no repo central, o `environment: Production` procuraria
reviewers e secrets em `acme/ci-workflows`, que não os tem — e o resultado seria
um deploy de produção sem aprovação. **Silenciosamente**, porque um environment
inexistente ou sem proteções não gera erro: só não pausa.

**Prova do diagnóstico.**

```bash
# o deployment está pendente no repo do PROJETO?
gh api repos/acme/loja-web/actions/runs/<run-id>/pending_deployments \
  -q '.[] | {environment: .environment.name,
             reviewers: [.reviewers[].reviewer.login // .reviewers[].reviewer.slug]}'
```

Esperado: o environment `Production` com os reviewers do projeto. Lista vazia com
o job já em execução = o gate não pegou.

**Correção / mitigação.** É a
[validação obrigatória no projeto piloto](./implementacao.md#7-️-validação-obrigatória-no-projeto-piloto).
Rode-a antes de replicar nos outros projetos. Se falhar, o fallback documentado é
passar o token via `secrets:` no caller, mantendo o `environment:` no job chamado.

**Por que isso é o item mais importante deste documento.** Todos os outros erros
se anunciam: o job fica vermelho, o PR trava, a tag sai errada. Este falha
**silenciosamente e no sentido inseguro** — produção deployada sem revisão, com o
run verde. Não é um item para confiar na documentação: é um item para testar.

---

## Rastreabilidade

| # | Tipo de evidência | Referência |
|---|---|---|
| 1 | histórico git | tag `v0.1.0` ausente no remoto + `CHANGELOG.md` comparando de `v0.1.0`; branch `release-please--branches--main--components--<projeto>` (merge `bf88338`) |
| 2 | log de run + fonte | `No user facing commits found` no job `Release`; commit `ec84883` (`hello world`); `release-please/src/strategies/base.ts` (~L331, v17) |
| 3 | histórico git + config | commit `bee4981` (`hotfix: fixing readme file`) aparece na seção **Hotfixes** do `CHANGELOG.md` da `v0.2.1` só após declarar o tipo; `filterCommits` do release-please |
| 4 | fonte do release-please | semântica de substituição de `changelog-sections` (não é merge com o default) |
| 5 | schema da Vercel | `vercel.json`: `github.enabled` vs `git.deploymentEnabled` |
| 6 | saída de comando | `vercel deploy-hooks list` → objetos sem campo de target |
| 7 | saída da API do GitHub | `GET /repos/{o}/{r}/environments` → environment criado como `dev` permanece minúsculo |
| 8 | log de run | `Error: You defined "--token", but it's missing a value` com secret ausente no environment |
| 9 | comportamento do GitHub | PRs do `GITHUB_TOKEN` não disparam workflows (proteção contra loop de CI) |
| 10 | comportamento da action | `actions/checkout` trata `ref: ''` como não-especificado |
| 11 | saída de comando | token de team lista todos os projetos em `vercel project ls` |
| 12 | limite documentado da Vercel | 60 disparos de Deploy Hook por hora por projeto |
| 13 | doc do GitHub | `secrets: inherit` cobre repo/org; `on.workflow_call` não aceita `environment` |
| 14–16 | doc do GitHub + issue | `actions/runner#1490` (fechada como *not planned*); regras de permissão em `workflow_call` — **não exercitadas na validação** |
| 17 | histórico git + issue | `CHANGELOG.md` da `v0.1.1`: duas entradas para `fixing ci for dev environment` (`32f8ebb` merge commit, `f53bf27` commit da branch); `git log -1 --format='%B' 32f8ebb` mostra o título do PR no corpo; [release-please#2476](https://github.com/googleapis/release-please/issues/2476) fechada como *won't fix* |
| 18 | fonte do release-please + issue | `release-please/src/github.ts`: `mergeCommitsGraphQL` percorre `history()` commit a commit e usa `graphCommit.message`; guard `mergeCommitCount[oid] === 1` para PRs rebase-merged; [release-please#2355](https://github.com/googleapis/release-please/issues/2355) (`BEGIN_COMMIT_OVERRIDE` por commit) |
