---
name: auditar
description: Use antes de abrir PR, mesclar PR ou dar push direto numa branch base (main, homologacao, develop…), e nos pontos de auditoria que o plano marcar no meio do trabalho (auditoria parcial) — audita o diff da branch contra o guia de arquitetura do projeto, segurança e boas práticas da stack, com contraprova adversarial, e grava o veredito que o hook exige para liberar a subida. Também para "auditar a branch", "revisar antes de subir", "pre-push review".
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
**Toda rodada** — aprovada, reprovada (inclusive na validação), parcial ou reauditoria — termina com `$D/veredito.md` no formato da etapa 7, a marca `fim` e o `medir.py`, **antes de começar qualquer correção**. Rodada sem veredito some do contador de rodadas e da medição.

Ao **começar** cada etapa, grave uma marca: `mkdir -p "$D" && printf '%s\t%s\n' "$(date +%s)" <etapa> >> "$D/tempos.tsv"`. Etapas, nesta ordem: `inicio` (etapa 1), `validacao` (2), `scanners`, `pacote` (3), `auditor` (4), `contraprova` (5), `decisoes` (6, espera pelo dono), `suite` (7, só com auditores aprovando), `veredito` (7) e `fim`. Etapa pulada não leva marca. Gravado o veredito, marque `fim` e rode `python3 "<diretório base da skill>/medir.py" "$D"` (no Windows, `python` ou `py -3`). Mostre o resumo ao usuário. Sem Python, ou com `AVISO` na saída, **diga ao usuário na conversa** o que não foi medido. A medição nunca reprova. O histórico fica em `<git-common-dir>/auditoria/metricas.tsv`.

## Auditoria parcial
Roda num ponto de auditoria que o plano marcou, com o trabalho commitado e tarefas do plano ainda por fazer. É pedida por argumento (`/auditoria-pre-subida:auditar <base> parcial: <ponto>`) ou porque o plano marca o ponto. Ponto na última tarefa não é parcial: é a auditoria final.

Valem as mesmas etapas, auditores (principal e de segurança), contraprova, decisões do dono, registro e medição. Muda:
- O veredito é **sempre** `VEREDITO: PARCIAL`, com ou sem achado, inclusive onde as etapas mandam gravar APROVADO ou REPROVADO (diff vazio, validação ou teste que falhou). Não libera PR, merge nem push na base.
- A suíte completa não roda (`não rodou (parcial)`, sem marca `suite`); os testes localizados rodam.
- O `pacote.md` (e o de cada fatia) diz que é parcial, o plano (o arquivo), o ponto, as tarefas entregues e as que o plano deixou para depois, com a regra: o que ficou para depois não é achado; o entregue é auditado por inteiro, e base errada para o que vem depois é achado.
- Achado de parcial vale como qualquer outro, inclusive P3: corrija antes da próxima tarefa, salvo exceção do dono (etapa 6). Não repita a parcial para conferir a correção: confira você; a auditoria seguinte confirma item a item.
- Parcial sem os auditores concluídos (validação falhou, auditor caiu) não cumpre o ponto: corrija e rode de novo.

## 1. Base e escopo
- Base: o argumento da skill (o que vem antes de `parcial:`); senão `gh pr view --json baseRefName -q .baseRefName` (PR já aberto); senão a base indicada no `CLAUDE.md`/`AGENTS.md` do projeto; senão `git symbolic-ref --short refs/remotes/origin/HEAD`. Na dúvida, pergunte ao usuário.
- `git fetch origin <base>`; `mb=$(git merge-base origin/<base> HEAD)`.
- Árvore suja (`git status --porcelain` com alteração rastreada): pare e peça commit — a auditoria vale para um commit, não para a árvore.
- Diff vazio e `git rev-list $mb..HEAD` vazio: nada a auditar; grave o veredito APROVADO com "diff vazio" e siga.
- Diff vazio **com commits** na branch: antes de aprovar, rode o gitleaks e o TruffleHog da etapa 2 (§ Scanners) — o segredo commitado e revertido continua no histórico. Sem achado, grave o APROVADO "diff vazio" com o resultado deles na linha `Scanners:`; com achado, siga o fluxo normal (pacote e auditores, que o julgam).

