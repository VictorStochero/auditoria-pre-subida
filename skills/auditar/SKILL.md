---
name: auditar
description: Use antes de abrir PR, mesclar PR ou dar push direto numa branch base (main, homologacao, develop…) — audita o diff da branch contra o guia de arquitetura do projeto, segurança e boas práticas da stack, com contraprova adversarial, e grava o veredito que o hook exige para liberar a subida. Também para "auditar a branch", "revisar antes de subir", "pre-push review".
---

# Auditoria antes de subir

Cinco dimensões, com critérios numerados em `criterios/` (ao lado deste arquivo), que o auditor lê inteiros e cita em cada achado:

| Dimensão | Arquivo | O que cobre |
|---|---|---|
| Arquitetura | `arquitetura.md` | o guia do projeto manda (e o checklist dele, item a item); sem guia, os padrões recorrentes A1–A18 |
| Segurança | `seguranca.md` | S1–S19 (OWASP Top 10:2025 e LLM Top 10): autorização no servidor, IDOR, listas/exports, injeção, XSS, atribuição em massa, upload, segredos, sessão/CSRF, SSRF, dependências, integridade, lógica de negócio, enumeração, uso posterior/lote/restauração, LLM/MCP, criptografia, log de segurança, falha aberta |
| Boas práticas | `boas-praticas-<stack>.md` + `laravel-best-practices/` + `testing-best-practices/` | Laravel (L1–L12 + a íntegra do `laravel-best-practices` e do `testing-best-practices` do Boost v2.10.3, variante Pest ou PHPUnit), Python (Y1–Y8), JS/TS (J1–J8), somadas à skill da stack do projeto, se houver |
| Ponytail | `ponytail.md` + `ponytail/` | P1–P6 + a íntegra do `ponytail` e do `ponytail-review`: correto, seguro, aguenta carga, testado, rápido, enxuto |
| Entrega | `entrega.md` | E1–E6: escopo (diff ligado ao pedido), comportamento preservado em refatoração, sintaxe/estática não coberta, evidência de navegador, integração externa testada de verdade, mudança nas regras da auditoria |

Em repositório com o arquivo `.auditoria-pre-subida` na raiz ou numa branch base de qualquer remoto (`<remoto>/<base>`; apagá-lo na branch de trabalho não desliga), ativação versionada pelo projeto, o hook `exige-auditoria.sh` bloqueia `gh pr create`, `gh pr merge` e `git push` direto numa branch base enquanto o commit que sobe não tiver `VEREDITO: APROVADO`. Esta skill produz esse veredito e roda também em repositório sem o arquivo (só não há bloqueio). Para ativar o bloqueio, o usuário versiona o arquivo vazio — sugira, não crie por conta própria. **Qualquer achado confirmado no que a branch toca reprova** (P0 a P3); dívida pré-existente é listada e não reprova.

Arquivos da auditoria: `D=$(git rev-parse --path-format=absolute --git-common-dir)/auditoria/<sha do HEAD>/` — fica fora do versionamento e é compartilhada pelos worktrees do repositório.

## Registro e medição (toda rodada)
**Toda rodada** — aprovada, reprovada (inclusive na validação), reauditoria ou correção só de P3 — termina com `$D/veredito.md` no formato da etapa 7, a marca `fim` e o `medir.py`, **antes de começar qualquer correção**. Rodada sem veredito some do contador de rodadas e da medição.

Ao **começar** cada etapa, grave uma marca: `mkdir -p "$D" && printf '%s\t%s\n' "$(date +%s)" <etapa> >> "$D/tempos.tsv"`. Etapas, nesta ordem: `inicio` (etapa 1), `validacao` (2), `scanners`, `pacote` (3), `auditor` (4), `contraprova` (5), `decisoes` (6, espera pelo dono), `veredito` (7) e `fim`. Etapa pulada não leva marca. Gravado o veredito, marque `fim` e rode `python3 "<diretório base da skill>/medir.py" "$D"` (no Windows, `python` ou `py -3`). Mostre o resumo ao usuário. Sem Python, ou com `AVISO` na saída, **diga ao usuário na conversa** o que não foi medido. A medição nunca reprova. O histórico fica em `<git-common-dir>/auditoria/metricas.tsv`.

