# auditoria-pre-subida

Plugin do Claude Code (pt-BR) que **audita a branch antes de subir**: o diff é conferido contra o guia de arquitetura do projeto, segurança e boas práticas da stack, e um verificador adversarial tenta derrubar os achados. Um hook bloqueia `gh pr create`, `gh pr merge` e o `git push` do agente para uma branch base enquanto o commit não tiver veredito aprovado.

Funciona em qualquer projeto (Laravel, Python, JS/TS), só com o Claude Code. Não precisa de Orca nem de outro plugin.

## Instalar

```
/plugin marketplace add VictorStochero/claude-plugins
/plugin install auditoria-pre-subida@stochero
```

Requisitos: Claude Code ≥ 2.1.172, `git` ≥ 2.31, `bash` (no Windows, o do Git for Windows) e `gh` autenticado para PR e merge.

## Ativar num projeto

Instalar não bloqueia nada: o hook só age em repositório que tenha o arquivo `.auditoria-pre-subida` na raiz ou numa branch base de qualquer remoto (`<remoto>/<base>`). Os outros projetos da máquina seguem como estão.

```
touch .auditoria-pre-subida
git add .auditoria-pre-subida && git commit -m "chore: ativa a auditoria antes de subir"
```

Versionado, o arquivo ativa a auditoria para todo o time que tiver o plugin. A skill `/auditoria-pre-subida:auditar` funciona em qualquer repositório, com ou sem o arquivo; sem ele, ninguém é obrigado a rodá-la.

## Usar

Com a branch commitada:

```
/auditoria-pre-subida:auditar            # base detectada (PR aberto, CLAUDE.md ou origin/HEAD)
/auditoria-pre-subida:auditar main       # base explícita
/auditoria-pre-subida:auditar main parcial: <ponto>   # ponto marcado no plano, no meio do trabalho
/auditoria-pre-subida:mapear             # cria ou atualiza o mapa de ameaças do projeto
```