## 2. Validação da stack (pré-condição, sem agente)
**Reauditoria: em paralelo.** Em reauditoria (definida na etapa 3, que diz quando a parcial desliga o paralelo), rode antes o Semgrep (§ Scanners) e os testes localizados, monte o pacote, despache os auditores (principal e de segurança) e, enquanto rodam, faça o resto desta etapa e os outros scanners. O pacote traz o resultado dos testes e lista, por arquivo, o que ainda corre em paralelo. Falha no resto da validação reprova do mesmo jeito (os achados do delta entram no mesmo veredito). Achado de scanner ainda não descartado: antes do veredito, mande `scanners.md` e os JSON ao auditor (o mesmo, ou um novo). Marcas: `validacao` nos testes, `pacote`, `auditor` no despacho, `validacao`, `scanners` e `auditor` de novo ao passar a esperar por ele. A primeira auditoria segue a ordem das etapas.

**Testes localizados antes dos auditores**: os tocados e os que exercitam os arquivos de produção alterados (em reauditoria, os do delta); suíte completa, só na etapa 7.

Rode nos arquivos tocados (`git diff --name-only $mb..HEAD`) o que o projeto tiver configurado; o `CLAUDE.md`/`AGENTS.md` do projeto e as skills da stack mandam sobre esta lista:
- PHP/Laravel: `vendor/bin/pint --test <arquivos>`, `php -l`, PHPStan/Larastan se houver `phpstan.neon*`, testes dos arquivos tocados (`php artisan test --compact <arquivos de teste>`), `php artisan route:list --except-vendor` se tocou rotas.
- Python: `ruff check`/`ruff format --check`, `mypy`/`pyright` se configurado, `pytest` dos testes tocados.
- JS/TS: `eslint`/`biome`, `prettier --check`, `tsc --noEmit`, testes tocados (`vitest`/`jest`).
- Máquina com fila de testes (`~/.agents/bin/agent-pool`): todo teste acima vai por ela, `~/.agents/bin/agent-pool test -- <comando>`; direto, o hook da fila nega a chamada.
Falhou → `VEREDITO: REPROVADO` com a saída, sem gastar auditor (teste: regra abaixo). Se o ambiente tiver fila ou wrapper de testes próprio, use-o.

**Teste que falhou** (localizado ou suíte): rode sozinho o arquivo que falhou. Passou: carga da máquina, registre. Já falha igual no merge-base: pré-existente, registre e avise o usuário.
Falha por causa da branch, ou ficou sem resultado (queda, tempo esgotado): REPROVADO.

### Scanners
Depois da validação da stack (o Semgrep, antes dos testes dela), rode e grave a saída em `$D`. Ferramenta ausente ou que falhou **não reprova**: registre "não rodou: <ferramenta> <motivo>", siga e **avise o usuário na conversa** (qual não rodou e o que ficou sem conferir); constar no veredito e no PR não basta. Código de saída 1 do gitleaks e 183 do TruffleHog (com `--fail`) só significam "achou"; leia o JSON.
- **Segredos commit a commit** em `$mb..HEAD` — pega o segredo que entrou e saiu dentro da branch, que o `diff.patch` final não mostra:
  - `gitleaks git --log-opts="$mb..HEAD" --redact --no-banner --report-format json --report-path "$D/gitleaks.json" .`
  - `trufflehog git file://. --since-commit "$mb" --branch HEAD --json --no-update > "$D/trufflehog.json"` (verificação ligada: consulta a API do provedor da chave). Sem `--branch HEAD` ele varre todas as branches locais e traz segredo de outra branch como se fosse desta.
  - O JSON do TruffleHog traz o segredo em claro: fica só em `$D` (dentro do `.git`, fora do versionamento). **Achados, veredito e mensagens nunca copiam o valor** — só commit, arquivo, linha, detector e se foi verificado.