## 1. Base e escopo
- Base: o argumento da skill; senão `gh pr view --json baseRefName -q .baseRefName` (PR já aberto); senão a base indicada no `CLAUDE.md`/`AGENTS.md` do projeto; senão `git symbolic-ref --short refs/remotes/origin/HEAD`. Na dúvida, pergunte ao usuário.
- `git fetch origin <base>`; `mb=$(git merge-base origin/<base> HEAD)`.
- Árvore suja (`git status --porcelain` com alteração rastreada): pare e peça commit — a auditoria vale para um commit, não para a árvore.
- Diff vazio: nada a auditar; grave o veredito APROVADO com "diff vazio" e siga.

## 2. Validação da stack (pré-condição, sem agente)
**Reauditoria: em paralelo.** Em reauditoria (definida na etapa 3), monte o pacote, despache o auditor do delta e, enquanto ele roda, faça esta etapa e os scanners. O pacote lista os comandos que vão rodar, por arquivo, e diz que resultados e scanners correm em paralelo. Falha na validação reprova do mesmo jeito (os achados do delta entram no mesmo veredito). Achado de scanner ainda não descartado: antes do veredito, mande `scanners.md` e os JSON ao auditor (o mesmo, ou um novo). Marcas: `pacote`, `auditor` no despacho, `validacao`, `scanners` e `auditor` de novo ao passar a esperar por ele. A primeira auditoria segue a ordem das etapas.

Rode nos arquivos tocados (`git diff --name-only $mb..HEAD`) o que o projeto tiver configurado; o `CLAUDE.md`/`AGENTS.md` do projeto e as skills da stack mandam sobre esta lista:
- PHP/Laravel: `vendor/bin/pint --test <arquivos>`, `php -l`, PHPStan/Larastan se houver `phpstan.neon*`, testes dos arquivos tocados (`php artisan test --compact <arquivos de teste>`), `php artisan route:list --except-vendor` se tocou rotas.
- Python: `ruff check`/`ruff format --check`, `mypy`/`pyright` se configurado, `pytest` dos testes tocados.
- JS/TS: `eslint`/`biome`, `prettier --check`, `tsc --noEmit`, testes tocados (`vitest`/`jest`).
- Máquina com fila de testes (`~/.agents/bin/agent-pool`): todo teste acima vai por ela, `~/.agents/bin/agent-pool test -- <comando>`; direto, o hook da fila nega a chamada.
Falhou → `VEREDITO: REPROVADO` com a saída, sem gastar auditor. Se o ambiente tiver fila ou wrapper de testes próprio, use-o.

### Scanners
Depois da validação da stack, rode e grave a saída em `$D`. Ferramenta ausente ou que falhou **não reprova**: registre "não rodou: <ferramenta> <motivo>", siga e **avise o usuário na conversa** (qual não rodou e o que ficou sem conferir); constar no veredito e no PR não basta. Código de saída 1 do gitleaks e 183 do TruffleHog (com `--fail`) só significam "achou"; leia o JSON.
- **Segredos commit a commit** em `$mb..HEAD` — pega o segredo que entrou e saiu dentro da branch, que o `diff.patch` final não mostra:
  - `gitleaks git --log-opts="$mb..HEAD" --redact --no-banner --report-format json --report-path "$D/gitleaks.json" .`
  - `trufflehog git file://. --since-commit "$mb" --branch HEAD --json --no-update > "$D/trufflehog.json"` (verificação ligada: consulta a API do provedor da chave). Sem `--branch HEAD` ele varre todas as branches locais e traz segredo de outra branch como se fosse desta.
  - O JSON do TruffleHog traz o segredo em claro: fica só em `$D` (dentro do `.git`, fora do versionamento). **Achados, veredito e mensagens nunca copiam o valor** — só commit, arquivo, linha, detector e se foi verificado.
