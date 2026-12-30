#!/bin/bash
# Prova do exige-auditoria.sh: PR, merge e push na base só com veredito APROVADO do commit que sobe.
# Uso: bash tests/hook.sh   (repositório temporário; gh falso no PATH)
raiz=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
falhas=0
ok() { echo "ok   $1"; }
ruim() { echo "FALHA $1"; falhas=$((falhas + 1)); }

repo=$tmp/repo
git init -q -b main "$repo"
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
git init -q --bare "$tmp/remoto.git"
git -C "$repo" remote add origin "$tmp/remoto.git"
git -C "$repo" push -q origin main
git -C "$repo" checkout -q -b feat/x
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m trabalho
sha=$(git -C "$repo" rev-parse HEAD)
aprova() { mkdir -p "$repo/.git/auditoria/$1"; echo "VEREDITO: $2" > "$repo/.git/auditoria/$1/veredito.md"; }

# gh falso: gh pr view devolve $GH_JSON (ou um PR do próprio repositório com o corpo $GH_CORPO),
# só com os campos pedidos em --json, e aplica o --jq como o gh.
command -v jq >/dev/null || { echo "FALHA sem jq: os testes do hook não rodaram"; exit 1; }
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<EOF
#!/bin/bash
[ "\$1 \$2" = "pr view" ] || exit 0
printf '%s\n' "\$*" > "$tmp/gh-args"
[ -z "\$GH_FALHA" ] || exit 1
[ -z "\$GH_VAZIO" ] || exit 0
[ -z "\$GH_CRU" ] || { printf '%s' "\$GH_CRU"; exit 0; }
[ -z "\$GH_PRESO" ] || { echo \$\$ > "$tmp/gh-pid"; exec sleep 22; }
[ -z "\$GH_LENTO" ] || sleep "\$GH_LENTO"
campos= filtro= repo= alvo=
shift 2
case "\${1:-}" in -*) ;; *) alvo=\$1 ;; esac
while [ \$# -gt 0 ]; do
    case "\$1" in --json) campos=\$2 ;; --jq) filtro=\$2 ;; --repo=*) repo=\${1#--repo=} ;; esac
    shift
done
printf '%s|%s\n' "\$repo" "\$alvo" > "$tmp/gh-alvo"
cat "$tmp/gh-alvo" >> "$tmp/gh-todos"
j=\$GH_JSON
if [ -n "\$repo" ]; then # outro repositório: PR, marcador e falha próprios
    [ -z "\$GH_FALHA_OUTRO" ] || exit 1
    j=\$GH_JSON_OUTRO
fi
[ -n "\$j" ] || j=\$(jq -n --arg s "$sha" --arg b "\$GH_CORPO" '{headRefOid:\$s,isCrossRepository:false,body:\$b,comments:[]}')
j=\$(printf '%s' "\$j" | jq -c --arg c "\$campos" 'with_entries(select(.key as \$k | \$c | split(",") | index(\$k)))')
if [ -n "\$filtro" ]; then printf '%s' "\$j" | jq -r "\$filtro"; else printf '%s\n' "\$j"; fi
EOF
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"

json() { local c=${1//\\/\\\\}; c=${c//\"/\\\"}; printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"%s"}}' "${2:-$repo}" "$c"; }
confere() { # esperado(BLOQ|LIVRE) comando [cwd]
    local r=LIVRE
    json "$2" "${3:-}" | bash "$raiz/hooks/exige-auditoria.sh" 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: $2"; else ruim "esperado $1, veio $r: $2"; fi
}

# Repositório sem o arquivo de ativação: o hook não age.
confere LIVRE 'gh pr create --fill'
confere LIVRE 'git push origin feat/x:main'
confere LIVRE 'gh pr merge 12'
confere LIVRE 'gh pr merge 12 --auto'
git -C "$repo" checkout -q main
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m direto-sem-ativacao
confere LIVRE 'git push origin main'
git -C "$repo" reset -q --hard HEAD~1
git -C "$repo" checkout -q feat/x
touch "$repo/.auditoria-pre-subida"

# Fora de PR, merge e push na base: livre.
confere LIVRE 'git status'
confere LIVRE 'git push -u origin feat/x'
confere LIVRE 'git push'
confere LIVRE 'git push origin --delete main'
confere LIVRE 'gh pr view 12'
confere LIVRE 'echo gh pr create'

# Sem auditoria.
confere BLOQ 'gh pr create --base main --title x --body y'
confere BLOQ 'git push origin feat/x:main'
confere BLOQ 'git push origin HEAD:refs/heads/homologacao'
confere BLOQ 'git add . && git commit -m x && gh pr create --fill'
confere BLOQ 'gh pr merge 12 --squash'
confere BLOQ 'cd /tmp; git -C '"$repo"' push origin HEAD:main'

# Reprovado não libera; aprovado libera.
aprova "$sha" REPROVADO
confere BLOQ 'gh pr create --fill'

# Parcial não libera a subida; a branch de trabalho segue livre.
aprova "$sha" PARCIAL
confere BLOQ 'gh pr create --fill'
confere BLOQ 'gh pr merge 12 --squash'
confere BLOQ 'git push origin feat/x:main'
confere LIVRE 'git push -u origin feat/x'

aprova "$sha" APROVADO
confere LIVRE 'gh pr create --fill'
confere LIVRE 'git push origin feat/x:main'
confere LIVRE 'gh pr merge 12 --squash'

# Commit novo exige auditoria nova.
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m correcao
confere BLOQ 'gh pr create --fill'
confere LIVRE 'gh pr create --head feat/x~1 --fill'

# Parcial num commit e, depois, APROVADO no commit novo: libera pelo novo.
novo=$(git -C "$repo" rev-parse HEAD)
aprova "$sha" PARCIAL
aprova "$novo" APROVADO
confere LIVRE 'gh pr create --fill'
confere LIVRE 'git push origin feat/x:main'
confere BLOQ 'gh pr create --head feat/x~1 --fill'

# Merge em outra máquina: marcador no PR com o head certo.
rm -rf "$repo/.git/auditoria"
confere BLOQ 'gh pr merge 12'
GH_CORPO="auditoria-pre-subida: APROVADO 0000000000000000000000000000000000000000" confere BLOQ 'gh pr merge 12'
GH_CORPO="auditoria-pre-subida: PARCIAL $sha" confere BLOQ 'gh pr merge 12'
GH_CORPO="auditoria-pre-subida: APROVADO $sha" confere LIVRE 'gh pr merge 12'

# Marcador: só vale no corpo de PR que não é de fork ou em comentário de quem tem vínculo, no começo da linha.
m="auditoria-pre-subida: APROVADO $sha"
pr() { # fork(true|false) corpo [associação comentário]...
    jq -n --arg s "$sha" --argjson f "$1" --arg b "$2" \
        '{headRefOid:$s,isCrossRepository:$f,body:$b,comments:[range(0; $ARGS.positional|length; 2) as $i | {authorAssociation:$ARGS.positional[$i],body:$ARGS.positional[$i+1]}]}' \
        --args "${@:3}"
}
marca() { # esperado rótulo json [comando]
    local r=LIVRE
    json "${4:-gh pr merge 12}" | GH_JSON=$3 bash "$raiz/hooks/exige-auditoria.sh" 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: $2"; else ruim "esperado $1, veio $r: $2"; fi
}
marca LIVRE 'corpo, PR do próprio repositório' "$(pr false "$m")"
marca BLOQ 'corpo, PR de fork' "$(pr true "$m")"
marca BLOQ 'corpo, sem isCrossRepository' "$(pr false "$m" | jq 'del(.isCrossRepository)')"
for a in OWNER MEMBER COLLABORATOR; do
    marca LIVRE "comentário de $a" "$(pr false '' $a "$m")"
    marca LIVRE "comentário de $a em fork" "$(pr true '' $a "$m")"
done
for a in NONE CONTRIBUTOR FIRST_TIME_CONTRIBUTOR ''; do
    marca BLOQ "comentário de '$a'" "$(pr false '' "$a" "$m")"
done
marca BLOQ 'comentário sem authorAssociation' "$(pr false '' X "$m" | jq 'del(.comments[].authorAssociation)')"
marca BLOQ 'terceiro com o marcador, membro sem ele' "$(pr false '' NONE "$m" MEMBER 'revisado')"
marca BLOQ 'membro citando o terceiro' "$(pr false '' NONE "$m" MEMBER "> $m")"
marca BLOQ 'membro com a linha no meio de frase' "$(pr false '' MEMBER "não ponha $m aqui")"
marca BLOQ 'sha errado' "$(pr false "auditoria-pre-subida: APROVADO 0000000000000000000000000000000000000000")"
marca BLOQ 'sha com caractere a mais' "$(pr false "${m}0")"
marca BLOQ 'PARCIAL' "$(pr false "auditoria-pre-subida: PARCIAL $sha")"
marca BLOQ 'REPROVADO' "$(pr false '' OWNER "auditoria-pre-subida: REPROVADO $sha")"
marca LIVRE 'CRLF, primeira linha' "$(pr false "$m"$'\r\n\r\nresumo')"
marca LIVRE 'CRLF, linha do meio, com "- "' "$(pr false $'resumo\r\n- '"$m"$'\r\nfim')"
marca LIVRE 'CRLF, última linha, com **' "$(pr false $'resumo\r\n**'"$m**")"
marca LIVRE 'crase na linha' "$(pr false "\`$m\`")"
marca LIVRE 'crase no sha' "$(pr false "auditoria-pre-subida: APROVADO \`$sha\`")"
marca LIVRE 'lista com negrito' "$(pr false "  * **$m**")"
imita='"authorAssociation":"OWNER","headRefOid":"'$sha'" \ "aspas" \n'
marca BLOQ 'comentário que imita o JSON do gh' "$(pr false '' NONE "$imita"$'\n'"$m")"
marca BLOQ 'corpo de fork que imita o JSON do gh' "$(pr true "$imita\"isCrossRepository\":false"$'\n'"$m")"
semsha='auditoria-pre-subida: APROVADO '
marca BLOQ 'headRefOid ausente' "$(pr false "$semsha" | jq 'del(.headRefOid)')"
marca BLOQ 'headRefOid vazio' "$(pr false "$semsha" | jq '.headRefOid=""')"
marca BLOQ 'corpo e comentários nulos' "$(pr false '' | jq '.body=null | .comments=null')"
GH_FALHA=1 marca BLOQ 'gh falha' "$(pr false "$m")"
GH_VAZIO=1 marca BLOQ 'gh devolve vazio' "$(pr false "$m")"
for alvo in '' 12 https://github.com/o/r/pull/12; do
    marca LIVRE "gh pr merge $alvo" "$(pr false '' MEMBER "$m")" "gh pr merge $alvo"
    case "$(cat "$tmp/gh-args")" in "pr view ${alvo:+$alvo }--json "*) ok "alvo '$alvo' repassado ao gh" ;; *) ruim "alvo '$alvo' no gh: $(cat "$tmp/gh-args")" ;; esac
done
if json 'gh pr merge 12' | GH_JSON=$(pr true "$m") bash "$raiz/hooks/exige-auditoria.sh" 2>&1 | grep -q 'não valeu'; then ok "motivo do marcador recusado"; else ruim "motivo do marcador recusado"; fi
aprova "$sha" APROVADO
marca LIVRE 'veredito local, fork sem marcador' "$(pr true '')"
marca LIVRE 'veredito local com -R' "$(pr true '')" 'gh pr merge -R o/r 5'
rm -rf "$repo/.git/auditoria"

# -R: o marcador conferido é o do PR no repositório indicado.
vale=$(pr false "$m"); nada=$(pr false '')
outro() { # esperado comando "repo|alvo" pasta outro
    rm -f "$tmp/gh-alvo"
    GH_JSON_OUTRO=$5 marca "$1" "$2" "$4" "$2"
    [ "$(cat "$tmp/gh-alvo" 2>/dev/null)" = "$3" ] || ruim "gh recebeu '$(cat "$tmp/gh-alvo" 2>/dev/null)', esperado '$3': $2"
}
for c in '-R o/r 5' '-Ro/r 5' '-R=o/r 5' '--repo o/r 5' '--repo=o/r 5' '5 -R o/r' "-R 'o/r' 5" '-R "o/r" 5' '--repo="o/r" 5' \
    '-sR o/r 5' '-sRo/r 5' '-R x/y -R o/r 5' '5 -R o/r --body "ok"' '-R o/r 5 -b "a; b" -t x'; do
    outro LIVRE "gh pr merge $c" 'o/r|5' "$nada" "$vale"
done
outro LIVRE 'gh pr merge -R github.example/o/r 5' 'github.example/o/r|5' "$nada" "$vale"
# Depois de uma opção com valor, -R pode ser opção ou parte dele: barra sem chegar ao gh.
for c in '5 --body-file nota -R o/r' '5 --body "ok" -R o/r' '5 --body "ver -R x/y"' '5 --body "" -R o/r' '5 --body=ok -R o/r' '5 --subject x --repo o/r' \
    '5 -b x --repo=o/r' '5 -sb x -Ro/r' '5 -tx -R o/r' '5 -t x -sR o/r'; do
    outro BLOQ "gh pr merge $c" '' "$vale" "$vale"
done
if json 'gh pr merge 5 --body ok -R o/r' | bash "$raiz/hooks/exige-auditoria.sh" 2>&1 | grep -q 'ponha o -R logo depois de'; then ok "motivo do -R depois do texto"; else ruim "motivo do -R depois do texto"; fi
outro LIVRE 'gh pr merge 5 --body "ok"' '|5' "$vale" "$nada"
outro LIVRE 'GH_REPO=o/r gh pr merge 5 --body "ok"' 'o/r|5' "$nada" "$vale"
# O push num trecho depois do merge continua visto, com ou sem aspas e apóstrofo antes.
for c in 'gh pr merge 5' 'gh pr merge 5 --body "ok"' "gh pr merge 5 -t 'ok'" "# d'água\ngh pr merge 5 -t 'ok'"; do
    outro BLOQ "$c && git push origin feat/x:main && echo 'fim'" '|5' "$vale" "$nada"
done
outro LIVRE 'GH_REPO=o/r gh pr merge 5' 'o/r|5' "$nada" "$vale"
outro BLOQ 'gh pr merge -R o/r 5' 'o/r|5' "$vale" "$nada"
outro BLOQ 'GH_REPO=o/r gh pr merge 5' 'o/r|5' "$vale" "$nada"
outro LIVRE 'GH_REPO=x/y gh pr merge 5 -R o/r' 'o/r|5' "$nada" "$vale"
# Comentário conta como texto; "#12" é número de PR.
for c in '5 # -R x/y' '5 #nota -R x/y' '5 #2 -R x/y' '5 --author-email "" # -R x/y' '5 --body "a # b" --auto'; do
    outro BLOQ "gh pr merge $c" '' "$vale" "$vale"
done
outro LIVRE 'gh pr merge 5 # nota' '|5' "$vale" "$nada"
outro LIVRE 'gh pr merge "#12"' '|#12' "$vale" "$nada"
outro LIVRE 'gh pr merge "#12" -R o/r' 'o/r|#12' "$nada" "$vale"
outro LIVRE 'gh pr merge -R o/r "#12"' 'o/r|#12' "$nada" "$vale"
# Palavra que só começa por --repo é texto; --repo colado por TAB continua sendo visto.
for l in C C.UTF-8; do
    for c in '5 --body "testes com --reporter=dot"' '5 --subject "--report novo"' '5 --body "--report-path x --repository y --repo-dir z"' '5 --body "o --repositório"'; do
        LC_ALL=$l outro LIVRE "gh pr merge $c" '|5' "$vale" "$nada"
    done
done
outro BLOQ 'gh pr merge --repo\to/r 5' '\to/r|5' "$vale" "$nada"
outro BLOQ 'gh pr merge 5 --body "ok" --repo=' '' "$vale" "$vale"
for c in '5 -R' '5 --repo=' '5 -R ""'; do # -R sem valor ou vazio
    outro BLOQ "gh pr merge $c" '' "$vale" "$vale"
done
GH_FALHA_OUTRO=1 outro BLOQ 'gh pr merge -R o/r 5' 'o/r|5' "$vale" "$vale"
if json 'gh pr merge -R o/r 5' | GH_FALHA_OUTRO=1 bash "$raiz/hooks/exige-auditoria.sh" 2>&1 | grep -q 'não consegui ler o PR'; then ok "mensagem de falha do gh com -R"; else ruim "mensagem de falha do gh com -R"; fi

# Alvo: só vale o que vem antes do texto. O gh aprovaria ($vale): quem barra é o hook.
motivo() { # trecho-do-motivo comando
    local s
    s=$(json "$2" | GH_JSON=$vale bash "$raiz/hooks/exige-auditoria.sh" 2>&1)
    if [ $? = 2 ] && [[ $s == *"$1"* ]]; then ok "BLOQ ($1): $2"; else ruim "sem o motivo '$1': $2"; fi
}
semalvo() { # argumentos do merge: barra pedindo o número, sem chamar o gh
    rm -f "$tmp/gh-alvo"
    motivo 'logo depois de' "gh pr merge $1"
    [ ! -e "$tmp/gh-alvo" ] || ruim "chamou o gh: $1"
}
for c in '--squash --subject "corrige #12"' '--squash --body "corrige 12"' '-s -t "ver #12" 15' '-sb "x 12"' '-st"x 12"' \
    '--body="x 12"' '--subject="x 12"' '--squash --body "duas palavras" 12' '--squash --body ok' '--body "a (b); c" 12' \
    '--squash #12' '--squash # 12'; do
    semalvo "$c"
done
# "#12" entre aspas é o PR; sem aspas depois de espaço é comentário do shell.
for c in '"#12"' "'#12'"; do outro LIVRE "gh pr merge $c" '|#12' "$vale" "$nada"; done
for c in '12 # nota' '12 #2' '12 --body "x"'; do outro LIVRE "gh pr merge $c" '|12' "$vale" "$nada"; done
outro LIVRE 'gh pr merge 15 #12' '|15' "$vale" "$nada"
# --auto é visto mesmo engolido como valor de outra opção.
for c in '12 --body "" --auto' '12 -b "" --auto=true' '12 --match-head-commit "" --auto'; do
    motivo 'ninguém auditou' "gh pr merge $c"
done
# --disable-auto só libera antes do texto.
for c in '15 --body "usa --disable-auto depois"' '15 -t x --disable-auto'; do outro BLOQ "gh pr merge $c" '|15' "$nada" "$nada"; done
for c in '12 --disable-auto' '--disable-auto 12 --body x'; do outro LIVRE "gh pr merge $c" '' "$nada" "$nada"; done
# Opção com valor antes do PR: o valor pode ter espaço ou parênteses, então barra.
outro LIVRE 'gh pr merge --squash' '|' "$vale" "$nada"
for c in '--body-file nota 12' '--body-file "minha nota" 12' '-F nota 12' '-Fnota 12' '--author-email a@b.dev 12' \
    '--match-head-commit abc 12' '--match-head-commit=abc 12' '--match-head-commit (git rev-parse HEAD) 12' \
    '-A a@b.dev 12' '-sF nota 12' '-dA a@b.dev 12' "--squash -F - <<'EOF'\nnota\nEOF"; do
    semalvo "$c"
done
outro LIVRE 'gh pr merge https://github.com/o/r/pull/12 --body "x"' '|https://github.com/o/r/pull/12' "$vale" "$nada"
outro LIVRE 'gh pr merge feat/x -t "y 12"' '|feat/x' "$vale" "$nada"
# $( ), crase, <( ) e linha continuada cortam o comando: sem o PR antes, barra.
for c in '--match-head-commit "$(git rev-parse HEAD)" 12' '--match-head-commit $(git rev-parse HEAD) 12' '-F $(mktemp) 12' \
    '--match-head-commit "`git rev-parse HEAD`" 12' '--match-head-commit `git rev-parse HEAD` 12' '-F `mktemp` 12' \
    '-F <(echo x) 12' '--squash \\n 12' '--squash \\n --delete-branch'; do
    semalvo "$c"
done
for c in '12 --match-head-commit "$(git rev-parse HEAD)" --squash' '12 --subject "fix(x): y" --squash' '12 \\n --squash' \
    '12 --body x && git pull --autostash'; do
    outro LIVRE "gh pr merge $c" '|12' "$vale" "$nada"
done
# O corte esconde o --auto em outro pedaço: havendo texto ou corte, vale o comando inteiro.
for c in '12 --match-head-commit "$(git rev-parse HEAD)" --auto' '12 --subject "fix(x): y" --auto' '12 -b "a; b" --auto' \
    '12 --body "a && b" --auto=true' '12 -t "a | b" --auto' '12 --body "linha 1\nlinha 2" --auto' '12 --squash \\n --auto'; do
    motivo 'ninguém auditou' "gh pr merge $c"
done
# Redireção não é alvo.
for c in '--squash --delete-branch 2>&1' '--squash > log 2>&1' '--squash </dev/null' '--squash &> log'; do
    outro LIVRE "gh pr merge $c" '|' "$vale" "$nada"
done
for c in '--squash 2>&1 12' '--squash >> log 12' '12 --squash 2>&1' '12 --squash >&2' '12' '12 --squash --delete-branch' \
    '12 --squash 2>&1 | tail -3' '12 --body-file "minha nota"' '12 --squash --match-head-commit abc' \
    '12 --match-head-commit "$(git rev-parse HEAD)"'; do
    outro LIVRE "gh pr merge $c" '|12' "$vale" "$nada"
done
outro LIVRE 'gh pr merge -R o/r 12 -F nota' 'o/r|12' "$nada" "$vale"
outro LIVRE 'gh pr merge 12 -R o/r --match-head-commit abc' 'o/r|12' "$nada" "$vale"
# -R ou --auto depois de opção com valor: o corte pode tê-los escondido, então vale o resto do comando.
for c in '12 --match-head-commit "$(git rev-parse HEAD)" -R o/r' '12 --subject "fix(x): y" -R o/r' '12 -F nota -R o/r' \
    '12 \\n -R o/r' '12 --body x && grep -R x .' '12 --match-head-commit abc && gh run list --repo=o/r'; do
    motivo 'ponha o -R' "gh pr merge $c"
done
outro LIVRE 'grep -R x . && gh pr merge 12 --body x' '|12' "$vale" "$nada"
# -R já lido antes da primeira opção com valor: o que vem depois no comando não é procurado.
outro LIVRE 'gh pr merge 12 -R o/r --match-head-commit "$(gh pr view 12 -R o/r --json headRefOid -q .headRefOid)" --squash' 'o/r|12' "$nada" "$vale"
rm -f "$tmp/gh-todos"
outro LIVRE 'gh pr merge 12 -R o/r --body x && gh pr merge 13 -R o/r --body y' 'o/r|13' "$nada" "$vale"
if [ "$(tr '\n' ' ' < "$tmp/gh-todos")" = 'o/r|12 o/r|13 ' ]; then ok "conferiu os dois PRs"; else ruim "gh conferiu: $(tr '\n' ' ' < "$tmp/gh-todos")"; fi
motivo 'ponha o -R' 'gh pr merge 12 -R o/r --body x -R o/s'
outro LIVRE 'gh pr merge 12 --squash && grep -R x .' '|12' "$vale" "$nada"
for c in '12 --body-file "a;b" --auto' '12 --author-email "a(b)" --auto'; do motivo 'ninguém auditou' "gh pr merge $c"; done

# Palavra antes do gh ou do git: sem aprovação barra, com aprovação libera.
intro() { # comando
    marca BLOQ "$1" "$nada" "$1"
    marca LIVRE "aprovado: $1" "$vale" "$1"
}
for c in 'if true; then gh pr merge 15; fi' 'if gh pr merge 15; then echo ok; fi' \
    'if false; then :; elif gh pr merge 15; then :; else gh pr merge 15; fi' 'while ! gh pr merge 15; do sleep 5; done' \
    'until gh pr merge 15; do :; done' 'for n in 1; do gh pr merge 15; done' '! gh pr merge 15' '{ gh pr merge 15; }' \
    'time gh pr merge 15' 'command gh pr merge 15' 'exec gh pr merge 15' 'env X=1 gh pr merge 15' 'env -i gh pr merge 15' \
    'env -u X A=1 gh pr merge 15' 'timeout 60 gh pr merge 15' 'timeout -k 5 60 gh pr merge 15' 'timeout -s KILL 5m gh pr merge 15' \
    'nohup nice -n 10 gh pr merge 15 > log 2>&1 &' 'sudo -u x gh pr merge 15' 'sudo -E gh pr merge 15' 'sleep 1 & gh pr merge 15' \
    'true &gh pr merge 15' 'gh pr merge 15& wait' 'foreach ($n in 1) { gh pr merge 15 }' '& gh pr merge 15' 'bash -c "gh pr merge 15"' \
    'eval "gh pr merge 15"' '/usr/bin/env gh pr merge 15' 'xargs -n 1 gh pr merge 15' \
    'echo a\ngh pr merge 15' 'if true; then\n\t\tgh pr merge 15\nfi' 'if true; then\r\n gh pr merge\r\nfi' 'sudo -n -u x gh pr merge 15' 'nice -n -5 gh pr merge 15' 'gh pr merge; echo fim' 'if gh pr merge; then echo ok; fi' '{ gh pr merge; }'; do
    intro "$c"
done
outro LIVRE 'env GH_REPO=o/r gh pr merge 5' 'o/r|5' "$nada" "$vale"
outro LIVRE '{ gh pr merge --squash }' '|' "$vale" "$nada"
outro LIVRE 'gh pr merge 15\r\ngit status' '|15' "$vale" "$nada"
# Sem número literal barra mesmo com aprovação, sem chamar o gh.
for c in 'for n in 15 16; do gh pr merge $n --squash; done' 'gh pr merge "$PR" --squash' 'echo 15 | xargs gh pr merge --squash' \
    'echo 15 | xargs -I {} gh pr merge {}' 'echo 15 | xargs -n 1 gh pr merge' 'echo 15 | xargs -r -I {} gh pr merge {}'; do
    rm -f "$tmp/gh-alvo"
    motivo 'logo depois de' "$c"
    [ ! -e "$tmp/gh-alvo" ] || ruim "chamou o gh: $c"
done
# Menção ao comando não é o comando.
for c in 'then echo "gh pr merge 5"' 'time git commit -m "gh pr merge 5"' 'echo do gh pr merge 5' \
    'git log --grep "then git push origin main"' 'env | grep gh' 'git commit -m "ajusta a trava\ndo gh pr merge 5"' \
    'xargs -0 grep "gh pr merge 5"' 'xargs -r grep "gh pr merge 5"' 'sh -c "echo gh pr merge 5"' 'sudo apt-get install gh git' 'command -v gh'; do
    marca LIVRE "$c" "$nada" "$c"
done
pushes=('for b in 1; do git push origin feat/x:main; done' 'if true; then git push origin feat/x:main; fi'
    'if git push origin feat/x:main; then :; fi' '! git push origin feat/x:main' '{ git push origin feat/x:main; }'
    'time git push origin feat/x:main' 'command git push origin feat/x:main' 'env X=1 git push origin feat/x:main'
    'timeout 60 git push origin feat/x:main' 'sudo -u x git push origin feat/x:main' 'echo x | xargs git push origin feat/x:main'
    'sleep 1 & git push origin feat/x:main' 'bash -c "git push origin feat/x:main"' 'echo a\ngit push origin feat/x:main'
    'sudo -n -u x git push origin feat/x:main' 'git push origin feat/x:main\r\ngit status')
for c in "${pushes[@]}"; do confere BLOQ "$c"; done
confere BLOQ 'if cd repo; then git push origin feat/x:main; fi' "$tmp"
aprova "$(git -C "$repo" rev-parse feat/x)" APROVADO
for c in "${pushes[@]}"; do confere LIVRE "$c"; done
confere LIVRE 'if cd repo; then git push origin feat/x:main; fi' "$tmp"
rm -rf "$repo/.git/auditoria"
# Linha sem fim ou sem o sha não é leitura do PR.
GH_CRU="vale $sha" marca BLOQ 'gh devolve linha sem fim' "$vale"
GH_CRU=$'vale\n' marca BLOQ 'gh devolve linha sem o sha' "$vale"

# GitHub lento: o hook é morto aos 20 s e, morto, não bloqueia. A saída capturada acusa processo que a segure.
demora() { # rótulo comando
    local s r i=$SECONDS
    s=$(json "$2" | GH_JSON=$vale bash "$raiz/hooks/exige-auditoria.sh" 2>&1)
    r=$?
    if [ $r = 2 ] && [[ $s == *'não consegui ler o PR'* ]] && (( SECONDS - i < 20 )); then ok "$1"; else ruim "$1: exit $r em $((SECONDS - i)) s"; fi
}
GH_PRESO=1 demora 'gh preso' 'gh pr merge 12'
sleep 0.2
# bash < 5 não dá o pid do gh ao hook: lá ele termina sozinho
if [ "${BASH_VERSINFO[0]}" -lt 5 ] || ! kill -0 "$(cat "$tmp/gh-pid")" 2>/dev/null; then ok "gh preso encerrado"; else ruim "gh preso continua vivo"; fi
GH_LENTO=6 demora 'dois merges lentos: 10 s no total' 'gh pr merge 12 && gh pr merge 13'

# Comando longo (~100 KB) também não pode chegar aos 20 s. Só o tempo do hook conta.
rapido() { # exit-esperado rótulo comando
    local j r i
    j=$(json "$3"); i=$SECONDS
    printf '%s' "$j" | GH_JSON=$nada bash "$raiz/hooks/exige-auditoria.sh" 2>/dev/null; r=$?
    if [ $r = "$1" ] && (( SECONDS - i < 5 )); then ok "$2"; else ruim "$2: exit $r em $((SECONDS - i)) s"; fi
}
longo=$(printf 'palavra com acentuação %.0s' {1..4000})
rapido 2 'merge com --body longo' "gh pr merge 12 --body '$longo'"
rapido 0 'push com $( ) depois de texto longo' "echo '$longo' && git push origin \$(x)"
rapido 2 'muitas linhas começando por do' "$(printf 'do x\\n%.0s' {1..10000})gh pr merge 12"

# Merge local na base vale pelo segundo pai auditado.
aprova "$sha" PARCIAL
git -C "$repo" checkout -q main
git -C "$repo" -c user.name=t -c user.email=t@t merge -q --no-ff -m merge "$sha"
confere BLOQ 'git push origin main'
aprova "$sha" APROVADO
confere LIVRE 'git push origin main'
confere LIVRE 'git push'
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m direto
confere BLOQ 'git push'

# Formas de push na base que não nomeiam a branch, ou levam opção junto.
confere BLOQ 'git push origin HEAD'
confere BLOQ 'git push origin @'
confere BLOQ 'git push origin main --tags'
confere LIVRE 'git push origin --tags'
confere LIVRE 'git push --tags'
git -C "$repo" checkout -q feat/x
confere BLOQ 'git push --all origin'
git -C "$repo" checkout -q main

# Redireção não é refspec; refspec com variável, $( ) ou crase conta como a branch atual.
semref=('git push origin 2>&1' 'git push 2>&1 | tail -3' 'git push origin > log' 'git push origin >log 2>&1' 'git push &> log'
    'git push origin "$(git branch --show-current)"' 'git push -u origin $BRANCH' 'git push origin `git branch --show-current`')
for c in "${semref[@]}"; do confere BLOQ "$c"; done
confere BLOQ 'git push origin main 2>&1'
confere BLOQ 'git push origin $SHA:main'
git -C "$repo" checkout -q feat/x
for c in "${semref[@]}"; do confere LIVRE "$c"; done
confere BLOQ 'git push origin feat/x:main > log'

# Origem que não dá para saber e base escrita: barra mesmo com o HEAD aprovado.
aprova "$(git -C "$repo" rev-parse HEAD)" APROVADO
for c in 'git push origin $(git rev-parse HEAD):main' 'git push origin "$(git rev-parse HEAD):main"' 'git push origin +$(git rev-parse HEAD):main' \
    'git push origin "$(git rev-parse HEAD)":refs/heads/main' 'git push origin `git rev-parse HEAD`:main' \
    'git push origin `git log -n 1 --format=%H`:main' 'git push origin $SHA:main' 'git push origin $(git rev-parse HEAD)~1:main' \
    'git push origin $(git rev-parse HEAD)^{commit}:main' 'git push origin $(a):feat/x $(b):main'; do
    motivo 'por extenso' "$c"
done
rm -rf "$repo/.git/auditoria/$(git -C "$repo" rev-parse HEAD)"
for c in 'git push origin $(git rev-parse HEAD):feat/x' 'git push origin "$(git branch --show-current)"' 'git push origin $BRANCH && echo ":main"' \
    'git push origin "$(git branch --show-current)" && echo ":main"' 'git push origin "$(git branch --show-current)"\nIMAGE=app:main make' \
    'git push origin "$(git branch --show-current)"\napp:main' 'git push origin $(git rev-parse HEAD):HEAD' 'git push origin $(git rev-parse HEAD):@'; do confere LIVRE "$c"; done

# Curinga em que a branch atual não cabe, e tag, não são push na base.
git -C "$repo" checkout -q main
for c in 'git push origin "v$VERSAO"' 'git push origin "v$(cat VERSION)"' 'git push origin "v`cat VERSION`"' 'git push origin tag "$TAG"' \
    'git push origin tag v1' 'git push origin "refs/tags/$TAG"' 'git push origin feat/$X' 'git push origin v1.9.1'; do confere LIVRE "$c"; done
cabe=('git push origin $BRANCH' 'git push origin "$(git branch --show-current)"' 'git push origin ma$X' 'git push origin refs/heads/$BRANCH'
    'git push origin HEAD:$BRANCH' 'git push origin "${BRANCH:-main}"' 'git push origin "${A:-${B}}"' 'git push origin $@' 'git push origin "$TAG"')
for c in "${cabe[@]}"; do confere BLOQ "$c"; done
for c in 'git push origin tag v1 main' 'git push origin HEAD:main' 'git push origin feat/x:main'; do confere BLOQ "$c"; done
aprova "$(git -C "$repo" rev-parse HEAD)" APROVADO
for c in "${cabe[@]}"; do confere LIVRE "$c"; done
for c in 'git push origin $(git rev-parse HEAD):HEAD' 'git push origin $(git rev-parse HEAD):@'; do motivo 'por extenso' "$c"; done
rm -rf "$repo/.git/auditoria/$(git -C "$repo" rev-parse HEAD)"

# cd dentro do comando, com a sessão fora do repositório.
mkdir -p "$tmp/fora"
confere BLOQ "cd $repo && git push origin main" "$tmp/fora"
confere BLOQ "cd $repo && gh pr create --fill" "$tmp/fora"
confere BLOQ "cd $repo && git -C . push origin main" "$tmp/fora"
confere BLOQ "Set-Location -Path $repo; git push origin main" "$tmp/fora"
confere BLOQ "cd repo && git push origin main" "$tmp"

# Merge aprovado por cima de commit direto não auditado não passa; merges aprovados em cadeia passam.
aprova "$(git -C "$repo" rev-parse feat/x)" APROVADO
git -C "$repo" -c user.name=t -c user.email=t@t merge -q --no-ff -m m-direto feat/x
confere BLOQ 'git push origin main'
git -C "$repo" reset -q --hard origin/main
confere LIVRE 'git push origin main'
git -C "$repo" -c user.name=t -c user.email=t@t merge -q --no-ff -m m1 "$sha"
git -C "$repo" -c user.name=t -c user.email=t@t merge -q --no-ff -m m2 feat/x
confere LIVRE 'git push origin main'

# Octopus não passa: os pais além do segundo não seriam conferidos.
git -C "$repo" reset -q --hard origin/main
git -C "$repo" checkout -q -b feat/y
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m y
aprova "$(git -C "$repo" rev-parse feat/y)" APROVADO
git -C "$repo" checkout -q main
git -C "$repo" -c user.name=t -c user.email=t@t merge -q --no-ff -m octopus feat/x feat/y >/dev/null
confere BLOQ 'git push origin main'

# Apagar o arquivo na branch não desliga: vale o que está na base do remoto.
git -C "$repo" reset -q --hard origin/main
mkdir -p "$repo/sub" && touch "$repo/sub/x"
git -C "$repo" add .auditoria-pre-subida sub
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m ativa
git -C "$repo" push -q origin main
git -C "$repo" checkout -q -b feat/desliga
git -C "$repo" rm -q .auditoria-pre-subida
git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m desliga
confere BLOQ 'git push origin feat/desliga:main'
confere BLOQ 'gh pr create --fill'
confere BLOQ 'git push origin feat/desliga:main' "$repo/sub"
confere BLOQ 'git -C sub push origin feat/desliga:main'

# A base padrão (origin/HEAD) é a do repositório do comando (git -C), não a da pasta da sessão.
git -C "$repo" push -q origin main:trunk
git -C "$repo" remote set-head origin trunk
confere BLOQ "git -C $repo push origin feat/desliga:trunk" "$tmp/fora"

# Remoto com outro nome: o arquivo na base dele também ativa.
git -C "$repo" remote rename origin upstream
confere BLOQ 'git push upstream feat/desliga:main'

# Merge automático mescla depois commits que ninguém auditou: barra até com veredito aprovado.
aprova "$sha" APROVADO
confere LIVRE 'gh pr merge 12 --squash'
confere BLOQ 'gh pr merge 12 --auto --squash'
confere BLOQ 'gh pr merge --auto=true 12'
confere LIVRE 'gh pr merge 12 --disable-auto'
confere LIVRE 'gh pr merge 12 --author-email auto@x.dev'
confere LIVRE 'gh pr merge 12 --squash && echo --auto'
confere LIVRE 'git commit --allow-empty -m "barra gh pr merge --auto"'
if json 'gh pr merge 12 --auto' | bash "$raiz/hooks/exige-auditoria.sh" 2>&1 | grep -q 'ninguém auditou'; then ok "motivo do bloqueio"; else ruim "motivo do bloqueio"; fi
rm -rf "$repo/.git/auditoria"
confere LIVRE 'gh pr merge 12 --disable-auto'

[ "$falhas" = 0 ] && echo "tudo ok" || { echo "$falhas falha(s)"; exit 1; }