- **Dependências**, só se o diff tocar lockfile (senão "não se aplica"):
  - `composer.lock`: `composer audit --locked --format=json > "$D/deps-composer.json"`
  - JS: o audit do gerenciador do projeto, em JSON, `$D/deps-<npm|pnpm|yarn>.json` — `npm audit --omit=dev --json`, `pnpm audit --prod --json`, `yarn npm audit --json`
  - Python (`requirements*.txt`, `pyproject.toml`, `poetry.lock`, `uv.lock`, `Pipfile.lock`): com `requirements*.txt`, `pip-audit -r <cada um> --format json -o "$D/deps-pip-audit.json"`; com `uv.lock`/`poetry.lock`, exporte o lock e audite o arquivo (`uv export --format requirements-txt --no-hashes > "$D/req.txt"` ou `poetry export --without-hashes -o "$D/req.txt"`, depois `pip-audit -r "$D/req.txt" …`); senão, aponte o Python do ambiente do projeto: `PIPAPI_PYTHON_LOCATION=<python do venv> pip-audit --format json -o …`. Sem entrada, o pip-audit audita o Python onde ele mesmo está instalado (global, pipx) e devolve "0" falso — `uv run`/`poetry run` não mudam isso se ele não estiver no ambiente.
- **Semgrep** como pistas, nunca veredito, só o achado novo da branch: `semgrep scan --baseline-commit "$mb" --metrics=off --config p/security-audit --config <pacote da stack> --json --output "$D/semgrep.json" --quiet`; pacote da stack: `p/php`, `p/python`, `p/javascript` ou `p/typescript` (um `--config` por stack tocada). **Rode-o primeiro e sozinho, antes dos testes e dos auditores**: o `--baseline-commit` troca por um instante os arquivos do worktree pelos do merge-base, e teste ou auditor rodando junto lê a versão antiga.
- Resumo em `$D/scanners.md`: ferramenta · versão · comando · resultado (`n achados` | `não rodou` | `não se aplica`); sem valor de segredo. O `pacote.md` aponta para ele e para os JSON.

Achado de scanner **não reprova sozinho e não pula o auditor**: entra no pacote e o auditor o transforma em achado ou o descarta com motivo (`auditor.md` § Scanners, que traz também a correção de segredo em commit da branch).

## 3. Pacote
Grave em `$D`:
- `diff.patch`: `git diff $mb..HEAD`.
- `pacote.md`: **caminho absoluto da pasta `criterios/` desta skill** (o diretório base da skill + `/criterios`: `arquitetura.md`, `seguranca.md`, `boas-praticas-laravel.md`, `boas-praticas-python.md`, `boas-praticas-js.md`, `ponytail.md`, `entrega.md`, `mapa-ameacas.md` e as íntegras `laravel-best-practices/`, `testing-best-practices/` e `ponytail/`), o framework de teste do projeto (Pest ou PHPUnit), branch, base, merge-base e HEAD (curto e completo), `git log --oneline $mb..HEAD`, `git diff --stat $mb..HEAD`, stack detectada (`composer.json`, `pyproject.toml`/`requirements*.txt`, `package.json`), e as **regras do projeto na versão do merge-base**, em `$D/regras-base/` (a branch não escreve as regras pelas quais é auditada): guia de arquitetura (`wiki/`, `docs/`, `doc/` + `arquitetura`/`architecture`; ou o que o `CLAUDE.md` apontar), checklist do guia (Grep por `Checklist` no guia), mapa de ameaças, `CLAUDE.md`, `AGENTS.md`, `.claude/skills`, `.ai/skills`. Caminho absoluto do `diff.patch`.
  - Localize os caminhos no HEAD, liste os que existem no merge-base com `git ls-tree -r --name-only "$mb" -- <caminhos>` e extraia só esses: `mkdir -p "$D/regras-base" && git archive "$mb" -- <existentes> | tar -x -C "$D/regras-base"`. **Não use `<sha>:<caminho>`**: no Git Bash do Windows o argumento com `/` e `:` é convertido como lista de caminhos e quebra.
  - Regra que só existe no HEAD (a branch a criou) não entra em `regras-base/`: o pacote registra "criada na branch" e ela passa pelo `entrega § E6`.