O fluxo:
1. **Validação da stack** nos arquivos tocados (formatador, linter, análise estática e só os testes localizados; o Semgrep roda antes deles, sozinho). Se falhar, reprova sem gastar o auditor. Em seguida, os **scanners** (ver [Ferramentas opcionais](#ferramentas-opcionais)): gitleaks e TruffleHog commit a commit em `merge-base..HEAD` (pegam o segredo que entrou e saiu dentro da branch), audit de dependências se o diff tocou lockfile e Semgrep só no achado novo. Ferramenta ausente não reprova: o veredito registra "não rodou" e o usuário é avisado na conversa. Achado de scanner não reprova sozinho: o auditor o transforma em achado ou o descarta com motivo.
2. **Regras da base e mapa de ameaças**: o pacote leva as regras do projeto (guia de arquitetura, checklist, mapa de ameaças, `CLAUDE.md`/`AGENTS.md`, skills do projeto) **na versão do merge-base**; a branch não escreve as regras pelas quais é auditada. Mudar essas regras é decisão do dono (`entrega § E6`); sem decisão no pacote, vira achado. O **mapa de ameaças** (`<pasta do guia>/ameacas.md`, gerado por `/auditoria-pre-subida:mapear`) lista perfis, isolamento de dados, entradas, dados sensíveis, integrações e controles; o auditor usa os perfis como o "quem" do caminho de exploração.
3. **Auditor** (Opus, só leitura): confere o diff em cinco dimensões, cada uma com critérios numerados que vêm no plugin (`skills/auditar/criterios/`) e não dependem de outra instalação. Em paralelo, **em toda auditoria e em cada fatia**, um **auditor de segurança** percorre S1–S19 em cada entrada que o diff cria, altera ou cuja proteção ele muda. Não há nível por risco: toda auditoria é de alto risco (auditores `high` e contraprova de todo achado).
   - **Arquitetura** (`arquitetura.md`): o guia do projeto manda (`wiki/`, `docs/` ou `doc/` + `arquitetura`/`architecture`, com o checklist dele item a item); sem guia, valem 18 padrões recorrentes (teste de autorização com administrador, regra duplicada, migration com dado, regra em Observer, tela que grava direto, id público sem trava…).
   - **Segurança** (`seguranca.md`, S1–S19, seguindo o OWASP Top 10:2025 e o OWASP Top 10 for LLM Applications 2025; cada item traz a categoria no título): autorização no servidor em toda entrada, IDOR, listas e exports pelo mesmo predicado, injeção, XSS, atribuição em massa, upload, segredos, sessão/CSRF, SSRF, dependências, integridade de dado, lógica de negócio e estado, enumeração, uso posterior/lote/restauração, LLM e MCP, criptografia, log de segurança, falha aberta. Cada achado traz o caminho de exploração seta a seta (`arquivo:linha`).
   - **Boas práticas da stack** (`boas-praticas-laravel.md`, `-python.md`, `-js.md`): consultas, transação e lock, validação, migrations, filas, tipagem, testes, front. Em Laravel, o auditor lê também **a íntegra do `laravel-best-practices` e do `testing-best-practices`** do Laravel Boost v2.10.3 (em `criterios/`, a de testes na variante Pest ou PHPUnit do projeto), e as skills da stack que o projeto tiver (ex.: com Filament, `filament-security-audit` e as referências do `filament-planning`, quando instaladas no projeto).
   - **Ponytail** (`ponytail.md`, P1–P6, e **a íntegra do `ponytail` e do `ponytail-review`** em `criterios/ponytail/`): correto, seguro, aguenta carga, testado, rápido e enxuto — código que não precisava existir, reuso do que já há no repositório, abstração sem uso, duplicação.
   - **Entrega** (`entrega.md`, E1–E6): escopo (cada trecho do diff ligado ao pedido), comportamento preservado em refatoração, sintaxe e estática que a validação não cobriu, evidência de navegador (perfil real, antes × depois, ação exercitada), integração externa testada de verdade (`Http::fake` não basta) e mudança nas regras da auditoria (guia, checklist, `CLAUDE.md`, skills, allowlist de scanner: a branch é auditada pelas regras da base, e mudá-las depende de decisão do dono). O auditor é só leitura: confere a evidência que a sessão principal põe no pacote.

   Cada achado traz arquivo:linha, evidência, o critério citado, prioridade P0–P3, correção, teste e se depende de decisão do dono.
4. **Verificador** (Opus, só leitura): tenta refutar cada achado, refazendo o caminho de exploração seta a seta. Só fica o que resistir; o que depende de fato fora do código (configuração de produção, serviço externo) volta como **inconclusivo**, com o fato e como conferir.
5. **Decisões do dono** e inconclusivos viram perguntas interativas. Achado só deixa de reprovar com a ciência do dono, com "corrigir" recomendado; ela fica no veredito e no PR, com data.
6. **Veredito** em `.git/auditoria/<sha>/veredito.md`: qualquer achado confirmado no que a branch toca reprova, P3 como os outros. Dívida pré-existente é listada e não reprova. Com os auditores aprovando, a suíte completa roda uma vez, no commit auditado, antes do APROVADO.

Em diff que toca trava (hook que barra comando), reprova o que falha no uso comum, barra à toa ou perde dado; forma rara de escrever o comando vira limite documentado.

Reprovou: corrija, commite e rode de novo, qualquer que seja a prioridade dos achados; na segunda reprovação da branch, a causa raiz e um plano vão ao dono antes da correção. A reauditoria confere as correções e olha só o que mudou desde o último commit auditado por completo (auditor principal e de segurança, em todas as fatias), em paralelo ao resto da validação e aos scanners (o Semgrep e os testes localizados rodam antes); sem um assim — inclusive quando as rodadas anteriores são de antes da 1.8.0 ou caíram na validação —, a auditoria é completa.

**Auditoria parcial**: nos pontos que o plano marcar, antes de o resto ser escrito em cima. Mesmos auditores e contraprova; o que o plano deixou para depois não é achado, e a suíte completa não roda. O veredito é sempre `PARCIAL`: não libera PR, merge nem push na base, e não conta como reprovação. Os achados são corrigidos antes da próxima tarefa. A auditoria seguinte confere as correções e olha só o que veio depois, incluindo o que atravessa as partes, na ordem normal (sem paralelo). O que ficou para depois é cobrado no HEAD em toda auditoria posterior, mesmo fora do que mudou: só não é achado o que uma nova parcial ainda adia, ou o que o dono tirou do plano ou deixou para outro PR.

## O que o hook bloqueia

Só em repositório ativado (acima). O hook lê os comandos das ferramentas Bash, PowerShell e Monitor. `VEREDITO: PARCIAL` não vale como aprovado.

| Comando do agente | Exige |
|---|---|
| `git push` para branch base | veredito APROVADO do commit enviado, ou commit que já está nessa mesma base do remoto; merge local vale pelo segundo pai aprovado se o primeiro já estiver nessa mesma base do remoto (ou passar pela mesma regra) |
| `git push --no-verify` | barrado em qualquer branch: pularia a conferência; as formas que escapam estão nos limites |
| `gh pr create` (ou `new`) | veredito do `--head`; sem ele, ou se não der para saber qual é, do `HEAD` |
| `gh pr merge` | veredito local do head do PR, ou o marcador no PR (merge feito em outra máquina) |
| `gh pr merge --auto` | sempre barrado: mescla depois commits que ninguém auditou |

Branch de trabalho, tag e apagar branch são livres. Bases padrão: `main master homologacao desenvolvimento develop production producao staging` e a `origin/HEAD` do repositório. Para trocar, defina `AUDITORIA_BASES` (separadas por espaço) no `env` do `settings.json`.

### O envio (`git push`)

Quem confere é o `pre-push` do git, que recebe do próprio git o remoto, a branch e o commit: a forma do comando não importa. Quando o agente roda um comando com `git push`, o hook instala ou atualiza, no repositório da pasta da sessão e das pastas trocadas com `cd` ou `git -C`:

- `<git-common-dir>/auditoria/pre-push`: a trava;
- `.git/hooks/pre-push`: um atalho para ela. Worktrees compartilham os dois.

O gancho só age com `CLAUDE_CODE_CHILD_SESSION` no ambiente, que o Claude Code põe no que as ferramentas e os hooks dele abrem. O push de pessoa num terminal, inclusive o integrado das extensões de IDE, não muda (exceção nos limites). Em Claude Code anterior à 2.1.172 a variável não existe, e o push do agente é barrado com o aviso para atualizar. O gancho também roda no `--dry-run`, que por isso é barrado igual.

**Já existe um `pre-push`** (git-lfs, husky, `core.hooksPath`): a trava não mexe nele. Ela barra o push do agente e mostra as linhas a colar. Elas vão logo depois do `#!`, antes de qualquer linha que leia a entrada, e o arquivo precisa ser executável. As linhas só agem em repositório com o `.auditoria-pre-subida` na raiz do worktree ou com a trava já instalada; nos outros o push segue, também num gancho global. No husky, o arquivo é o `.husky/pre-push`. Sem o `.husky/_/pre-push` (dependências não instaladas), o git não roda gancho nenhum: o push do agente é barrado até instalar as dependências ou rodar o script `prepare` do projeto. Num gancho versionado, as linhas valem para todo o time: num projeto ativado, quem usa o Claude Code sem o plugin terá o push recusado.

**Para remover**: apague `.git/hooks/pre-push` (se for o atalho da trava) ou as linhas coladas, e `.git/auditoria/pre-push`. Desligar o plugin não remove o que já foi instalado.

Ferramenta que instala gancho depois (`git lfs install`, lefthook, pre-commit) pode encontrar o atalho: apague-o, instale a ferramenta e cole as linhas.

Limites do envio:

- `git -c core.hooksPath=…`, `git config core.hooksPath` no mesmo comando, `git send-pack` e `gh api` não passam pelo gancho; `HUSKY=0` pula o do husky.
- Sem `CLAUDE_CODE_CHILD_SESSION` o gancho não age: `sudo`, `env -i`, `env -u CLAUDE_CODE_CHILD_SESSION` e `CLAUDE_CODE_CHILD_SESSION= git push` passam. `AUDITORIA_BASES=… git push` na própria linha troca as bases.
- O push dentro de um tmux que já estava aberto antes não tem a marca e passa.
- Um terminal aberto de dentro do Claude Code herda a variável e conta como agente. Quanto ao comando com `!`, a documentação não diz se recebe a variável, e não foi testado.
- O primeiro push de um repositório sem o gancho passa se o hook não descobrir a pasta: clone novo acessado por `cd` com variável ou pasta com espaço, `git clone … && cd … && git push`, ou push feito por dentro de um script.
- Com `pre-push` alheio e com `--no-verify`, o push é achado pelo texto: lançador fora da lista abaixo, `timeout "$T"` ou `--git-dir <pasta>` escapam, `--no-verify` vindo de variável ou do `xargs` também. Não é visto o `--no-verify` escrito depois de `$( )` dentro de `$( )`, de `(…)` do PowerShell, de `;`, `&`, `|` ou parêntese entre aspas, ou de `$( )` com `git.exe`; escrito logo depois de `push`, é barrado. E linha de heredoc ou de mensagem que começa pelo push conta como push. O texto também não acha `git -c chave="a b"`, `git -C "pasta com espaço"` nem apelido do git (`git p`).
- Com `pre-push` alheio sem as linhas, a pasta que o hook não descobre (`cd` com variável, `bash -c "cd … && git push"`) escapa em todo envio, não só no primeiro.
- Com as linhas num gancho global, uma branch sem o arquivo de ativação, num clone sem o script, sobe sem conferência, mesmo com o arquivo na base.
- Em Claude Code anterior à 2.1.172, o aviso de versão também depende do texto: o push que o hook não acha (essas formas, dentro de um script ou em pasta não descoberta) passa, sempre, porque o gancho não reconhece o agente.
- Commit que já está nessa mesma base do remoto sobe, mesmo que o push recue a branch.

### O `gh`, pelo texto do comando

O merge acontece no GitHub, então `gh pr create` e `gh pr merge` são lidos antes de rodar.

O marcador é a linha `auditoria-pre-subida: APROVADO <sha>`, no corpo de PR que não é de fork ou em comentário de dono, membro ou colaborador. Ela tem de começar a linha (vale com marcador de lista, negrito ou crase); citada (`>`) ou no meio de frase não vale.

No `gh pr merge`, o número do PR e o `-R` vêm logo depois de `merge`, antes de qualquer opção com valor (`--body`, `--subject`, `--body-file`, `--match-head-commit`, `--author-email`). Sem número e sem nada disso, o conferido é o PR da branch atual. Barra quando falta o número: antes dessas opções, de comentário (`#`), variável, `$(…)`, crase ou linha continuada, no `xargs`, e depois de `gh pr checkout`, `git checkout` ou `git switch` no mesmo comando. A leitura do PR tem 10 s no total; estourou, barra, e basta repetir. Com `-R`/`--repo` (ou `GH_REPO=` no comando), o PR conferido é o do repositório indicado.

O comando é visto também depois de `do`, `then`, `if`, `while`, `!`, `{`, `&`, `try`, `catch`, `finally`, `else`, de `VAR="a b"` e de `time`, `timeout`, `env`, `command`, `exec`, `nohup`, `nice`, `sudo`, `xargs`, `bash -c` e `eval`.

Limites do `gh`:

- Não são vistos `gh api …/merge`, `gh pr -R dono/repo merge`, `export GH_REPO`, apelidos, outros lançadores (`setsid`, `find -exec`, `timeout "$T"`), comando entre crases, `{gh` colado, `sudo -u git git …` nem `VAR="a $(x) b"`, `VAR="a;b"` (separador sem espaço) ou `bash -c 'VAR="a b" gh …'`.
- Também não são vistos `$r = gh pr merge 12` e `function f { … }` no PowerShell, nem o executável entre aspas (`"gh" pr merge 12`).
- Barram à toa: `MSG="veja; gh pr merge 12" git status` (depois de `;`, `&&`, `|` ou parêntese, o texto do valor é lido como comando) e `git commit -m 'explica $(gh pr merge 12)'`.
- O `$( )` de um comando git e o valor de `VAR="…"` são lidos no fim da linha: em `git tag -m "$(gh pr merge 12)" && cd ../outro` e em `echo "sobe X=" && gh pr merge 12 && echo " fim" && cd ../outro`, vale a pasta do `cd`. Em `(cd ../repo && git log "$(gh pr create --fill)")`, vale a pasta de fora do parêntese.
- Uma linha com milhares de `VAR="a b"`, ou de `$( )` num mesmo git, passa dos 20 s do hook, e hook morto não bloqueia.
- Pasta: o `cd` vale quando a pasta existe e é literal. Com variável, `$(…)`, espaço no nome, `cd -`, `popd` ou depois de `bash -c`/`sudo`, vale a anterior. Parêntese solto em texto pode confundir o `(cd …)`. `\n` em caminho do Windows é lido como quebra de linha.
- `git commit && gh pr create` confere o commit de antes (o merge confere de novo). Um `--head <branch>` citado no `--body` é conferido no lugar do `HEAD`.
- `git checkout -- arquivo && gh pr merge` sem número barra à toa.
- Citar `--auto` no `--body` do próprio merge barra (use `--body-file`). Com opção com valor ou corte, `--auto` em qualquer ponto do comando barra. `--auto=1` passa. `--disable-auto` só vale antes de qualquer opção com valor. O `--auto` e o `-R` escritos num `VAR="…"` ou no `$( )` de um git também contam.
- Um `-R` depois de opção com valor barra, mesmo em outro trecho (`&& grep -R`), salvo se o `-R` do merge já veio antes; aí um segundo `-R` escondido por um corte não é visto. `-R "$VAR"` barra.
- O merge depois de `xargs -d '\n'`, e o `(…)` no lugar do PR no PowerShell, conferem o PR da branch. A ativação é a da pasta, mesmo com `-R`.
- Marcador dentro de bloco de código de quem tem vínculo vale; `MEMBER` é vínculo com a organização, não garante escrita.
- Bash 3.2 (macOS) e Git Bash não foram testados.

### Desligar num projeto

Tire o `.auditoria-pre-subida` da branch base, por um commit auditado. Apagá-lo só na branch de trabalho não desliga: o arquivo numa base de qualquer remoto (`<remoto>/<base>`, como ficou no último `git fetch`) também ativa. Num clone que nunca buscou a base (`--single-branch` de outra branch), essa checagem não tem o que ler até um `git fetch <remoto> <base>`. Na máquina inteira, `/plugin disable auditoria-pre-subida@stochero`, mais a remoção do gancho já instalado (acima).

## Ferramentas opcionais

Os scanners da etapa 1 usam o que estiver instalado; ausente → o veredito registra "não rodou: <ferramenta> não instalada" e a auditoria segue. Ao baixar binário, confira checksum ou assinatura (scanner também sofre ataque de cadeia de suprimentos).

| Ferramenta | Para quê | Instalar |
|---|---|---|
| [gitleaks](https://github.com/gitleaks/gitleaks) | segredos commit a commit | `winget install Gitleaks.Gitleaks` · `brew install gitleaks` · binário do release |
| [TruffleHog](https://github.com/trufflesecurity/trufflehog) | segredos commit a commit, com verificação | `brew install trufflehog` · binário do release do GitHub, conferindo o `checksums.txt` |
| [Semgrep](https://semgrep.dev) | pistas de código inseguro (nunca veredito) | `pip install semgrep` · `brew install semgrep` |
| `pip-audit` | dependências Python | `pip install pip-audit` |

No Linux ou macOS com [mise](https://mise.jdx.dev), as quatro sem sudo: `mise use -g gitleaks trufflehog uv` e depois `mise use -g semgrep pipx:pip-audit` (as duas últimas se instalam pelo `uv`).

`composer audit`, `npm audit`, `pnpm audit` e `yarn npm audit` já vêm com o gerenciador de pacotes.

- **TruffleHog verifica o segredo**: a verificação, ligada por padrão, consulta a API do provedor da chave. O JSON dele traz o segredo em claro; fica só em `.git/auditoria/<sha>/`, e achados e veredito nunca o copiam.
- **Semgrep no Windows**: a pasta `Scripts` do Python precisa estar no `PATH`; o `semgrep.exe` chama o `pysemgrep`. As regras vêm do registro (`p/security-audit`, `p/php`…), então precisa de rede; as métricas ficam desligadas (`--metrics=off`).

## Prioridades

- **P0**: segurança explorável ou perda de dado.
- **P1**: bug visível, integridade com janela real, regressão.
- **P2**: arquitetura que aumenta o risco.
- **P3**: organização, nomes, comentários, código morto.

## Medição

Cada rodada, aprovada ou não, grava o veredito e o tempo por etapa, os tokens por agente e os achados em `.git/auditoria/<sha>/metricas.json`, com uma linha por commit em `.git/auditoria/metricas.tsv`. Precisa de Python 3; sem ele a auditoria segue e avisa que não mediu. O `medir.py` também avisa quando falta o veredito, quando há achado que ele não conseguiu ler e quando a contagem não bate com a linha `Na branch` do veredito, no formato da skill (para mais ou para menos, no total ou por prioridade), ou com o placar de refutados e revistos da contraprova. A contagem usa a prioridade revista pela contraprova e ignora os refutados e os ids da linha `Fora da conta` do veredito. Os tokens vêm dos registros de sessão do Claude Code em `~/.claude` e `~/.claude-*`; outras pastas de conta entram por `MEDIR_CONFIG_DIRS`. Agentes de outra família (ex.: Codex) não são medidos.

## Desenvolvimento

```
bash tests/hook.sh
bash tests/medir.sh
```

## Licença

MIT © Victor Stochero. Incluídos sem alteração, cada um com sua licença ao lado:
- `skills/auditar/criterios/laravel-best-practices/` e `testing-best-practices/` — skills do [Laravel Boost](https://github.com/laravel/boost) v2.10.3, MIT © Taylor Otwell, renderizadas dos templates como o `boost:install` faz;
- `skills/auditar/criterios/ponytail/` — `ponytail` e `ponytail-review` de [DietrichGebert/ponytail](https://github.com/DietrichGebert/ponytail) v5.3.2, MIT © DietrichGebert.

## Atualizar os critérios de terceiros

1. Ponytail: copie `skills/ponytail/SKILL.md` e `skills/ponytail-review/SKILL.md` da última release para `criterios/ponytail/ponytail.md` e `ponytail-review.md`.
2. Boost: baixe `.ai/laravel/skill/laravel-best-practices/` e `.ai/laravel/skill/testing-best-practices/` da última release e renderize os templates `.blade.php` com o `manutencao/renderiza-boost.php` (usa o Blade de qualquer projeto Laravel; mesmo pipeline do Boost):
   ```
   php manutencao/renderiza-boost.php <projeto>/vendor/autoload.php <origem>/laravel-best-practices skills/auditar/criterios/laravel-best-practices pest
   php manutencao/renderiza-boost.php <projeto>/vendor/autoload.php <origem>/testing-best-practices skills/auditar/criterios/testing-best-practices/pest pest
   php manutencao/renderiza-boost.php <projeto>/vendor/autoload.php <origem>/testing-best-practices skills/auditar/criterios/testing-best-practices/phpunit phpunit
   ```
3. Atualize as versões citadas aqui e nos `criterios/*.md`, e suba a versão do `plugin.json`.