- **Dependências**, só se o diff tocar lockfile (senão "não se aplica"):
  - `composer.lock`: `composer audit --locked --format=json > "$D/deps-composer.json"`
  - JS: o audit do gerenciador do projeto, em JSON, `$D/deps-<npm|pnpm|yarn>.json` — `npm audit --omit=dev --json`, `pnpm audit --prod --json`, `yarn npm audit --json`
  - Python (`requirements*.txt`, `pyproject.toml`, `poetry.lock`, `uv.lock`, `Pipfile.lock`): com `requirements*.txt`, `pip-audit -r <cada um> --format json -o "$D/deps-pip-audit.json"`; com `uv.lock`/`poetry.lock`, exporte o lock e audite o arquivo (`uv export --format requirements-txt --no-hashes > "$D/req.txt"` ou `poetry export --without-hashes -o "$D/req.txt"`, depois `pip-audit -r "$D/req.txt" …`); senão, aponte o Python do ambiente do projeto: `PIPAPI_PYTHON_LOCATION=<python do venv> pip-audit --format json -o …`. Sem entrada, o pip-audit audita o Python onde ele mesmo está instalado (global, pipx) e devolve "0" falso — `uv run`/`poetry run` não mudam isso se ele não estiver no ambiente.
- **Semgrep** como pistas, nunca veredito, só o achado novo da branch: `semgrep scan --baseline-commit "$mb" --metrics=off --config p/security-audit --config <pacote da stack> --json --output "$D/semgrep.json" --quiet`; pacote da stack: `p/php`, `p/python`, `p/javascript` ou `p/typescript` (um `--config` por stack tocada).
- Resumo em `$D/scanners.md`: ferramenta · versão · comando · resultado (`n achados` | `não rodou` | `não se aplica`); sem valor de segredo. O `pacote.md` aponta para ele e para os JSON.

Achado de scanner **não reprova sozinho e não pula o auditor**: entra no pacote e o auditor o transforma em achado ou o descarta com motivo (`auditor.md` § Scanners, que traz também a correção de segredo em commit da branch).

## 3. Pacote
Grave em `$D`:
- `diff.patch`: `git diff $mb..HEAD`.
- `pacote.md`: **caminho absoluto da pasta `criterios/` desta skill** (o diretório base da skill + `/criterios`: `arquitetura.md`, `seguranca.md`, `boas-praticas-laravel.md`, `boas-praticas-python.md`, `boas-praticas-js.md`, `ponytail.md`, `entrega.md`, `mapa-ameacas.md` e as íntegras `laravel-best-practices/`, `testing-best-practices/` e `ponytail/`), o framework de teste do projeto (Pest ou PHPUnit), branch, base, merge-base e HEAD (curto e completo), `git log --oneline $mb..HEAD`, `git diff --stat $mb..HEAD`, stack detectada (`composer.json`, `pyproject.toml`/`requirements*.txt`, `package.json`), e as **regras do projeto na versão do merge-base**, em `$D/regras-base/` (a branch não escreve as regras pelas quais é auditada): guia de arquitetura (`wiki/`, `docs/`, `doc/` + `arquitetura`/`architecture`; ou o que o `CLAUDE.md` apontar), checklist do guia (Grep por `Checklist` no guia), mapa de ameaças, `CLAUDE.md`, `AGENTS.md`, `.claude/skills`, `.ai/skills`. Caminho absoluto do `diff.patch`.
  - Localize os caminhos no HEAD, liste os que existem no merge-base com `git ls-tree -r --name-only "$mb" -- <caminhos>` e extraia só esses: `mkdir -p "$D/regras-base" && git archive "$mb" -- <existentes> | tar -x -C "$D/regras-base"`. **Não use `<sha>:<caminho>`**: no Git Bash do Windows o argumento com `/` e `:` é convertido como lista de caminhos e quebra.
  - Regra que só existe no HEAD (a branch a criou) não entra em `regras-base/`: o pacote registra "criada na branch" e ela passa pelo `entrega § E6`.
