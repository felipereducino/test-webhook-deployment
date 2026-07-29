# DOC 2 — Tutorial: trabalhando neste pipeline

Para quem **desenvolve** no projeto. Você não precisa entender de CI para usar
isso — precisa acertar a mensagem dos seus commits.

Se você vai *instalar* o pipeline em um projeto novo, leia a
[implementação](./implementacao.md).

---

## Sumário

- [1. O modelo mental em três frases](#1-o-modelo-mental-em-três-frases)
- [2. Conventional Commits — a tabela que decide a versão](#2-conventional-commits--a-tabela-que-decide-a-versão)
- [3. 🚨 A regra que mais gera confusão](#3--a-regra-que-mais-gera-confusão)
- [4. Fluxo normal, passo a passo](#4-fluxo-normal-passo-a-passo)
  - [4.4 Higiene de commits — limpe antes de mergear](#44-higiene-de-commits--limpe-antes-de-mergear)
- [5. Hotfix — o jeito certo e o jeito que quebra](#5-hotfix--o-jeito-certo-e-o-jeito-que-quebra)
- [6. Rollback — duas ferramentas, critérios diferentes](#6-rollback--duas-ferramentas-critérios-diferentes)
- [7. Deploy manual / re-deploy](#7-deploy-manual--re-deploy)
- [8. FAQ](#8-faq)
- [9. Glossário](#9-glossário)

---

## 1. O modelo mental em três frases

1. **Só existe a `main`.** Não há `develop`, `staging` nem `release/*`. Sua branch
   de feature nasce da `main` e morre no merge.
2. **Mergear na `main` não publica em produção — publica em `dev`.** O `dev` é o
   ambiente onde o time e o QA olham o que foi integrado.
3. **Produção só recebe código quando alguém mergeia um Release PR e um segundo
   colega aprova o deploy.** São dois atos deliberados, por duas pessoas.

Ou, em uma frase: **"está na `main`" não quer dizer "está no ar"**.

---

## 2. Conventional Commits — a tabela que decide a versão

O prefixo da mensagem de commit decide, sozinho, se sai versão nova e em que
seção do CHANGELOG a mudança aparece.

| Você escreve | Versão | CHANGELOG |
|---|---|---|
| `feat: ...` | **minor** (0.2.1 → 0.3.0) | Features |
| `fix: ...` | **patch** (0.2.1 → 0.2.2) | Bug Fixes |
| `hotfix: ...` | **patch** | Hotfixes |
| `chore: ...` | **patch** | Miscellaneous Chores |
| `perf: ...` | **patch** | Performance Improvements |
| `revert: ...` | **patch** | Reverts |
| `docs:` `style:` `refactor:` `test:` `build:` `ci:` | **nenhuma** | não aparece |
| `feat!: ...` ou rodapé `BREAKING CHANGE:` | **major** (0.2.1 → 1.0.0) | ⚠ Breaking Changes |

Exemplos válidos:

```
feat: adiciona filtro por categoria no catálogo
fix: corrige cálculo de frete para CEP do Norte
feat(checkout): aceita PIX
hotfix: remove chave de API exposta no bundle
feat!: remove o endpoint /v1/orders
```

Breaking change com rodapé (preferível a `!` quando precisa explicar):

```
feat: nova assinatura do serviço de pagamento

BREAKING CHANGE: PaymentService.charge() agora exige o campo `idempotencyKey`.
Chamadas antigas passam a lançar ValidationError.
```

**Um PR com vários commits `feat:` e `fix:` gera uma única versão** — a maior
entre elas. Cinco `feat:` seguidos viram um único minor, não cinco.

**Mas o CHANGELOG recebe uma linha por commit.** Versão e CHANGELOG são duas
contas diferentes, e é fácil confundi-las:

| | Como é calculado |
|---|---|
| **a versão** | agregada: o maior bump entre todos os commits do intervalo |
| **o CHANGELOG** | granular: **uma entrada para cada commit** com tipo visível |

Cinco `feat:` num PR = um minor e **cinco linhas** em Features. É por isso que
[§4.4](#44-higiene-de-commits--limpe-antes-de-mergear) existe.

**`feat!:` e `BREAKING CHANGE:` precisam estar em um commit.** No título do PR
são ignorados — o release-please nunca lê título de PR
([§3](#3--a-regra-que-mais-gera-confusão)). Se o breaking change nasceu no meio
do PR, use `git commit --amend` ou `git rebase -i` para colocá-lo na mensagem do
commit certo antes de mergear.

**`docs:` e amigos são invisíveis de propósito.** São mudanças reais no
repositório, mas não mudam o que roda em produção, então não justificam versão
nova. Se você quer que a mudança apareça no CHANGELOG, ela provavelmente é
`fix:` ou `chore:`.

---

## 3. 🚨 A regra que mais gera confusão

> **Cada mensagem de commit conta.** O release-please percorre os commits que
> entraram na `main` e lê a mensagem de **cada um**. O **título do PR** e o
> **nome da branch** são irrelevantes.

O merge aqui é **rebase**: os seus commits entram na `main` como estavam, um a
um. Nada é colapsado, nada é reescrito, e não existe um "commit do merge" cuja
mensagem venha do título do PR.

O que isso significa na prática — a tabela é **por commit**, não por PR:

| Mensagem do commit | Resultado |
|---|---|
| `Novo carrinho` | ❌ **invisível** — nenhuma versão, nada no CHANGELOG |
| `feat: novo carrinho` | ✅ minor + linha em Features |
| `fix: corrige total do carrinho` | ✅ patch + linha em Bug Fixes |
| `docs: atualiza README` | ⚪ nenhuma versão, mas conta como mudança válida |
| `wip` / `ajustes` / `pr feedback` | ❌ invisível |

E, por consequência:

| Situação | Resultado |
|---|---|
| PR com título `feat: x`, commits sem prefixo | ❌ **nenhuma release** — o título não é lido |
| PR com título `Melhorias`, commits `feat:` e `fix:` | ✅ minor, com as duas linhas no CHANGELOG |
| PR com 3 `feat:` + 2 `wip` | ✅ minor, 3 linhas em Features; os `wip` somem |

**Caso real deste pipeline:** uma branch chamada `feat/hello-world`, com o commit
`hello world`, foi mergeada. A branch tinha `feat/` no nome, o autor esperava um
minor. O release-please respondeu:

```
No user facing commits found since <sha> - skipping release
```

Nenhuma versão nasceu. A mensagem de commit era `hello world` — sem prefixo, sem
tipo, invisível.

**Como não errar:**

- Escreva **toda** mensagem de commit em formato Conventional Commit, desde o
  primeiro `git commit`. Não existe mais o conserto tardio de "arrumo no título
  do PR na hora de mergear".
- O check **`Conventional Commits`** roda em todo PR e aponta, com annotation, o
  commit que não passou. Ele é o seu aviso — trate vermelho como bloqueio,
  mesmo o GitHub não travando o botão de merge ([§8](#8-faq)).
- Ainda dá para consertar **antes** do merge, e é barato:
  `git rebase -i` / `git commit --amend` ([§4.4](#44-higiene-de-commits--limpe-antes-de-mergear)).
- Se errou e já mergeou: não tente reescrever o histórico da `main`. Faça um
  commit vazio com o tipo correto, ou aguarde o próximo PR de verdade —
  o release-please acumula.

  ```bash
  # última alternativa, quando a release precisa sair agora
  git commit --allow-empty -m "fix: publica correção do carrinho"
  ```

---

## 4. Fluxo normal, passo a passo

### 4.1 Comece da `main` atualizada

```bash
git switch main
git pull
git switch -c feat/filtro-categoria
```

### 4.2 Trabalhe e commite

```bash
# ... código ...
git add -A
git commit -m "feat: adiciona filtro por categoria no catálogo"
git push -u origin feat/filtro-categoria
```

### 4.3 Abra o PR

```bash
gh pr create --title "feat: adiciona filtro por categoria no catálogo" --body "..."
```

O título é para os humanos — ele não entra em nenhuma conta de versão. Um título
descritivo continua sendo boa prática; só não é ele que o release-please lê.

**O que acontece:** em ~1 min aparecem os checks `Lint & Build` e
`Conventional Commits`; em ~2 min o bot da Vercel comenta a URL do **Preview**.
Essa URL é uma instância completa da aplicação com o seu código — mande para quem
vai revisar.

```bash
gh pr checks --watch
```

### 4.4 Higiene de commits — limpe antes de mergear

Esta é a etapa que o rebase introduz, e não existe atalho: **o que estiver no seu
histórico vai para o CHANGELOG**. Um `fix: corrige o commit anterior` documenta
para o usuário final um bug que nunca chegou a existir na `main`.

Antes de pedir o merge, olhe o que você está mandando:

```bash
git log --oneline main..HEAD --pretty=%s
```

Três ferramentas, em ordem de frequência de uso:

```bash
# 1. errou a mensagem do último commit
git commit --amend -m "feat: adiciona filtro por categoria no catálogo"

# 2. correção de review que pertence a um commit anterior
git commit --fixup <sha-do-commit-alvo>
git rebase -i --autosquash main       # o --autosquash já ordena e marca os fixup

# 3. faxina geral: reordenar, juntar, reescrever mensagens
git rebase -i main
```

No editor do `rebase -i`, os verbos que resolvem quase tudo:

| Verbo | Uso |
|---|---|
| `reword` | manter o commit, corrigir só a mensagem |
| `squash` / `fixup` | juntar no commit de cima (`fixup` descarta a mensagem) |
| `drop` | remover um commit que não deveria existir |

Depois: `git push --force-with-lease` (nunca `--force` seco — o
`--force-with-lease` aborta se alguém tiver pushado na sua branch nesse meio
tempo).

**Critério prático:** cada commit que sobrar tem que ser uma linha que você
assinaria no CHANGELOG lido por outra pessoa. Se não for, junte ou remova.

Reescrever a **sua branch** é seguro e esperado. Reescrever a **`main`** é
proibido — o ruleset bloqueia force-push lá.

### 4.5 Mergeie (rebase)

```bash
gh pr merge --rebase --delete-branch
```

Os seus commits entram na `main` **um a um**, com as mensagens que você
escreveu. Não há colapso e não há commit de merge.

**O que acontece na `main`:**

| Em | O quê |
|---|---|
| ~1 min | `Lint & Build` roda de novo, agora na `main` |
| ~3 min | **`dev` atualizado** — a URL fica no *step summary* do run |
| ~3 min | o **Release PR** é aberto ou atualizado: `chore(main): release 0.3.0` |

Produção **não** mudou. Nada foi ao ar ainda.

### 4.6 Olhe o `dev`

```bash
gh run list --limit 1
gh run view --web    # a URL do dev está no step summary
```

Valide ali. É o último ambiente antes de produção.

### 4.7 Quando for hora de publicar: mergeie o Release PR

O Release PR fica aberto acumulando mudanças. Ele já traz `CHANGELOG.md`,
`package.json` e `.release-please-manifest.json` atualizados — **não edite nada
nele à mão**.

```bash
gh pr list --search "chore(main): release"
gh pr view <numero>            # confira o CHANGELOG proposto
gh pr merge <numero> --rebase
```

O Release PR tem **um único commit**, então o rebase produz exatamente um commit
novo na `main` — é nele que a tag nasce, sem ambiguidade.

**O que acontece:**

1. a tag `v0.3.0` é criada no commit do merge;
2. um GitHub Release é publicado com o corpo do CHANGELOG;
3. o job `Deploy to Vercel Production` entra em **`Waiting for review`**;
4. o time de reviewers recebe notificação.

### 4.8 Um colega aprova

Actions → o run → `Review deployments` → marcar `Production` → **Approve and
deploy**.

**Você não consegue aprovar o seu próprio.** É intencional (ver
[FAQ](#8-faq)).

Aprovado, o deploy roda em ~2–4 min e `https://loja.acme.com` passa a servir a
`v0.3.0`. O *step summary* do run registra a tag, o commit e a URL do deployment.

### 4.9 Confira

```bash
git fetch --tags
git tag --sort=-creatordate | head -1     # v0.3.0
gh release view v0.3.0
```

---

## 5. Hotfix — o jeito certo e o jeito que quebra

### ✅ O jeito certo

Como a `main` é sempre publicável, **hotfix é o fluxo normal com pressa**:

```bash
git switch main && git pull
git switch -c hotfix/chave-exposta

# ... corrige ...
git commit -am "hotfix: remove chave de API exposta no bundle"
git push -u origin hotfix/chave-exposta

gh pr create --title "hotfix: remove chave de API exposta no bundle" --fill
gh pr checks --watch
gh pr merge --rebase --delete-branch

# a diferença: mergeie o Release PR AGORA, sem esperar acumular
gh pr list --search "chore(main): release"
gh pr merge <numero> --rebase

# e chame alguém para aprovar imediatamente
```

Tempo total: o que o build levar, mais o tempo de a segunda pessoa clicar. Não
existe caminho mais curto — e não *deveria* existir: o gate é o ponto.

### ❌ O jeito que quebra: hotfix a partir de uma tag antiga

Parece razoável e é o erro mais caro deste pipeline:

```bash
# ❌ NÃO FAÇA ISSO sem ler a seção seguinte
git switch -c hotfix/algo v0.1.1
git commit -am "hotfix: corrige algo"
# ... deploy dessa branch em produção
```

**Caso real deste repositório.** Uma branch de hotfix foi criada a partir da tag
`v0.1.1` e deployada em produção. A `main` já estava em `v0.2.0`, com cinco
features mergeadas. Resultado: produção passou a rodar `v0.1.1 + o fix`, **sem as
cinco features da `v0.2.0`** — um rollback silencioso de uma versão inteira,
disfarçado de correção.

**Detecção:**

```bash
# a branch de hotfix é ancestral da main? se não for, ela DIVERGIU
git merge-base --is-ancestor hotfix/algo main && echo "ok" || echo "DIVERGIU"

# o que produção perdeu:
git log --oneline v0.1.1..main
```

No caso real, `git merge-base --is-ancestor` confirmou que a branch **não** era
ancestral da `main`: o fix existia num histórico paralelo, que nunca voltaria
para a `main` sozinho.

**Sintomas de que isso aconteceu:**

- funcionalidades que estavam no ar "desapareceram" depois de um hotfix;
- a versão em produção é menor que a última tag do repositório;
- o commit do hotfix não aparece em `git log main`.

**Reconciliação:**

```bash
# 1. traga o fix para a main como um commit normal
git switch main && git pull
git cherry-pick <sha-do-hotfix>
git commit --amend -m "hotfix: corrige algo"   # garanta o prefixo Conventional
git push

# 2. mergeie o Release PR resultante → nasce a tag que contém main + fix
# 3. aprove o deploy: produção volta a ter TODAS as features, com o fix

# 4. confirme que nada ficou para trás
git log --oneline <tag-antiga>..HEAD
```

### Quando o hotfix a partir da tag é legítimo

Quando a `main` realmente não pode ir a produção — por exemplo, ela já contém uma
migração de banco não aplicada, ou uma feature acordada para outra data.

Nesse caso o hotfix a partir da tag é a decisão correta, mas exige um **plano de
reconciliação escrito antes do deploy**, respondendo:

1. Qual é o SHA da tag base, e o que exatamente a `main` tem além dela?
   (`git log --oneline <tag>..main`)
2. Como o fix volta para a `main` depois? (cherry-pick por quem, quando)
3. Quem confirma que a próxima release contém o fix?
4. Se o deploy da `main` acontecer antes da reconciliação, o fix é perdido —
   quem está avisado disso?

Sem essas quatro respostas, você não está fazendo hotfix: está fazendo um
rollback acidental.

---

## 6. Rollback — duas ferramentas, critérios diferentes

| Método | Rebuilda? | Velocidade | Rastro |
|---|---|---|---|
| **Vercel → Instant Rollback** | não (reusa o build) | segundos | só na Vercel |
| **`workflow_dispatch` com `ref: vX.Y.Z`** | sim | minutos | GitHub Deployments + aprovação |

### Instant Rollback — para estancar

Vercel → Project → Deployments → o deployment bom anterior → `⋯` → **Instant
Rollback**.

Use quando produção está quebrada agora e cada minuto custa. É instantâneo porque
não rebuilda: apenas reaponta o domínio para um build que já existe.

**Custo:** o GitHub não sabe. O environment `Production` continua mostrando a
versão nova como "deployed", e o próximo deploy pela pipeline sobrescreve o
rollback sem aviso. É uma medida temporária — sempre seguida por uma correção de
verdade ou por um dispatch.

### `workflow_dispatch` — quando precisa ficar auditável

```bash
gh workflow run ci.yml --ref main -f ref=v0.2.0
gh run watch
```

Rebuilda a `v0.2.0` e a publica pelo caminho normal — inclusive passando pela
aprovação. Mais lento, e é exatamente por isso que serve: fica registrado nos
GitHub Deployments, com quem aprovou e quando.

**Critério de escolha:** Instant Rollback para parar o sangramento; dispatch
quando o estado precisa ficar auditável e o environment do GitHub precisa
refletir a realidade. Em incidente sério, os dois: Instant Rollback primeiro,
dispatch depois.

---

## 7. Deploy manual / re-deploy

Actions → **CI** → **Run workflow**:

| Campo | Valor |
|---|---|
| `Use workflow from` | `main` (não muda o que é deployado) |
| `ref` | tag, branch ou SHA. **Vazio = topo da branch escolhida** |

Ou pela CLI:

```bash
gh workflow run ci.yml --ref main -f ref=v0.2.0        # uma release antiga
gh workflow run ci.yml --ref main -f ref=a1b2c3d       # um commit específico
gh workflow run ci.yml --ref main                      # topo da main
```

O que acontece: `validate` roda no código do `ref`, `release` é **skipado** (não
é um push na `main`), e `deploy-production` **continua passando pela aprovação**.
O dispatch não é um atalho para pular o gate — é um atalho para escolher *o que*
vai passar por ele.

---

## 8. FAQ

### "Mergeei na `main` e não saiu release nenhuma"

Em ordem de frequência:

1. **Nenhum commit do intervalo era Conventional Commit.** Não basta olhar o
   último: sob rebase todos os commits entram, e o release-please lê o intervalo
   inteiro desde a última tag.

   ```bash
   git log --oneline "$(git describe --tags --abbrev=0)"..main --pretty=%s
   ```

   Se nenhuma linha começa com `feat:`/`fix:`/`chore:`/…, o release-please
   ignora todas. Ver [§3](#3--a-regra-que-mais-gera-confusão).
2. **O tipo não gera versão.** `docs:`, `style:`, `refactor:`, `test:`,
   `build:` e `ci:` são invisíveis de propósito. Ver [§2](#2-conventional-commits--a-tabela-que-decide-a-versão).
3. **O Release PR já existia e foi só atualizado.** Não sai PR novo — o existente
   ganha um commit. `gh pr list --search "chore(main): release"`.

Diagnóstico definitivo:

```bash
gh run list --limit 1
gh run view --job "Release" --log | grep -i "release\|commits found"
```

### "Saiu a release mas produção não mudou"

O job está parado esperando aprovação. Ele **não** avisa em voz alta.

```bash
gh run list --limit 3
# procure por "Deploy to Vercel Production" com status "waiting"
```

Actions → o run → `Review deployments` → Approve. Precisa ser **outra pessoa**,
não quem mergeou.

### "Posso commitar direto na `main`?"

Não. O ruleset da `main` exige PR e não tem bypass — nem para admin. O push é
rejeitado com `Changes must be made through a pull request`.

Isso é deliberado: o histórico da `main` é a fonte do versionamento. Um commit
direto sem prefixo Conventional Commit quebra a contabilidade das versões.

### "Meu PR não tem Preview"

- `deploymentEnabled` é configurado **por branch** no `vercel.json`. O
  `main: false` desliga apenas a `main` — branches de feature continuam gerando
  Preview. Se nenhuma branch gera, confira o `vercel.json`.
- **PR de fork** não recebe Preview: os secrets da Vercel não são expostos para
  forks. Trabalhe em branches do próprio repositório.
- O build do Preview pode ter falhado por outra razão — olhe o log na Vercel, não
  no GitHub.

### "Preciso editar `package.json` ou `CHANGELOG.md` na mão?"

**Nunca.** O Release PR faz os dois, mais o
`.release-please-manifest.json`. Editar à mão dessincroniza o manifest e faz a
próxima versão sair errada.

Se precisa corrigir o texto de uma entrada do CHANGELOG, edite no **Release PR**
antes de mergear — ali é seguro.

### "Aprovei meu próprio deploy e o GitHub não deixou"

É intencional. O environment `Production` tem `prevent_self_review: true`: quem
disparou o deploy não pode aprová-lo. Sem isso, "required reviewer" não exigiria
ninguém — quem mergeia o Release PR aprovaria a si mesmo, e o gate seria
decorativo.

Chame alguém do time de reviewers.

### "O check `Conventional Commits` está vermelho e o merge não travou"

É esperado, e não é permissão para mergear.

O check **não é obrigatório** por uma razão técnica: PRs criados pelo
`GITHUB_TOKEN` não disparam workflows, então o Release PR nunca receberia o check
e ficaria immergeável para sempre. Tornar o check obrigatório travaria o
pipeline no primeiro release.

Então quem trava é **o reviewer**, não o GitHub. Mergear com esse check vermelho
significa mandar para a `main` um commit que não vai virar nem versão nem linha
de CHANGELOG — e a `main` não se reescreve depois.

Abra as annotations do check: elas nomeiam o commit e a regra que ele violou.
Conserte com `git rebase -i` ([§4.4](#44-higiene-de-commits--limpe-antes-de-mergear))
e dê `git push --force-with-lease`.

### "Os checks não aparecem no Release PR"

Correto e esperado, e vale para `Lint & Build` e `Conventional Commits`. PRs
criados pelo `GITHUB_TOKEN` não disparam workflows — proteção do GitHub contra
loops de CI. É por isso que o projeto não tem status check obrigatório: o Release
PR ficaria immergeável para sempre.

O código do Release PR já foi validado quando cada PR de feature passou, e o
único commit dele (`chore(main): release X.Y.Z`) é gerado pelo release-please
já em formato Conventional Commit.

### "Posso ter duas releases ao mesmo tempo?"

Não. O job de produção usa `concurrency: vercel-production` com
`cancel-in-progress: false`: um segundo deploy espera o primeiro terminar em vez
de cancelá-lo. Já o `dev` usa `cancel-in-progress: true` — lá o último push
ganha.

### "Como sei qual versão está em produção agora?"

```bash
gh api repos/acme/loja-web/deployments \
  --jq '[.[] | select(.environment=="Production")][0] | {ref, sha, created_at}'
```

Ou pelo GitHub: Code → o painel **Environments** na barra lateral direita.

---

## 9. Glossário

| Termo | O que é |
|---|---|
| **Release PR** | PR aberto automaticamente pelo release-please, chamado `chore(main): release X.Y.Z`. Contém CHANGELOG, `package.json` e manifest atualizados. Mergear = decidir publicar. |
| **tag** | Ponteiro imutável para um commit, no formato `vX.Y.Z`. É o que define uma versão. Produção sempre roda o commit de uma tag. |
| **environment** (GitHub) | Alvo nomeado de deploy (`dev`, `Production`) que carrega secrets e regras de proteção. É onde vive o required reviewer e o `VERCEL_TOKEN`. |
| **target** (Vercel) | Alvo de deploy do lado da Vercel: `production`, `preview` ou um custom (`dev`). Conceito diferente de *environment* do GitHub, apesar do nome parecido. |
| **Preview** | Deploy automático e efêmero por branch/PR. Serve para revisar antes do merge. |
| **`dev`** | Custom environment da Vercel, tipo Preview, que acompanha a `main`. Reflete tudo que foi integrado e ainda não publicado. |
| **promotion** | Ato de levar uma versão já construída para produção. Aqui: mergear o Release PR + aprovar o deploy. |
| **gate** | Ponto onde a automação para e espera um humano. Neste pipeline há exatamente um: o required reviewer do environment `Production`. |
| **`workflow_dispatch`** | Disparo manual de um workflow pela UI ou CLI, aceitando parâmetros — usado para re-deploy e rollback. |
| **rebase merge** | Estratégia de merge que reaplica os commits do PR sobre a `main`, preservando cada um. É a **única habilitada** — e o motivo de [§3](#3--a-regra-que-mais-gera-confusão) e [§4.4](#44-higiene-de-commits--limpe-antes-de-mergear) existirem. *Squash* está desabilitado para o dev ter uma regra só; *merge commit* está desabilitado porque duplica cada mudança no CHANGELOG ([armadilhas #17](./armadilhas.md#17-o-changelog-tem-a-mesma-mudança-duas-vezes)). |

---

Algo não funcionou como descrito aqui? [armadilhas.md](./armadilhas.md) tem o
catálogo sintoma → causa → correção.