- Para a dimensão Entrega, o `pacote.md` leva também (da sessão principal; o auditor não abre navegador nem roda teste): o **pedido original/issue e o critério de pronto**; se a tarefa é **refatoração sem pedido de mudança**; as **telas tocadas com a evidência de navegador** (perfil usado, antes × depois, ação exercitada); as **integrações externas tocadas com a evidência do teste real**; os **comandos da etapa 2 que rodaram**, por arquivo ou tipo de arquivo, com o resultado de cada um. Registre "não se aplica" (sem tela ou integração tocada, tarefa que não é refatoração) ou "sem evidência" (tocou e não há prova) — o auditor trata só o segundo como achado. Leva também, em toda rodada, as **decisões do dono** já tomadas sobre este diff, com data (inclusive de `entrega § E6`).
- **Diff que toca trava** (hook que barra comando): o `pacote.md` leva a regra do dono: reprova se a trava falhar no uso comum, barrar à toa ou perder dado; forma rara de escrever o comando vai para o limite documentado, sem reprovar.
- Os scanners da etapa 2: caminho do `$D/scanners.md` e dos JSON que existirem (`gitleaks.json`, `trufflehog.json`, `deps-*.json`, `semgrep.json`).
- Reauditoria (a branch já tem rodada `REPROVADO` ou `PARCIAL`): a base do delta é o commit mais recente de `git rev-list $mb..HEAD` com **rodada completa** desta branch, PARCIAL inclusive, não o último reprovado. Rodada completa = `veredito.md` com a linha `Auditores: principal e segurança concluídos` (etapa 7), mais `achados.md` e `achados-seguranca.md`. **Não serve de base**:
  - commit sem `veredito.md`;
  - veredito de outra branch (commit herdado) ou contra outra `base:` — o trecho entre as duas bases nunca foi auditado;
  - veredito sem aquela linha: rodada anterior à 1.8.0 (o auditor de segurança podia não ter rodado, ou só em parte das fatias), queda na validação, diff vazio, auditor que falhou ou fatia sem resposta;
  - `achados.md` ou `achados-seguranca.md` ausente;
  - veredito PARCIAL do próprio HEAD (delta vazio);
  - commit fora de `git rev-list $mb..HEAD` (rebase, amend, squash).

  Sem base válida, é primeira auditoria: diff inteiro, na ordem das etapas, sem paralelo. **Base PARCIAL, ou rodada PARCIAL depois da base**: o delta traz código novo, não só correção. Siga a ordem das etapas, sem paralelo (o pacote leva os resultados, não os comandos), e peça no pacote para conferir também o que atravessa as partes (o código novo usando o já auditado).

  **Branch com item adiado por parcial, com qualquer base ou sem base**: o pacote (e o de cada fatia) leva **tudo** o que os `pacote.md` das rodadas dela, no mesmo plano, deixaram para depois, com o plano (o arquivo) de cada item (rodadas achadas pela linha `Branch:` do veredito, mesmo fora de `$mb..HEAD`). O auditor confere cada item no código do HEAD, mesmo fora do delta: o que falta, ou está pela metade, é achado na branch (critério: a abertura de `entrega.md`, ou o de segurança que couber). Só não é achado: em nova parcial, o que o plano ainda adia, que continua na lista; e o que o dono tirou do plano ou deixou para outro PR, com a decisão no pacote. O pacote diz que isso vale também na contraprova: linha que não é da branch não refuta item prometido e não entregue. A lista que um pacote carrega segue valendo nas rodadas seguintes: monte-a antes de regravar o `pacote.md` de um mesmo commit.

  Na reauditoria, acrescente ao pacote os achados desse commit e o `git diff <sha auditado>..HEAD`. O auditor confere as correções e audita o delta e, fora dele, só o que o pacote mandar conferir. O pacote da reauditoria registra também o que o escritor relatou de processo (divergências, hook contornado, regra quebrada), para o auditor conferir o resíduo no diff.