- Para a dimensão Entrega, o `pacote.md` leva também (da sessão principal; o auditor não abre navegador nem roda teste): o **pedido original/issue e o critério de pronto**; se a tarefa é **refatoração sem pedido de mudança**; as **telas tocadas com a evidência de navegador** (perfil usado, antes × depois, ação exercitada); as **integrações externas tocadas com a evidência do teste real**; os **comandos da etapa 2 que rodaram**, por arquivo ou tipo de arquivo, com o resultado de cada um. Registre "não se aplica" (sem tela ou integração tocada, tarefa que não é refatoração) ou "sem evidência" (tocou e não há prova) — o auditor trata só o segundo como achado.
- Os scanners da etapa 2: caminho do `$D/scanners.md` e dos JSON que existirem (`gitleaks.json`, `trufflehog.json`, `deps-*.json`, `semgrep.json`).
- Reauditoria (a branch já tem rodada `REPROVADO` **e** o auditor já concluiu em algum commit dela): a base do delta é o commit mais recente de `git rev-list $mb..HEAD` com `auditoria/<sha>/achados.md` e `veredito.md` desta branch (commit herdado de outra branch não conta), não o último reprovado — rodada sem auditor (caiu na validação, ou veio do atalho de P3, aprovado ou não) não serve de base. Sem nenhum, é primeira auditoria: diff inteiro, na ordem das etapas, sem paralelo. Na reauditoria, acrescente ao pacote os achados desse commit e o `git diff <sha auditado>..HEAD`. O auditor confere as correções e audita só o delta. O pacote da reauditoria registra também o que o escritor relatou de processo (divergências, hook contornado, regra quebrada) e as decisões do dono já tomadas, para o auditor conferir o resíduo no diff.

Diff grande (mais de ~40 arquivos ou ~3.000 linhas): divida por domínio/pasta em até 4 fatias, um `pacote-<fatia>.md` cada, e um auditor por fatia em paralelo.

## 4. Auditor
**Nível da auditoria** (a sessão decide pelo diff, sem agente; registre no `pacote.md` e no veredito):
- **Alto risco**: há gatilho de segurança (abaixo), o diff toca migration (`migrations/`, `alembic/`, `prisma/`), pagamento ou alteração de dado de produção, ou o diff é grande (fatias). Auditor com esforço `high`, auditor de segurança extra e contraprova de todo achado (etapa 5).
- **Normal**: o resto. Um auditor só, com esforço `medium` (worker com `--effort medium`; subagente com `effort: "medium"`), sem auditor de segurança extra; contraprova só para achado P0/P1. Achado P2/P3 a sessão confere lendo o `Onde` citado: o que não fecha no código sai com o motivo no veredito, o resto segue.
- Na dúvida, alto risco. O auditor continua Opus nos dois níveis.

Despache o subagente `auditoria-pre-subida:auditor` (Opus, só leitura) com o pedido: "Audite o pacote em `<D>/pacote.md`." Grave a resposta em `$D/achados.md` (fatias: concatene) como veio, sem resumir nem reformatar: o `medir.py` lê os blocos `## A<k>`, que ficam inteiros também ao juntar listas. `achados.md` marca que o auditor concluiu: só o grave com a resposta de todos os auditores da rodada (fatias e segurança); sem auditor, não o crie.
Se o ambiente impuser outro despachante para revisão (ex.: worker do Orca), use-o com o mesmo agente (`claude --agent auditoria-pre-subida:auditor`) e o mesmo pedido; vale também para o auditor de segurança abaixo e para o verificador.

