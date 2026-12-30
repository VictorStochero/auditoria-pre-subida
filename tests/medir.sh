#!/bin/bash
# Prova do medir.py com uma auditoria e registros de sessão de mentira.
# Uso: bash tests/medir.sh
raiz=$(cd "$(dirname "$0")/.." && pwd)
py=$(command -v python3 || command -v python) || { echo "FALHA sem python"; exit 1; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
sha=0123456789abcdef0123456789abcdef01234567
d=$tmp/repo/auditoria/$sha
mkdir -p "$d" "$tmp/conta/projects/p/s1/subagents"
printf '1000\tinicio\n1060\tauditor\n1360\tveredito\n1420\tfim\n' > "$d/tempos.tsv"
printf 'VEREDITO: REPROVADO\nBranch: feat/x · HEAD: %s · base: dev\nNível: normal (tela)\n' "$sha" > "$d/veredito.md"
printf '## A1 — um\n- Escopo: na branch\n- Dimensão: segurança\n- Prioridade: P1 — x\n\n## A2 — dois\n- Escopo: na branch\n- Dimensão: ponytail\n- Prioridade: P3 — x\n' > "$d/achados.md"
printf '## A2\n- Resultado: REFUTADO\n' > "$d/verificacao.md"

uso() { printf '{"type":"assistant","timestamp":"1970-01-01T00:%s:00Z","message":{"id":"%s","usage":{"input_tokens":10,"cache_read_input_tokens":100,"output_tokens":%s},"content":[%s]}}\n' "$1" "$2" "$3" "$4"; }
principal=$tmp/conta/projects/p/s1.jsonl
{
    uso 10 velho 999 ''   # antes do início: fora da conta
    uso 18 m1 1 '{"type":"tool_use","name":"Bash","input":{"command":"echo >> \"$D/tempos.tsv\""}}'
    uso 18 m1 5 "{\"type\":\"tool_use\",\"name\":\"Write\",\"input\":{\"file_path\":\"/r/auditoria/$sha/pacote.md\"}}"
} > "$principal"
{
    printf '{"type":"user","message":{"content":"Audite o pacote em `/r/auditoria/%s/pacote.md`."}}\n' "$sha"
    uso 19 a1 20 ''
} > "$tmp/conta/projects/p/s1/subagents/agent-1.jsonl"
printf '{"type":"user","message":{"content":"outra tarefa"}}\n' > "$tmp/conta/projects/p/outra.jsonl"

saida=$(HOME=$tmp/casa MEDIR_CONFIG_DIRS=$tmp/conta CLAUDE_CONFIG_DIR= "$py" "$raiz/skills/auditar/medir.py" "$d") || { echo "FALHA medir.py"; exit 1; }
echo "$saida"
falhas=0
confere() { if "$py" -c "import json,sys; m=json.load(open(sys.argv[1],encoding='utf-8')); sys.exit(not ($2))" "$d/metricas.json"; then echo "ok   $1"; else echo "FALHA $1"; falhas=$((falhas + 1)); fi; }
confere "tempo por etapa" "m['segundos_total']==420 and m['segundos_por_etapa']['auditor']==300"
confere "sessão principal sem repetir mensagem" "m['tokens']['sessao-principal']['saida']==5"
confere "auditor separado" "m['tokens']['auditor']['saida']==20"
confere "refutado fora da conta" "[a['prioridade'] for a in m['achados']]==['P1']"
confere "rodada e nível" "m['rodada']==1 and m['nivel']=='normal'"

# Variações reais de achados.md e rodada sem veredito.
roda() { # nome, conteúdo de achados.md → $d e $saida
    d=$tmp/$1/auditoria/$sha; mkdir -p "$d"; printf '%b' "$2" > "$d/achados.md"
    saida=$(HOME=$tmp/casa MEDIR_CONFIG_DIRS=$tmp/conta CLAUDE_CONFIG_DIR= "$py" "$raiz/skills/auditar/medir.py" "$d")
}
diz() { if printf '%s' "$saida" | grep -q "$2"; then r=sim; else r=nao; fi; if [ $r = "$1" ]; then echo "ok   $3"; else echo "FALHA $3"; falhas=$((falhas + 1)); fi; }

roda variacoes '## A1 P1 entrega — Decisão do dono: sim\n\n## A2 — dois\n- Escopo: na branch · Dimensão: ponytail · Critério: x\n- Prioridade: P2.\n\n## A3 — três\n- Dimensão: arquitetura · Prioridade proposta: P3 (y)\n\n## A4 — antigo\n- Escopo: pré-existente\n- Prioridade: P0\n'
confere "prioridade no título, campos na mesma linha e ponto final" "[a['prioridade'] for a in m['achados']]==['P1','P2','P3'] and m['achados'][1]['dimensao']=='ponytail'"
diz nao 'nenhum achado foi lido' "formato lido não avisa"

roda solto 'Um achado P2 de entrega: quebra teste.\n'
diz sim 'AVISO: nenhum achado foi lido' "achados.md com conteúdo e nada lido"
diz sim 'AVISO: veredito não lido' "rodada sem veredito.md"
diz nao 'tokens não medidos para: auditor' "rodada sem pacote não cobra auditor"

s=$tmp/sem-seguranca/auditoria/$sha; mkdir -p "$s" && touch "$s/pacote.md" && cp "$tmp/repo/auditoria/$sha/tempos.tsv" "$s/"
roda sem-seguranca 'Nenhum achado na branch.\n'
diz sim 'tokens não medidos para: auditor-seguranca\.' "com pacote, cobra só o auditor de segurança que faltou"

roda contraprova '## A1 — um\n- Escopo: na branch\n- Resultado: erro 500 na tela\n- Prioridade: P1 — x\n\n## A1\n- Resultado: CONFIRMADO\n- Prioridade: mantida P1\n'
confere "bloco de contraprova dentro de achados.md não conta em dobro" "len(m['achados'])==1"

roda limpa '# Auditoria\nResumo: 0 achados na branch.\n\nNenhum achado na branch.\n'
diz nao 'nenhum achado foi lido' "auditoria sem achado não avisa"
# Despacho por worker: sessão própria, preâmbulo do despachante antes do pedido, que começa por "Papel:".
worker() { # nome, pedido
    mkdir -p "$tmp/worker/projects/p"
    {
        printf '{"type":"user","message":{"content":"You are a dispatched worker. Task ID: task_1\\n=== TASK ===\\n%s"}}\n' "$2"
        uso 19 "$1" "${#1}" ''
    } > "$tmp/worker/projects/p/$1.jsonl"
}
worker principal "Papel: auditor\\\\nAudite o pacote em \`/r/auditoria/$sha/pacote.md\`."
worker seguranca "Papel: auditor\\\\nAudite o pacote em \`/r/auditoria/$sha/pacote.md\` com foco: segurança."
worker contra "Papel: verificador\\\\nContraprove \`/r/auditoria/$sha/achados.md\` com o pacote \`/r/auditoria/$sha/pacote.md\`."
d=$tmp/repo/auditoria/$sha
HOME=$tmp/casa MEDIR_CONFIG_DIRS=$tmp/worker CLAUDE_CONFIG_DIR= "$py" "$raiz/skills/auditar/medir.py" "$d" >/dev/null
confere "worker com linha Papel: cada papel reconhecido" "{p: t['saida'] for p, t in m['tokens'].items()}=={'auditor':9,'auditor-seguranca':9,'verificador':6}"

# Formatos levantados nas auditorias reais (e as variações deles que a contagem perderia).
grava() { mkdir -p "$tmp/$1/auditoria/$sha"; printf '%b' "$3" > "$tmp/$1/auditoria/$sha/$2"; } # nome, arquivo, conteúdo
prios() { echo "[a['prioridade'] for a in m['achados']]==[$1]"; }
um='## A1 — um\n- Escopo: na branch\n- Prioridade: P1\n'

roda recuado '  ## A1 — um\n  - Escopo: na branch\n  - Dimensão: segurança\n  - Prioridade: P0\n\n  ## A2 — dois\n  - Escopo: pré-existente\n  - Prioridade: P1\n\n# Auditoria — segurança\nNenhum achado na branch.\n'
confere "relatório recuado (colado do worker_done)" "$(prios "'P0'")"

roda prefixo "$um"'\n## S-A1 — dois\n- Escopo: na branch\n- Prioridade: P2\n\n### G-A2 (geral)\n- Escopo: na branch\n- Prioridade: P3\n'
confere "cabeçalho com prefixo e em outro nível" "$(prios "'P1','P2','P3'")"

grava ref-recuado verificacao.md '  ## A1\n  - Resultado: REFUTADO\n'
roda ref-recuado "$um"
confere "refutado recuado" "$(prios "")"

grava ref-linha verificacao.md '- A1: REFUTADO. A Policy barra.\nS-A2 **REFUTADO**\n'
roda ref-linha "$um"'## S-A2 — dois\n- Escopo: na branch\n- Prioridade: P2\n'
confere "refutado em linha solta" "$(prios "")"

grava ref-prefixo verificacao.md '## S-A1\n- Resultado: REFUTADO\n'
roda ref-prefixo "$um"'## S-A1 — dois\n- Escopo: na branch\n- Prioridade: P2\n'
confere "refutar S-A1 não derruba A1" "$(prios "'P1'")"

grava ids verificacao.md '## Aa6\n- Resultado: REFUTADO\n'
roda ids '## Aa6\n- Escopo: na branch\n- Prioridade: P0\n\n## G9 — grupo\n- Escopo: na branch\n- Prioridade: P2\n\n## V22\n- Escopo: na branch\n- Prioridade: P3\n'
confere "ids com letra de fatia e de grupo" "$(prios "'P2','P3'")"

roda antigo "$um"'\n## Pré-existente (não reprova)\n- Prioridade: P2\n'
diz nao 'AVISO: bloco' "seção de pré-existente com campo não avisa"

roda sem-id "$um"'\n## Achado 2 — outro formato\n- Escopo: na branch\n- Prioridade: P2\n'
diz sim 'AVISO: bloco de achado não lido' "cabeçalho sem id ao lado de um lido"

roda negrito "$um"'\n**A2 — outro formato**\n- Escopo: na branch\n- Prioridade: P2\n'
diz sim 'AVISO: bloco de achado não lido' "dois achados num bloco só"

roda solta "$um"'\nA2 (P2, entrega): quebra teste.\nNenhum achado na branch.\n'
diz sim 'AVISO: bloco de achado não lido' "linha solta de achado que não virou bloco"

grava placar verificacao.md 'Placar: 1 confirmados · 1 refutado\n## A1\n- Resultado refutado, ver abaixo\n'
roda placar "$um"
diz sim 'AVISO: a contraprova declara 1 refutado' "placar diz refutado que não foi lido"

grava menos veredito.md 'VEREDITO: REPROVADO\nNa branch: 3 confirmados (P0 0 · P1 3)\n'
roda menos "$um"
diz sim 'AVISO: o veredito declara 3 confirmados (P1 3) e foram contados 1' "veredito com mais achados que os lidos"

grava repetido verificacao.md '## A1\n- Resultado: REFUTADO\n'
roda repetido "$um""$um"
diz sim 'AVISO: id repetido' "refutação que derruba dois achados"

grava normal veredito.md 'VEREDITO: REPROVADO\nNa branch: 1 confirmados (P1 1) · refutados 0\n'
grava normal verificacao.md 'Placar: 1 confirmados · 0 refutados\n## A1\n- Resultado: CONFIRMADO\n'
roda normal "Resumo: A1 (P1) é o único. Todos \"Escopo: na branch\".\\nA1 (P1): resumo do bloco abaixo.\\n$um- Evidência: x\\n\\n## Achados anteriores\\n- A1: corrigido em abc\\n- A2 (P2, x): não corrigido\\n"
diz nao 'AVISO: \(bloco\|a contraprova\|o veredito declara\|id repetido\|a linha\|nenhum\)' "formato normal não avisa"

# Tudo o que verificador.md e a skill geram e muda a contagem.
achado() { printf '## %s — t\\n- Escopo: na branch\\n- Prioridade: %s\\n\\n' "$1" "$2"; }
bloco() { printf '## %s\\n- Resultado: %s\\n- Prova: x\\n- Prioridade: %s\\n\\n' "$1" "$2" "$3"; }
placar() { printf 'Placar: 1 confirmados · %s refutados · 0 inconclusivos · %s com prioridade revista\\n\\n' "$1" "$2"; }

grava revista verificacao.md "$(placar 0 1)$(bloco A1 CONFIRMADO 'revista P1 → P3, motivo')"
roda revista "$(achado A1 P1)"
confere "prioridade revista vale a da contraprova" "$(prios "'P3'")"
diz nao 'AVISO: a contraprova' "revisão aplicada não avisa"

grava formas verificacao.md "$(bloco A1 CONFIRMADO 'revista de P2 para P1: visível')$(bloco A2 CONFIRMADO 'revista para P2 (passa de P3 para P2)')$(bloco A3 CONFIRMADO 'mantida P2 (A3). A9 revista de P3 para P1')$(bloco A4 'CONFIRMADO EM PARTE' 'as fatias divergem; fica P3 (revista P2 → P3)')$(bloco A5 CONFIRMADO 'revista P1 -> P0')"
roda formas "$(achado A1 P2)\\n$(achado A2 P3)\\n$(achado A3 P2)\\n$(achado A4 P2)\\n$(achado A5 P1)"
confere "formas reais de revisão" "$(prios "'P1','P2','P2','P3','P0'")"

grava linha verificacao.md '- A1: CONFIRMADO, revista P1 → P2 (x).\nA2 INCONCLUSIVO, P3 mantida. Arquivo.cs:1 (ver P0 antigo)\n'
roda linha "$(achado A1 P1)\\n$(achado A2 P2)"
confere "revisão em linha solta; inconclusivo conta" "$(prios "'P2','P3'")"

grava mantida verificacao.md "$(bloco A1 CONFIRMADO 'mantida P1')$(bloco A2 CONFIRMADO 'mantida P2')"
roda mantida "$(achado A1 P1)\\n$(achado A2 '')\\n$(achado A1 P3)"
confere "mantida não sobrescreve; só preenche o que não foi lido" "$(prios "'P1','P2','P3'")"
diz nao 'AVISO: id repetido' "id repetido sem mudança não avisa"

grava cai verificacao.md "$(placar 1 1)$(bloco A1 CONFIRMADO 'revista P1 → P2')$(bloco A2 REFUTADO 'revista P2 → cai (refutado)')"
roda cai "$(achado A1 P1)\\n$(achado A2 P2)"
confere "revista para cai: sai como refutado" "$(prios "'P2'")"
diz nao 'AVISO: a contraprova' "placar com refutado e revista não avisa"

grava semid verificacao.md "$(placar 0 2)$(bloco A1 CONFIRMADO 'revista P1 → P2')$(bloco G5 CONFIRMADO 'revista P2 → P1')"
roda semid "$(achado A1 P1)"
diz sim 'AVISO: a contraprova declara 2 prioridade(s) revista(s) e 1' "revisão sem achado de mesmo id avisa"

grava fora veredito.md 'VEREDITO: REPROVADO\nExceções decididas pelo dono: nenhuma (A1 corrigido antes)\nFora da conta: A2, A3, S-A1\nNa branch: 2 confirmados (P0 0 · P1 1 · P2 0 · P3 1)\n'
roda fora "$(achado A1 P1)\\n$(achado A2 P2)\\n$(achado A3 P2)\\n$(achado S-A1 P0)\\n$(achado A4 P3)"
confere "exceção, fundido e inconclusivo descartado saem pela linha Fora da conta" "$(prios "'P1','P3'")"
diz nao 'AVISO: \(o veredito\|a linha\)' "conta igual ao veredito não avisa"

grava nada veredito.md 'Fora da conta: nenhum\nExceções decididas pelo dono: A1 (x)\n'
roda nada "$(achado A1 P1)"
confere "Fora da conta: nenhum não tira nada" "$(prios "'P1'")"

grava errado veredito.md 'Fora da conta: A7\n'
roda errado "$(achado A1 P1)"
diz sim 'AVISO: a linha Fora da conta cita A7' "id que não existe avisa"

grava mais veredito.md 'VEREDITO: APROVADO\nNa branch: 0 confirmados em aberto\n'
roda mais "$(achado A1 P1)"
diz sim 'AVISO: o veredito declara 0 confirmados' "contou mais que o veredito"

grava porprio veredito.md 'VEREDITO: REPROVADO\nNa branch: 2 confirmados (P1 1 · P3 1)\n'
roda porprio "$(achado A1 P1)\\n$(achado A2 P1)"
diz sim 'AVISO: o veredito declara 2 confirmados (P1 1 · P3 1) e foram contados 2 (P1 2)' "mesmo total, prioridades diferentes"

codigo='## A1 — t\n- Escopo: na branch\n- Evidência:\n```sh\n# comentário\n## Título dentro do código\n- Prioridade: P0\n```\n    # comentário recuado\n# comentário sem cerca\n- Prioridade: P2\n'
roda codigo "$codigo"
confere "linha com # em código não corta o bloco" "$(prios "'P2'")"
diz nao 'AVISO: \(bloco\|há achado\)' "trecho de código não gera aviso"

roda cercado "\`\`\`\\n$(achado A1 P1)\\n$(achado A2 P2)\\n\`\`\`\\n"
confere "relatório inteiro dentro de cerca ainda é lido" "$(prios "'P1','P2'")"

# Parcial: veredito e contagem no histórico; parcial, reprovada e aprovada na mesma branch dão uma linha por commit.
shafixo=$sha
rodada() { # sha-curto, veredito, confirmados, P1, achados.md
    sha=$(printf '%040d' "$1")
    mkdir -p "$tmp/fases/auditoria/$sha"
    printf 'VEREDITO: %s\nBranch: feat/p · HEAD: %s · base: dev\nNível: alto risco\nNa branch: %s confirmados (P0 0 · P1 %s · P2 0 · P3 0)\n' "$2" "$sha" "$3" "$4" > "$tmp/fases/auditoria/$sha/veredito.md"
    roda fases "$5"
    diz nao 'AVISO: \(bloco\|a contraprova\|o veredito\|a linha\|id repetido\|nenhum\|há achado\)' "rodada $1 $2 sem aviso indevido"
}
rodada 1 PARCIAL 1 1 "$um"
rodada 2 PARCIAL 0 0 'Nenhum achado na branch.\n'
rodada 3 REPROVADO 1 1 "$um"
rodada 4 APROVADO 0 0 'Nenhum achado na branch.\n'
sha=$shafixo
# colunas: rodada, veredito, P0, P1
obtido=$(tail -n +2 "$tmp/fases/auditoria/metricas.tsv" | cut -f3,4,8,9 | tr '\t\n' ' ;')
esperado='1 PARCIAL 0 1;2 PARCIAL 0 0;3 REPROVADO 0 1;4 APROVADO 0 0;'
if [ "$obtido" = "$esperado" ]; then echo "ok   metricas.tsv por commit"; else echo "FALHA metricas.tsv: $obtido"; falhas=$((falhas + 1)); fi
[ $falhas = 0 ] && echo "tudo ok" || exit 1