Diff grande (mais de ~40 arquivos ou ~3.000 linhas): divida por domínio/pasta em até 4 fatias, um `pacote-<fatia>.md` cada, e um auditor por fatia em paralelo.

## 4. Auditor
Toda auditoria é de **alto risco**: auditores Opus com esforço `high` (worker com `--effort high`), auditor de segurança e contraprova de todo achado (etapa 5).

Despache o subagente `auditoria-pre-subida:auditor` (Opus, só leitura) com o pedido: "Audite o pacote em `<D>/pacote.md`." Grave a resposta em `$D/achados.md` (fatias: concatene) como veio, sem resumir nem reformatar: o `medir.py` lê os blocos `## A<k>`, que ficam inteiros também ao juntar listas. `achados.md` e `achados-seguranca.md` marcam que os auditores concluíram: só os grave com a resposta de todos os da rodada (todas as fatias; as de segurança concatenadas no segundo, mesmo que digam "Nenhum achado"); sem auditor, não os crie.
Se o ambiente impuser outro despachante para revisão (ex.: worker do Orca), use-o com o mesmo agente (`claude --agent auditoria-pre-subida:auditor`; na contraprova, `auditoria-pre-subida:verificador`) e o mesmo pedido, com o spec **começando** pela linha `Papel: auditor` (principal e de segurança) ou `Papel: verificador` — sem ela o despachante pode barrar o worker. Vale para o auditor, o auditor de segurança abaixo e o verificador.

**Auditor de segurança (sempre).** Em toda auditoria e reauditoria, despache **em paralelo** ao auditor principal uma segunda instância de `auditoria-pre-subida:auditor` com "Audite o pacote em `<D>/pacote.md` com foco: segurança." e grave a resposta em `$D/achados-seguranca.md`. Junte as duas listas em `achados.md`: mesmo Onde + mesmo critério = um achado só (fica o de caminho completo), numeração A<k> contínua. Com fatias, um auditor de segurança em cada fatia.

## 5. Contraprova
Com ao menos um achado "na branch", despache `auditoria-pre-subida:verificador` com "Contraprove `<D>/achados.md` com o pacote `<D>/pacote.md`." Grave em `$D/verificacao.md`. Achado REFUTADO sai; prioridade revista vale a do verificador, e irmão que ele apontar como faltando entra no achado. **INCONCLUSIVO** (o caminho fecha no código, mas depende de fato fora dele) segue para a etapa 6. Divergência que você não consegue decidir lendo o código: leve ao usuário.

## 6. Decisões do dono
**Todo achado na branch reprova, inclusive P3** (trava: etapa 3). Só sai com a ciência do dono, por pergunta interativa (`AskUserQuestion`, uma por achado, até 4 por vez), para decidir sem abrir o código: **o que está errado**, onde, o que acontece se ficar e quanto custa corrigir, com "corrigir" primeiro e recomendada. Vai a ele o achado com "Decisão do dono: sim" (inclusive `entrega § E6` ainda sem decisão) e todo achado que alguém queira deixar como está. Só a escolha expressa de manter tira o achado, e ela é registrada no veredito, com data. Resposta automática (todas as recomendadas, sem resposta real) não vale.

Achado **INCONCLUSIVO** vai na mesma rodada de perguntas, com o fato e como conferir (o `Fato a conferir` do verificador): "o fato se confirma" mantém o achado; "não se confirma" tira.

## 7. Veredito
**Suíte completa, só se os auditores aprovarem.** Com a validação ok, os auditores concluídos e nenhum achado na branch depois das etapas 5 e 6, marque `suite` e rode a suíte completa do projeto **uma vez**, no commit auditado, pela fila da máquina se houver, antes do APROVADO e do push. Falha segue a regra de teste que falhou (etapa 2). Diff só de documentação, ou projeto sem suíte: "não se aplica".