**Auditor de segurança extra (condicional).** A sessão decide pelo diff, sem agente. Os dois testes levam `--no-renames`: arquivo movido conta também pela origem e pelo conteúdo inteiro. Há gatilho se:
- `git diff --no-renames --name-only $mb..HEAD` tem caminho que casa `grep -Ei 'route|controller|polic|permission|middleware|livewire|filament|upload|webhook|bootstrap/app\.php|Http/Kernel\.php|(^|/)(models?|scopes?)(/|\.py$)|(^|[/_.-])(api|auth|oauth|mcp)'` ou `grep -E 'Api|API|Auth|Mcp|MCP'` — `api`/`auth`/`mcp` em minúsculas só no começo de um trecho do caminho (para `capitulo` ou `rapido` não dispararem), em CamelCase em qualquer ponto (`useAuth`, `PublicApiClient`), ou
- `git diff --no-renames $mb..HEAD -G '<regex>' --name-only` lista algo, com `<regex>` = `DB::raw|whereRaw|selectRaw|orderByRaw|havingRaw|cursor\.execute|\.raw\(|shell_exec|proc_open|subprocess|child_process|eval\(|unserialize|pickle\.loads|yaml\.load|\{!!|v-html|dangerouslySetInnerHTML|mark_safe|innerHTML|Storage::|UploadedFile|[Ff]illable|[Gg]uard|force(Fill|Create)|fillAndInsert|request(\(\))?->((all|except)\(|(input|post|query|json|collect|toArray)\(\))|Request::(all|except)\(|[Ff]ailOnUnknownFields|__all__|GlobalScope|ScopedBy|implements Scope|QueryWithoutScope|newModelQuery|getQuery\(\)|DB::(table|select|statement|unprepared|insert|update|delete)|Trashed|SoftDeletes|[Mm]iddleware|(^|[^[:alnum:]_])auth($|[^[:alnum:]_])|Auth::|#\[Auth|@guest|tokenCan\(|hasValidSignature|[Aa]uth(enticat|oriz)|[Aa]utoriz|requireAuth|login_required|permission_(required|classes)|Gate::|->(allows|denies)\(|->can(not|Any)?\(|@(else)?can|(^|[^[:alnum:]_])can(:|[A-Z][[:alnum:]]*\()|(->|::)pode([A-Z][[:alnum:]]*)?\(|abort(_if|_unless)?\(|[Hh]as(Any)?(Role|Permission)|[Aa]dmin\(|Policy::|UsePolicy` (regex estendida do git). O `-G` casa linha adicionada **ou removida**. A lista mira atribuição em massa, escopo global e middleware/autorização pelos nomes do Laravel (mais `pode*`, `can*` e alguns de Django e JS), mas é heurística: não vê item de array em várias linhas sem palavra-chave fora dos caminhos acima (`'verified',` num provider), helper de autorização com outro nome nem `where` de tenant escrito à mão. Na dúvida, despache.

Com gatilho, despache **em paralelo** ao auditor principal uma segunda instância de `auditoria-pre-subida:auditor` com "Audite o pacote em `<D>/pacote.md` com foco: segurança." e grave a resposta em `$D/achados-seguranca.md`. Junte as duas listas em `achados.md`: mesmo Onde + mesmo critério = um achado só (fica o de caminho completo), numeração A<k> contínua. Com fatias, um auditor de segurança por fatia que tenha gatilho.

## 5. Contraprova
Com ao menos um achado "na branch" (no nível normal, só P0/P1), despache `auditoria-pre-subida:verificador` com "Contraprove `<D>/achados.md` com o pacote `<D>/pacote.md`." — no nível normal, "Contraprove só os achados P0/P1 de `<D>/achados.md` com o pacote `<D>/pacote.md`." Grave em `$D/verificacao.md`. Achado REFUTADO sai; prioridade revista vale a do verificador. **INCONCLUSIVO** (o caminho fecha no código, mas depende de fato fora dele) segue para a etapa 6. Divergência que você não consegue decidir lendo o código: leve ao usuário.

## 6. Decisões do dono
Achado com "Decisão do dono: sim" (inclusive `entrega § E6`: "aceitar a nova regra?") vai ao usuário como pergunta interativa (AskUserQuestion, até 4 por vez), com o contexto para decidir sem abrir o código e a opção recomendada pelo guia. Resposta que mantém o código como está (exceção aceita) tira o achado do gate e fica registrada no veredito; resposta que manda corrigir mantém o achado.

Achado **INCONCLUSIVO** vai na mesma rodada de perguntas, com o fato e como conferir (o `Fato a conferir` do verificador): "o fato se confirma" mantém o achado; "não se confirma" tira.

