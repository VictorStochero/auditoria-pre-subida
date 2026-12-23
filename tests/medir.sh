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
[ $falhas = 0 ] && echo "tudo ok" || exit 1
