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

roda solto 'A1 (P2, entrega): quebra teste.\n'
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
[ $falhas = 0 ] && echo "tudo ok" || exit 1