## 7. Veredito
Grave `$D/veredito.md` — **a primeira linha é lida pelo hook**:
```
VEREDITO: APROVADO | REPROVADO
Branch: <branch> · HEAD: <sha completo> · base: <base> @ <merge-base curto> · <data>
Nível: alto risco | normal (<motivo>)
Validação da stack: ok | falhou (<comando>)
Scanners: gitleaks <n|não rodou> · trufflehog <…> · semgrep <…> · dependências <…|não se aplica>
Na branch: <n> confirmados (P0 <a> · P1 <b> · P2 <c> · P3 <d>) · refutados <r> · inconclusivos <i>
Exceções decididas pelo dono: <lista ou "nenhuma">
Reauditoria: dispensada (só P3) · corrige <sha reprovado> · delta conferido pela sessão (<resumo do diff --stat>)   ← só no atalho abaixo

<os achados confirmados, no formato do auditor, com a prioridade final>

## Pré-existente (não reprova)
<lista do auditor>
```
APROVADO só com: validação ok **e** zero achado confirmado na branch fora das exceções decididas pelo dono.

Mostre ao usuário uma tabela (achado · prioridade · arquivo:linha · correção em uma linha) e o veredito. Reprovado: corrigir na branch, commitar e rodar esta skill de novo (etapa 3, Reauditoria), salvo o atalho de P3.

**Menos rodadas, não mais auditores.** Cada reauditoria custa uma auditoria. Por isso: (1) junte numa lista só os achados do auditor principal, do de segurança e as decisões do dono, e mande de uma vez ao escritor; (2) só reaudite depois da correção completa, e só o delta; (3) mantenha, por branch, o contador de rodadas e, a cada achado, se o escritor o pegaria sozinho com o guia e os critérios (esse registro mostra se o spec do escritor precisa mudar: `fluxo-orca:delegacao` § `padrao-do-escritor.md`); (4) correção que o worker de retomada não recebe (terminal sem a sessão) é reenviada a um escritor novo, não conta como rodada.

### Atalho: só P3, sem reauditoria
Vale quando a rodada reprovou **apenas** por achado P3 (contando os anteriores não corrigidos), com validação ok e nenhum de segurança. P0, P1, P2 e qualquer achado de segurança exigem reauditoria. É de segurança o achado com `Dimensão: segurança`, vindo do auditor de segurança, que cite critério de segurança de qualquer origem (`seguranca §`, `rules/security.md` do `laravel-best-practices` ou do `testing-best-practices`, skill de segurança do projeto) ou que trate de autorização, segredo, dado sensível ou entrada não validada; na dúvida, é de segurança.
1. Corrija e commite.
2. Confira o `git diff --no-renames <sha reprovado>..HEAD` contra os achados. Mudou algo além do que eles pedem → reauditoria. Também reaudita, **mesmo que os achados peçam**, se esse diff (caminhos sempre com `--no-renames`):
   - acionar o gatilho do auditor de segurança, por caminho ou por conteúdo (os dois testes da etapa 4, com `<sha reprovado>` no lugar de `$mb`);
   - tocar migration, pagamento ou dado de produção;
   - tocar as regras da auditoria ou a allowlist de scanner (tudo o que `entrega § E6` lista).

   Na dúvida, reaudita.
3. Rode a validação da stack como na etapa 2 (arquivos de `$mb..HEAD`, não só os da correção), gitleaks, TruffleHog e, se a correção tocar lockfile, o audit de dependências. Se ela renomear ou remover algo, faça Grep do nome antigo no repositório inteiro: uso que sobrou conta como falha. Falhou, achou segredo que o auditor não tinha descartado ou advisory em pacote que a correção mudou → sem atalho.
4. Grave o `veredito.md` do commit novo, com `VEREDITO: APROVADO`, `Na branch: 0 confirmados`, a linha `Reauditoria: dispensada` e cada achado corrigido. Não grave `achados.md` neste commit: sem auditor, ele não é base, e a rodada seguinte conta o delta do último commit com `achados.md`, o que inclui esta correção.

## 8. Depois de aprovado
- Ao abrir o PR, inclua no corpo a linha `auditoria-pre-subida: APROVADO <sha completo>` e o resumo do veredito (com os scanners que não rodaram): quem mesclar em outra máquina passa pelo hook por esse marcador.
- PR já aberto e commit novo aprovado: o marcador vai num comentário (`gh pr comment`) — é ação remota, peça confirmação ao usuário antes.
- Merge local na base e push: o hook aceita o commit de merge cujo segundo pai foi aprovado e cujo primeiro pai já está no remoto (ou passa pela mesma regra).
