# Pipeline de CI/CD — versionamento, dev e produção separados

[![CI/CD do frontend — visão total: PR → main, push main → dev, release → produção, quem deploya e as duas rotas de hotfix](./fluxo-frontend.svg)](./fluxo-frontend.svg)

<sub>As três colunas do topo são os três controles da tabela abaixo; os dois painéis inferiores respondem **quem deploya** e **como sai um hotfix**. Clique para abrir em tamanho real.</sub>

Documentação de um pipeline que separa **três controles** que normalmente vêm
grudados:

| Controle | Mecanismo | Quando acontece |
|---|---|---|
| **Versão** | release-please (Conventional Commits → tag + CHANGELOG) | ao mergear o Release PR |
| **Deploy em `dev`** | `vercel deploy --target=dev` | automático, em todo push na `main` |
| **Deploy em produção** | `vercel deploy --prod` no SHA da tag | só quando nasce uma release, e sob aprovação de uma segunda pessoa |

O princípio que amarra tudo: **"código na `main`" ≠ "código em produção"**. A
`main` é integração validada; a promoção é um ato explícito e versionado.

Stack alvo: **Node/Next + pnpm**, GitHub Actions e Vercel.

---

## Qual documento ler

| Você é… | Leia | Tempo |
|---|---|---|
| **dev do time** — vai abrir PRs neste projeto | [**DOC 2 — tutorial-devs.md**](./tutorial-devs.md) | ~10 min |
| **quem instala** o pipeline em um projeto novo | [**DOC 1 — implementacao.md**](./implementacao.md), de cima a baixo | ~45 min + 30 de validação |
| **quem está debugando** algo que quebrou | [**DOC 3 — armadilhas.md**](./armadilhas.md) — vá direto pelo sintoma | ~2 min por item |
| **quem vai avaliar** o desenho antes de adotar | [DOC 1 §1](./implementacao.md#1-arquitetura) e [§2](./implementacao.md#2-por-que-cli-e-não-deploy-hook), depois [DOC 3](./armadilhas.md) | ~15 min |

### Ordem recomendada na primeira instalação

1. [DOC 1 §0–§2](./implementacao.md#0-pré-requisitos) — pré-requisitos, arquitetura e as razões de desenho.
2. [DOC 1 §3](./implementacao.md#3-parte-a--repo-central-uma-vez-por-org) — o repo central. **Uma vez por org**, não por projeto.
3. [DOC 1 §5](./implementacao.md#5-parte-c--o-script-setup-cish) — rode o `setup-ci.sh --dry-run`, depois de verdade.
4. [DOC 1 §6](./implementacao.md#6-parte-d--verificação-de-aceite) — os testes de aceite (0 a 8).
5. [DOC 1 §7](./implementacao.md#7-️-validação-obrigatória-no-projeto-piloto) — ⚠️ **a validação que não pode ser pulada no projeto piloto.**
6. Mande o [DOC 2](./tutorial-devs.md) para o time.

Do segundo projeto em diante: `setup-ci.sh` + testes 4–6 do §6.

---

## Conteúdo desta pasta

```
docs/ci/
├── README.md                          ← você está aqui
├── fluxo-frontend.svg                 o diagrama do topo — visão total do pipeline
├── implementacao.md                   DOC 1 — instalar em um projeto novo
├── tutorial-devs.md                   DOC 2 — como trabalhar no dia a dia
├── armadilhas.md                      DOC 3 — sintoma → causa → correção
├── templates/
│   ├── central-vercel-release.yml     reusable workflow → acme/ci-workflows
│   ├── projeto-ci.yml                 stub do caller (~25 linhas efetivas)
│   ├── vercel.json
│   ├── release-please-config.json
│   ├── commitlint.config.mjs          os 12 tipos, validados por commit no PR
│   └── release-please-manifest.json
└── scripts/
    └── setup-ci.sh                    bootstrap idempotente (gh + vercel CLI)
```

> **Nada aqui é executado.** O GitHub só roda workflows em `.github/workflows/`, e
> a Vercel só lê `vercel.json` na raiz do projeto. Os arquivos em `templates/` são
> inertes nesta posição — são material a copiar, não configuração ativa.

---

## Decisões de arquitetura, resumidas

Cada uma está justificada em detalhe no DOC 1; aqui ficam as escolhas e o motivo
de uma linha, para quem precisa avaliar antes de ler.

| Decisão | Motivo |
|---|---|
| **Reusable workflow central** (`workflow_call`), não copy-paste | corrigir um bug do pipeline = 1 PR, não 10 |
| **CLI da Vercel**, não Deploy Hook | Deploy Hook não tem target, sempre builda o topo da branch, e a URL é um gatilho de produção não autenticado ([§2](./implementacao.md#2-por-que-cli-e-não-deploy-hook)) |
| **Uma única branch permanente** (`main`) | o que separa ambientes é a *tag*, não a *branch* |
| **Rebase-only + commitlint por commit** | o release-please lê a mensagem de cada commit, nunca o título do PR; merge commit duplicaria cada entrada do CHANGELOG ([#17](./armadilhas.md#17-o-changelog-tem-a-mesma-mudança-duas-vezes)) |
| **`prevent_self_review: true`** no environment `Production` | sem isso, quem mergeia o Release PR aprova o próprio deploy e o gate é decorativo |
| **Token da Vercel em environment secret**, não em secret de repositório | tokens da Vercel são team-wide; o escopo que a Vercel não dá, o GitHub dá ([#11](./armadilhas.md#11-não-consigo-limitar-o-token-da-vercel-a-um-projeto)) |
| **Sem status check obrigatório na `main`** | PRs do `GITHUB_TOKEN` não disparam workflows → o Release PR ficaria immergeável ([#9](./armadilhas.md#9-o-release-pr-ficou-immergeável)) |
| **Deploy no SHA da tag**, não no topo da `main` | produção determinística e re-deployável por versão |

---

## Nomes fictícios

Toda a documentação usa nomes fictícios. Nada aqui aponta para infraestrutura
real.

| Papel | Valor no doc |
|---|---|
| Org GitHub | `acme` |
| Repo central | `acme/ci-workflows` |
| Projeto exemplo | `acme/loja-web` |
| Team Vercel | `acme-team` |
| URL de produção | `https://loja.acme.com` |
| IDs Vercel | `prj_XXXXXXXXXXXX` / `team_XXXXXXXXXXXX` |

Placeholders a substituir aparecem como `<ASSIM>` no texto corrido.

---

## Estado de validação

O pipeline foi construído e validado ponta a ponta em um repositório de teste,
com três releases reais: `v0.1.1` → `v0.2.0` → `v0.2.1`. Os três controles
funcionaram como descritos.

Os templates foram conferidos linha a linha contra os arquivos que rodaram nessa
validação. As únicas divergências são as esperadas — placeholders no lugar dos IDs
reais, `${{ inputs.* }}` no lugar dos valores fixos, e a decomposição
caller/central — mais **uma** mudança deliberada: `echo "$(cat dev-url.txt)"`
virou `cat dev-url.txt` no step summary do `dev` (equivalente, e o original é um
uso inútil de `echo` que não vale propagar para 10 repositórios).

**Três ressalvas honestas:**

1. A validação rodou com o workflow **monolítico**, dentro do próprio projeto. A
   decomposição em caller + reusable workflow é a única parte deste material que
   ainda não foi exercitada — daí a
   [Parte II do DOC 3](./armadilhas.md#parte-ii--introduzidas-pela-centralização)
   e a [validação obrigatória do §7](./implementacao.md#7-️-validação-obrigatória-no-projeto-piloto).
2. O item [#16](./armadilhas.md#16-o-gate-de-produção-pode-não-pausar) é o único
   que pode falhar **no sentido inseguro** — deploy de produção sem aprovação, com
   o run verde. Teste-o explicitamente no piloto; não confie na documentação do
   GitHub, que é ambígua nesse ponto.
3. **A configuração rebase-only nunca foi exercitada.** É a ressalva mais
   importante desta lista. As três releases (`v0.1.1` → `v0.2.0` → `v0.2.1`)
   saíram sob **merge commit e squash** — a `v0.1.1` inclusive tem a tag em um
   merge commit (`bf88338`, dois pais). Nenhuma release foi produzida com
   `gh pr merge --rebase`.

   O que sustenta a decisão é o **código-fonte do release-please** e a API do
   GitHub, não execução observada: `mergeCommitsGraphQL` percorre o histórico
   commit a commit e usa `graphCommit.message`; o guard
   `mergeCommitCount[oid] === 1` em `src/github.ts` existe justamente para PRs
   rebase-merged; e a tag do Release PR sai de `pull.merge_commit_sha`, que sob
   rebase é o commit para o qual a base foi atualizada.

   O ponto que precisa de confirmação empírica é o
   [Teste 5](./implementacao.md#teste-5--merge-do-release-pr-cria-a-tag-e-o-job-de-produção-pausa):
   o Release PR mergeado com rebase gerando a tag no commit certo. Rode-o no
   piloto antes de replicar.