Grave `$D/veredito.md` — **a primeira linha é lida pelo hook**:
```
VEREDITO: APROVADO | REPROVADO | PARCIAL
Branch: <branch> · HEAD: <sha completo> · base: <base> @ <merge-base curto> · <data>
Nível: alto risco
Auditores: principal e segurança concluídos · <n> fatia(s) | incompletos (<qual faltou>) | nenhum (validação ou diff vazio)
Validação da stack: ok | falhou (<comando>)
Suíte completa: ok (<comando>) | falhou (<testes>) | não rodou (reprovado antes | parcial) | não se aplica (<motivo>)
Scanners: gitleaks <n|não rodou> · trufflehog <…> · semgrep <…> · dependências <…|não se aplica>
Na branch: <n> confirmados (P0 <a> · P1 <b> · P2 <c> · P3 <d>) · refutados <r> · inconclusivos <i>
Exceções decididas pelo dono: <nenhuma | A<k> ou E6 (<sha curto, se de rodada anterior>): o que está errado, arquivo:linha, ciência em AAAA-MM-DD; …>
Fora da conta: <só os ids de achados.md que não contam, separados por vírgula (ex.: A2, A5) | nenhum>

<os achados confirmados, no formato do auditor, com a prioridade final>

## Pré-existente (não reprova)
<lista do auditor>
```
`Na branch` conta o que fica depois das etapas 5 e 6, com a prioridade revista pela contraprova (inconclusivo que o dono manteve conta). `Fora da conta` lista os ids tirados por exceção do dono, inconclusivo descartado ou fusão com outro achado — não os refutados, que saem por `verificacao.md`. O `medir.py` confere os dois e avisa se a conta divergir. As exceções incluem as decididas antes desta rodada (E6 e rodadas anteriores), que não entram em `Fora da conta`.

APROVADO só com: validação ok, suíte completa ok (ou "não se aplica"), auditor principal **e** de segurança concluídos (em cada fatia) **e** zero achado confirmado na branch fora das exceções decididas pelo dono. A exceção é o diff vazio sem achado de scanner (etapa 1), sem o que auditar.

Mostre ao usuário uma tabela (achado · prioridade · arquivo:linha · correção em uma linha) e o veredito. Reprovado: corrigir na branch só o apontado, commitar e rodar esta skill de novo (etapa 3, Reauditoria), qualquer que seja a prioridade. Parcial: corrija e siga o plano (§ Auditoria parcial). **Na segunda reprovação da branch, pare antes de corrigir:** leve ao dono, por `AskUserQuestion`, a causa raiz e um plano. PARCIAL não conta como reprovação.

**Menos rodadas, não mais auditores.** Cada reauditoria custa uma auditoria. Por isso: (1) junte numa lista só os achados do auditor principal, do de segurança e as decisões do dono, e mande de uma vez ao escritor; (2) só reaudite depois da correção completa; (3) mantenha, por branch, o contador de rodadas e, a cada achado, se o escritor o pegaria sozinho com o guia e os critérios (esse registro mostra se o spec do escritor precisa mudar: `fluxo-orca:delegacao` § `padrao-do-escritor.md`); (4) correção que o worker de retomada não recebe (terminal sem a sessão) é reenviada a um escritor novo, não conta como rodada.

## 8. Depois de aprovado
Push, PR, comentário e merge são ações remotas: cada comando é aprovado antes pelo dono por `AskUserQuestion` (comando, alvo e efeito), nunca por pergunta solta no texto.
- Ao abrir o PR, inclua no corpo a linha `auditoria-pre-subida: APROVADO <sha completo>` e o resumo do veredito (com os scanners que não rodaram) e as exceções: quem mesclar em outra máquina passa pelo hook por esse marcador. Ele vale no começo da linha (não citado nem no meio de frase), no corpo de PR que não é de fork ou em comentário de dono, membro ou colaborador do repositório; em PR de fork, ponha-o em comentário de quem tem esse vínculo.
- PR já aberto e commit novo aprovado: o marcador e as exceções vão num comentário (`gh pr comment`).
- Merge local na base e push: o hook aceita o commit de merge cujo segundo pai foi aprovado e cujo primeiro pai já está no remoto (ou passa pela mesma regra).
