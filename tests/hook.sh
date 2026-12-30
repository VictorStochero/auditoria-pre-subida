#!/bin/bash
# Prova do exige-auditoria.sh: PR, merge e push na base só com veredito APROVADO do commit que sobe.
# Uso: bash tests/hook.sh   (repositórios temporários; gh falso no PATH; os envios vão para um --bare local)
raiz=$(cd "$(dirname "$0")/.." && pwd)
hook=$raiz/hooks/exige-auditoria.sh
tmp=$(mktemp -d); trap 'chmod -R u+w "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
ok() { echo "ok   $1"; }
ruim() { echo "FALHA $1"; }
# sem as marcas, o git daqui é o de uma pessoa (a suíte também roda de dentro do Claude Code); nada da máquina entra
unset CLAUDECODE CLAUDE_CODE_CHILD_SESSION AUDITORIA_BASES
trava() { CLAUDE_CODE_CHILD_SESSION=1 bash "$hook"; } # o PreToolUse como o Claude Code o chama
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

# modelo de cada caso: main no remoto, feat/x um commit à frente e a trava ligada
m=$tmp/modelo
git init -q -b main "$m/repo"
git -C "$m/repo" commit -q --allow-empty -m base
git init -q --bare -b main "$m/remoto.git"
git -C "$m/repo" remote add origin ../remoto.git
git -C "$m/repo" push -q -u origin main
git -C "$m/repo" checkout -q -b feat/x
git -C "$m/repo" commit -q --allow-empty -m trabalho
touch "$m/repo/.auditoria-pre-subida"
sha=$(git -C "$m/repo" rev-parse HEAD)

# gh falso: gh pr view devolve $GH_JSON (ou um PR do próprio repositório com o corpo $GH_CORPO),
# só com os campos pedidos em --json, e aplica o --jq como o gh.
command -v jq >/dev/null || { echo "FALHA sem jq: os testes do hook não rodaram"; exit 1; }
cria_gh() {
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
}

json() { # comando [cwd]
    local c=${1//\\/\\\\}; c=${c//\"/\\\"}; c=${c//$'\n'/\\n}
    printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"%s"}}' "${2:-$repo}" "$c"
}
confere() { # esperado(BLOQ|LIVRE) comando [cwd]
    local r=LIVRE
    json "$2" "${3:-}" | trava 2>/dev/null; [ $? = 2 ] && r=BLOQ
    if [ "$r" = "$1" ]; then ok "$1: $2"; else ruim "esperado $1, veio $r: $2"; fi
}
aprova() { mkdir -p "$repo/.git/auditoria/$1"; echo "VEREDITO: $2" > "$repo/.git/auditoria/$1/veredito.md"; }
repositorio() { # copia o modelo para $tmp: $tmp/repo e $tmp/remoto.git
    repo=$tmp/repo
    cp -R "$m/repo" "$m/remoto.git" "$tmp/"
}

grupo_merge() {
repositorio
rm "$repo/.auditoria-pre-subida"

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
confere LIVRE 'gh pr view 12'
confere LIVRE 'echo gh pr create'

# Sem auditoria.
confere BLOQ 'gh pr create --base main --title x --body y'
confere BLOQ 'git add . && git commit -m x && gh pr create --fill'
confere BLOQ 'gh pr merge 12 --squash'

# Reprovado não libera; aprovado libera.
aprova "$sha" REPROVADO
confere BLOQ 'gh pr create --fill'

# Parcial não libera a subida.
aprova "$sha" PARCIAL
confere BLOQ 'gh pr create --fill'
confere BLOQ 'gh pr merge 12 --squash'

aprova "$sha" APROVADO
confere LIVRE 'gh pr create --fill'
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
    json "${4:-gh pr merge 12}" | GH_JSON=$3 trava 2>/dev/null; [ $? = 2 ] && r=BLOQ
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
# O push depois do merge é do pre-push: aqui só o merge é conferido (o envio está no grupo de push).
outro LIVRE "gh pr merge 5 -t 'ok' && git push origin feat/x:main && echo 'fim'" '|5' "$vale" "$nada"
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
    s=$(json "$2" | GH_JSON=$vale trava 2>&1)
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
# Linha sem fim ou sem o sha não é leitura do PR.
GH_CRU="vale $sha" marca BLOQ 'gh devolve linha sem fim' "$vale"
GH_CRU=$'vale\n' marca BLOQ 'gh devolve linha sem o sha' "$vale"

# Comando longo (~100 KB) também não pode chegar aos 20 s. Só o tempo do hook conta.
rapido() { # exit-esperado rótulo comando
    local j r i
    j=$(json "$3"); i=$SECONDS
    printf '%s' "$j" | GH_JSON=$nada trava 2>/dev/null; r=$?
    if [ $r = "$1" ] && (( SECONDS - i < 5 )); then ok "$2"; else ruim "$2: exit $r em $((SECONDS - i)) s"; fi
}
longo=$(printf 'palavra com acentuação %.0s' {1..4000})
rapido 2 'merge com --body longo' "gh pr merge 12 --body '$longo'"
rapido 0 'push com $( ) depois de texto longo' "echo '$longo' && git push origin \$(x)"
rapido 2 'muitas linhas começando por do' "$(printf 'do x\\n%.0s' {1..10000})gh pr merge 12"

# Apagar o arquivo na branch não desliga o gh: vale o que está na base do remoto. cd literal também.
git -C "$repo" add .auditoria-pre-subida
git -C "$repo" commit -q -m ativa
git -C "$repo" push -q origin HEAD:main
git -C "$repo" checkout -q -b feat/desliga
git -C "$repo" rm -q .auditoria-pre-subida
git -C "$repo" commit -q -m desliga
rm -rf "$repo/.git/auditoria"
mkdir -p "$tmp/fora"
confere BLOQ 'gh pr create --fill'
confere BLOQ "cd $repo && gh pr create --fill" "$tmp/fora"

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

# Casos da reprovação do 542df82 e do plano. Sem aprovação barra; com o HEAD aprovado, libera.
mkdir -p "$repo/sub2" "$tmp/fora"
git -C "$repo" checkout -q feat/x
touch "$repo/.auditoria-pre-subida"
head=$(git -C "$repo" rev-parse HEAD)
nada=$(jq -nc --arg s "$head" '{headRefOid:$s,isCrossRepository:false,body:"",comments:[]}')
vale=$(jq -nc --arg s "$head" '{headRefOid:$s,isCrossRepository:false,body:("auditoria-pre-subida: APROVADO "+$s),comments:[]}')
# cd de outro shell, com variável ou entre parênteses não muda a pasta do resto.
for c in 'bash -c "cd ../fora && make" && gh pr merge 12 --squash' 'sudo bash -c "cd /tmp && ls"; gh pr merge 12' \
    'timeout 300 bash -c "cd ../fora && make"; gh pr merge 12' 'if cd "$DIR"; then make; fi; gh pr merge 12' \
    'for d in a b; do cd $d; done; gh pr merge 12' 'cd "$(git rev-parse --show-toplevel)" && gh pr merge 12' 'cd "$REPO" && gh pr merge 12 --squash' \
    'cd $env:DIR; gh pr merge 12' 'cd nao-existe && gh pr merge 12' '(cd ../fora && make) && gh pr merge 12' \
    'x=$(cd ../fora && pwd); gh pr merge 12' 'MSG="a b" gh pr merge 12' "MSG='a b' gh pr merge 12" 'env MSG="a b" gh pr merge 12' \
    'out="$(gh pr merge 12 --squash)"' 'try { gh pr merge 12 } catch { echo x }' 'try { echo a } catch { gh pr merge 12 }' \
    'try { echo a } finally { gh pr merge 12 }' 'if ($x) {\n  echo a\n} else { gh pr merge 12 }' 'if ($x) { echo a } else { gh pr merge 12 }' \
    'gh pr checkout 12 && gh pr merge 12 --squash' 'git switch feat/x && gh pr merge 12' \
    'git commit -m "fix: X=" && gh pr merge 12 && echo "ok"' 'echo "use X=" && gh pr merge 12 --subject "a b"' \
    'echo "sobe X=" && gh pr merge 12 --squash && echo " fim"' "echo 'sobe X=' && gh pr merge 12 --squash && echo ' fim'" \
    'git commit -m "define FOO=" && gh pr merge 12 --subject " x"' 'VAR="a; b" gh pr merge 12' 'VAR="a & b" gh pr merge 12' \
    'A="a b" B="c; d" gh pr merge 12' 'git tag -a v1 -m "$(gh pr merge 12)"' 'git status $(gh pr merge 12 --squash)' \
    'git log $(true) "$(gh pr merge 12)"'; do
    intro "$c"
done
# O que sai do lugar não vira comando: o começo de um valor entre aspas não é posição de comando.
for c in 'BODY="Corrige A & B; ok" && echo "$BODY"' 'MSG="git push --no-verify barra" && git commit -m "$MSG"' 'CMD="gh pr merge 12" && echo "$CMD"'; do
    marca LIVRE "$c" "$nada" "$c"
done
# gh pr create dentro de $( ) de um git, e o cd de dentro do $( ) não vale no resto.
criar=('git log "$(gh pr create --fill)"' $'git add "$(cd ../fora && pwd)/x" && true\ngh pr create --fill')
for c in "${criar[@]}"; do confere BLOQ "$c"; done
aprova "$head" APROVADO
for c in "${criar[@]}"; do confere LIVRE "$c"; done
rm -rf "$repo/.git/auditoria"
# Monitor: o matcher a cobre; na forma ws não há comando.
matcher=$(jq -r '.hooks.PreToolUse[0].matcher' "$raiz/hooks/hooks.json")
for t in Bash PowerShell Monitor; do
    if [[ $t =~ ^($matcher)$ ]]; then ok "matcher cobre $t"; else ruim "matcher não cobre $t"; fi
done
monitor() { # exit-esperado rótulo tool_input
    local rc=0
    printf '{"tool_name":"Monitor","cwd":"%s","tool_input":%s}' "$repo" "$3" | trava 2>/dev/null || rc=$?
    if [ $rc = "$1" ]; then ok "Monitor: $2"; else ruim "Monitor: $2: exit $rc"; fi
}
monitor 2 'command com gh pr merge' '{"command":"gh pr merge 12","description":"x","persistent":false}'
monitor 0 'só ws' '{"ws":{"url":"wss://example.test/gh pr merge 12"},"description":"gh pr merge 12"}'
rapido 2 'centenas de VAR="a b" numa linha' "$(printf 'A%s="x y" ' {1..600})gh pr merge 12"
rapido 2 'centenas de $( ) num comando git' "git log $(printf '$(true) %.0s' {1..600}) && gh pr merge 12"
while IFS= read -r c; do
    confere BLOQ "$c"
done <<'FIM'
bash -c "cd ../fora && make" && gh pr create --fill
while read d; do cd "$d"; done < l; gh pr create --fill
gh pr create --head "$(git branch --show-current)" --fill
gh pr create --head "$BRANCH" --fill
gh pr create --body "use a opção --head nova"
gh pr create --head dono:feat/x --fill
gh pr create -H dono:nao-existe --fill
gh pr new --fill
git commit -m x && gh pr new --fill
(cd ../fora && true) && gh pr create --fill
FIM
confere LIVRE '(cd ../fora && gh pr merge 12)'
confere LIVRE 'cd ../fora && gh pr merge 12'
confere LIVRE 'cd ../fora && (cd ../repo && true) && gh pr merge 12'
aprova "$head" APROVADO
for c in 'gh pr create --head "$BRANCH" --fill' 'gh pr create --head dono:feat/x --fill' 'gh pr new --fill'; do confere LIVRE "$c"; done
rm -rf "$repo/.git/auditoria"
# head de outra branch, escrito como dono:branch, é o conferido.
git -C "$repo" branch outra main
aprova "$(git -C "$repo" rev-parse outra)" APROVADO
confere LIVRE 'gh pr create --head dono:outra --fill'
confere BLOQ 'gh pr create --head dono:feat/x --fill'
rm -rf "$repo/.git/auditoria"
# Depois de trocar de branch, o merge sem número conferiria o PR errado.
for c in 'gh pr checkout 12 && gh pr merge --squash' 'git checkout feat/x && gh pr merge --squash' 'git switch feat/x; gh pr merge' \
    'git -C . checkout feat/x && gh pr merge'; do
    rm -f "$tmp/gh-alvo"
    motivo 'trocar de branch' "$c"
    [ ! -e "$tmp/gh-alvo" ] || ruim "chamou o gh: $c"
done
outro LIVRE 'gh pr checkout 12 && gh pr merge 12 --squash' '|12' "$vale" "$nada"
outro LIVRE 'gh pr merge --squash && git checkout main' '|' "$vale" "$nada"
if grep -q '<<<' "$hook"; then ruim 'há <<< no hook: com o disco cheio ele falha e libera'; else ok 'hook sem <<<'; fi
}

grupo_lento() {
repositorio
vale=$(jq -nc --arg s "$sha" '{headRefOid:$s,isCrossRepository:false,body:("auditoria-pre-subida: APROVADO "+$s),comments:[]}')
# GitHub lento: o hook é morto aos 20 s e, morto, não bloqueia. A saída capturada acusa processo que a segure.
demora() { # rótulo comando
    local s r i=$SECONDS
    s=$(json "$2" | GH_JSON=$vale bash "$hook" 2>&1)
    r=$?
    if [ $r = 2 ] && [[ $s == *'não consegui ler o PR'* ]] && (( SECONDS - i < 20 )); then ok "$1"; else ruim "$1: exit $r em $((SECONDS - i)) s"; fi
}
GH_PRESO=1 demora 'gh preso' 'gh pr merge 12'
sleep 0.2
# bash < 5 não dá o pid do gh ao hook: lá ele termina sozinho
if [ "${BASH_VERSINFO[0]}" -lt 5 ] || ! kill -0 "$(cat "$tmp/gh-pid")" 2>/dev/null; then ok "gh preso encerrado"; else ruim "gh preso continua vivo"; fi
GH_LENTO=6 demora 'dois merges lentos: 10 s no total' 'gh pr merge 12 && gh pr merge 13'
}

# Envios de verdade. Cada caso tem repositório e remoto próprios: um envio não pode deixar o commit no remoto para o caso seguinte.
novo() {
    n=$((n + 1)); c=$tmp/$n; mkdir -p "$c/fora"
    cp -R "$m/repo" "$m/remoto.git" "$c/"
    r=$c/repo b=$c/remoto.git pasta=$c/repo
    export DIR=$r
}
aprova_em() { # ref [veredito]
    local s; s=$(git -C "$r" rev-parse "$1"); mkdir -p "$r/.git/auditoria/$s"
    echo "VEREDITO: ${2:-APROVADO}" > "$r/.git/auditoria/$s/veredito.md"
}
refs() { git -C "$b" for-each-ref; }
instalado() { json "git push" "$pasta" | trava 2>/dev/null; }
# o agente: passa pelo PreToolUse e, liberado, o comando roda de verdade
envia() { # esperado(barra|sobe|nada) comando
    local antes rc=0 visto
    antes=$(refs)
    if json "$2" "$pasta" | trava 2>"$c/erro"; then (cd "$pasta" && CLAUDE_CODE_CHILD_SESSION=1 bash -c "$2") >"$c/saida" 2>>"$c/erro" || rc=$?; fi
    if [ "$antes" != "$(refs)" ]; then visto=sobe
    elif grep -q 'Subida bloqueada' "$c/erro" "$c/saida" 2>/dev/null; then visto=barra
    elif [ $rc = 0 ]; then visto=nada
    else visto="erro $rc"; fi
    if [ "$visto" = "$1" ]; then ok "push $1: ${2:0:90}"; else ruim "push esperado $1, veio $visto: ${2:0:200} :: $(tail -3 "$c/erro")"; fi
}
na_branch() { :; }
na_main() { git -C "$r" checkout -q main; git -C "$r" commit -q --allow-empty -m direto; }
par() { # preparo comando: sem aprovação barra, com o HEAD aprovado sobe
    novo; $1; envia barra "$2"
    novo; $1; aprova_em HEAD; envia sobe "$2"
}
sozinho() { # esperado preparo comando
    novo; $2; envia "$1" "$3"
}

grupo_push() {
n=0
# Formas de chegar à base.
for c_ in 'git push origin HEAD:main' 'git push origin feat/x:main' 'git push origin +HEAD:main' 'git push --force origin HEAD:main' \
    'echo HEAD:main | xargs git push origin' 'git push origin "$(git rev-parse HEAD):main"' 'BRANCH=main; git push origin "HEAD:$BRANCH"' \
    'for x in main; do git push origin "HEAD:$x"; done' 'GIT_SSH_COMMAND="ssh -i k" git push origin HEAD:main' \
    'cd "$DIR" && git push origin HEAD:main' 'git -C "$DIR" push origin HEAD:main' '(cd ../fora && true) && git push origin HEAD:main' \
    $'git push origin \\\n  HEAD:main' 'if true; then git push origin HEAD:main; fi' 'if git push origin HEAD:main; then :; fi' \
    '! git push origin HEAD:main' '{ git push origin HEAD:main; }' 'time git push origin HEAD:main' 'command git push origin HEAD:main' \
    'env X=1 git push origin HEAD:main' 'timeout 60 git push origin HEAD:main' 'sleep 0 & git push origin HEAD:main; wait' \
    'bash -c "git push origin HEAD:main"' $'echo a\ngit push origin HEAD:main'; do
    par na_branch "$c_"
done
for c_ in 'git push origin main' 'git push' 'git push --all' 'git push --mirror origin' 'git push origin main>log' 'git push origin main 2>&1' \
    'git push origin HEAD' 'git push origin @' 'git push origin main --tags' 'git push origin feat/x main'; do
    par na_main "$c_"
done
longo=$(printf 'palavra com acentuacao %.0s' {1..4000})
par na_branch "cat >/dev/null <<EOF"$'\n'"$longo"$'\n'"EOF"$'\n'"git push origin HEAD:main"
sozinho barra na_branch 'git push --dry-run origin HEAD:main'

# Commit que ainda não existe quando o PreToolUse roda.
sozinho barra na_main 'git commit -q --allow-empty -m x && git push'
em_main() { git -C "$r" checkout -q main; }
feat_aprovada() { em_main; aprova_em feat/x; }
sozinho barra em_main 'git commit -q --allow-empty -m x && git push'
sozinho barra em_main 'git merge -q --no-ff -m m feat/x && git push'
sozinho sobe feat_aprovada 'git merge -q --no-ff -m m feat/x && git push'
parcial() { em_main; aprova_em feat/x PARCIAL; }
reprovado() { aprova_em HEAD REPROVADO; }
sozinho barra parcial 'git merge -q --no-ff -m m feat/x && git push'
sozinho barra reprovado 'git push origin HEAD:main'
commit_novo() { aprova_em HEAD; git -C "$r" commit -q --allow-empty -m correcao; }
sozinho barra commit_novo 'git push origin HEAD:main'
# o merge passa pelo marcador; quem recusa tem de ser o envio
GH_CORPO="auditoria-pre-subida: APROVADO $sha" sozinho barra na_branch 'gh pr merge 5 && git push origin HEAD:main'
if grep -q "push em 'main'" "$c/erro"; then ok 'o envio depois do merge é recusado pelo pre-push'; else ruim "quem barrou: $(cat "$c/erro")"; fi
# Merge aprovado por cima de commit direto não passa; merges aprovados em cadeia passam; octopus não.
direto_e_merge() { na_main; aprova_em feat/x; git -C "$r" merge -q --no-ff -m m feat/x; }
sozinho barra direto_e_merge 'git push origin main'
cadeia() {
    em_main; aprova_em feat/x; git -C "$r" merge -q --no-ff -m m1 feat/x
    git -C "$r" checkout -q -b feat/y; git -C "$r" commit -q --allow-empty -m y; aprova_em HEAD
    em_main; git -C "$r" merge -q --no-ff -m m2 feat/y
}
sozinho sobe cadeia 'git push origin main'
octopus() {
    git -C "$r" checkout -q -b feat/y main; git -C "$r" commit -q --allow-empty -m y; aprova_em HEAD; aprova_em feat/x
    em_main; git -C "$r" merge -q --no-ff -m o feat/x feat/y >/dev/null
}
sozinho barra octopus 'git push origin main'

# Livre: branch de trabalho, tag, apagar e branch nova.
sozinho sobe na_branch 'git push -u origin feat/x'
sozinho sobe na_branch 'git tag v1 && git push origin v1'
sozinho sobe na_branch 'git tag v1 && git push --tags origin'
sozinho sobe na_branch 'git push origin "$(git branch --show-current)"'
sozinho sobe na_branch 'git checkout -q -b nova && git push -u origin nova'
remotas() { git -C "$r" push -q origin feat/x:feat/y feat/x:develop; }
sozinho sobe remotas 'git push origin --delete feat/y'
sozinho sobe remotas 'git push origin --delete develop'
sozinho nada na_branch 'git push origin origin/main:main'
sozinho barra na_branch 'git push ../remoto.git HEAD:main'
aprovada() { aprova_em HEAD; }
sozinho sobe aprovada 'git push ../remoto.git HEAD:main'
# De dentro de um worktree.
no_worktree() { git -C "$r" worktree add -q "$c/wt" -b feat/w; git -C "$c/wt" commit -q --allow-empty -m w; touch "$c/wt/.auditoria-pre-subida"; pasta=$c/wt; }
wt_aprovado() { no_worktree; aprova_em feat/w; }
sozinho barra no_worktree 'git push origin HEAD:main'
sozinho sobe wt_aprovado 'git push origin HEAD:main'
# Bases trocadas e trava desligada.
export AUDITORIA_BASES=trunk
sozinho sobe na_branch 'git push origin HEAD:main'
sozinho barra na_branch 'git push origin HEAD:trunk'
unset AUDITORIA_BASES
desligada() { rm "$r/.auditoria-pre-subida"; }
sozinho sobe desligada 'git push origin HEAD:main'
sozinho sobe desligada 'git push --no-verify origin HEAD:main'
# O arquivo na base do remoto ativa, mesmo apagado na branch; a base padrão e o nome do remoto são os do repositório.
desliga() {
    mkdir "$r/sub"; touch "$r/sub/x"; git -C "$r" add -A; git -C "$r" commit -q -m ativa; git -C "$r" push -q origin HEAD:main
    git -C "$r" rm -q .auditoria-pre-subida; git -C "$r" commit -q -m desliga
}
sozinho barra desliga 'git push origin HEAD:main'
sozinho barra desliga 'git -C sub push origin HEAD:main'
na_sub() { desliga; pasta=$r/sub; }
sozinho barra na_sub 'git push origin HEAD:main'
trunk() { desliga; git -C "$r" push -q origin origin/main:refs/heads/trunk; git -C "$r" remote set-head origin trunk; }
sozinho barra trunk 'git push origin HEAD:trunk'
upstream() { desliga; git -C "$r" remote rename origin upstream; }
sozinho barra upstream 'git push upstream HEAD:main'
# cd e git -C literais, com a sessão fora do repositório.
fora() { pasta=$c/fora; }
for c_ in 'cd ../repo && git push origin HEAD:main' 'cd ../repo && git -C . push origin HEAD:main' 'git -C ../repo push origin HEAD:main' \
    'if cd ../repo; then git push origin HEAD:main; fi' 'bash -c "cd ../repo && git push origin HEAD:main"'; do
    par fora "$c_"
done
novo; fora; json 'Set-Location -Path ../repo; git push origin HEAD:main' "$pasta" | trava
if [ -x "$r/.git/hooks/pre-push" ]; then ok 'Set-Location instala na pasta trocada'; else ruim 'Set-Location não instalou'; fi

# --no-verify pularia o gancho.
for c_ in 'git push --no-verify -u origin feat/x' 'git push -u origin feat/x --no-verif' 'git push --no-veri origin feat/x' \
    'git push -u origin "$(git branch --show-current)" --no-verify' $'git push -u origin feat/x \\\n  --no-verify' \
    'bash -c "git push --no-verify origin HEAD:main"'; do
    sozinho barra na_branch "$c_"
done
sozinho sobe na_branch 'git commit --no-verify -q --allow-empty -m x && git push -u origin feat/x'

# Pessoa no terminal (sem a marca do agente) nunca é afetada, nem com a trava apagada; o agente sem o script é recusado.
pessoa() { # rótulo
    if (cd "$r" && git push -q origin HEAD:main) 2>"$c/erro"; then ok "$1"; else ruim "$1: $(cat "$c/erro")"; fi
}
novo; instalado; pessoa 'pessoa envia com o gancho instalado'
novo; instalado; rm -rf "$r/.git/auditoria"; pessoa 'pessoa envia sem <common>/auditoria'
novo; instalado; rm "$r/.git/auditoria/pre-push"
antes=$(refs)
if ! (cd "$r" && CLAUDE_CODE_CHILD_SESSION=1 git push -q origin HEAD:main) 2>/dev/null && [ "$antes" = "$(refs)" ]; then ok 'agente sem o script é recusado'; else ruim 'agente sem o script passou'; fi
# O terminal integrado de IDE tem CLAUDECODE e não é o agente.
novo; instalado; CLAUDECODE=1 pessoa 'terminal de IDE (só CLAUDECODE) envia'
# Claude Code sem a marca: o pre-push não reconheceria o agente, então o PreToolUse barra o push. O gh não muda.
sem_marca() { # esperado(BLOQ|LIVRE) comando [motivo]
    local v=LIVRE
    json "$2" "$pasta" | CLAUDECODE=1 bash "$hook" 2>"$c/erro"; [ $? = 2 ] && v=BLOQ
    if [ "$v" = "$1" ] && { [ -z "${3:-}" ] || grep -qF "$3" "$c/erro"; }; then ok "sem a marca, $1: $2"; else ruim "sem a marca, esperado $1, veio $v: $2 :: $(cat "$c/erro")"; fi
}
novo
for c_ in 'git push' 'git push -u origin feat/x' 'cd . && git push origin HEAD:main' 'bash -c "git push origin HEAD:main"'; do
    sem_marca BLOQ "$c_" 'atualize o Claude Code (2.1.172 ou mais novo)'
done
sem_marca LIVRE 'git commit -m "explica o git push"'
sem_marca LIVRE 'timeout "$T" git push origin HEAD:main' # limite: o aviso de versão depende de o texto achar o push
sem_marca BLOQ 'gh pr merge 12' 'sem auditoria aprovada'
aprova_em HEAD; sem_marca LIVRE 'gh pr merge 12'
novo; desligada; sem_marca LIVRE 'git push origin HEAD:main'

# Instalação: atualiza o script, não deixa resto e não troca o que já está lá.
novo; instalado; echo velho > "$r/.git/auditoria/pre-push"; instalado
if cmp -s "$hook" "$r/.git/auditoria/pre-push"; then ok 'gancho desatualizado atualizado'; else ruim 'gancho ficou velho'; fi
novo; instalado & instalado; wait
if cmp -s "$hook" "$r/.git/auditoria/pre-push" && [ -x "$r/.git/hooks/pre-push" ] && ! compgen -G "$r/.git/*/pre-push.*" | grep -qv 'sample$'; then
    ok 'dois PreToolUse ao mesmo tempo'; else ruim 'dois PreToolUse: arquivo estragado ou resto'; fi
if [ "$(id -u)" != 0 ]; then
    so_leitura() { rm -rf "$r/.git/hooks"; mkdir "$r/.git/hooks"; chmod a-w "$r/.git/hooks"; }
    sozinho barra so_leitura 'git push -u origin feat/x'
    if grep -q 'não consegui gravar' "$c/erro"; then ok 'motivo de pasta só de leitura'; else ruim "motivo: $(cat "$c/erro")"; fi
fi

# pre-push de terceiro: intacto, com as linhas a acrescentar na mensagem. Este lê a entrada, como o do git-lfs.
terceiro() { # arquivo
    mkdir -p "${1%/*}"; printf '#!/bin/sh\ncat > "$(git rev-parse --git-common-dir)/lido"\n' > "$1"; chmod +x "$1"; cp "$1" "$c/antes"
}
cola() { # arquivo: as linhas da mensagem, logo depois do #!
    local l; l=$(sed -n '/^if \[ -n/,/^fi$/p' "$c/erro")
    { head -1 "$1"; printf '%s\n' "$l"; tail -n +2 "$1"; } > "$c/novo"; cat "$c/novo" > "$1"; cp "$1" "$c/antes"
}
alheio() { # rótulo preparo arquivo-do-gancho
    local h
    novo; $2; h=$r/$3
    envia barra 'git push -u origin feat/x'
    if cmp -s "$h" "$c/antes" && grep -qF "$3" "$c/erro"; then ok "$1: arquivo intacto e citado"; else ruim "$1: $(cat "$c/erro")"; fi
    cola "$h"
    envia barra 'git push origin HEAD:main'
    if cmp -s "$h" "$c/antes"; then ok "$1: intacto com as linhas"; else ruim "$1: a trava mexeu no arquivo"; fi
    # o dry-run também roda o pre-push, sem gastar o caso seguinte
    if (cd "$r" && CLAUDECODE=1 git push -q --dry-run origin HEAD:main) 2>"$c/erro"; then ok "$1: as linhas ignoram o terminal de IDE"; else ruim "$1: terminal de IDE barrado: $(cat "$c/erro")"; fi
    aprova_em HEAD
    envia sobe 'git push origin HEAD:main'
    if grep -q refs/heads/main "$r/.git/lido"; then ok "$1: a entrada chega a quem já lia"; else ruim "$1: entrada perdida"; fi
}
de_terceiro() { terceiro "$r/.git/hooks/pre-push"; }
alheio 'pre-push de terceiro' de_terceiro .git/hooks/pre-push
sozinho nada de_terceiro 'git commit -q --allow-empty -m "explica o git push"'
[ -e "$r/.git/lido" ] && ruim 'commit rodou o pre-push'
hooks_path() { git -C "$r" config core.hooksPath .ganchos; terceiro "$r/.ganchos/pre-push"; }
alheio 'core.hooksPath' hooks_path .ganchos/pre-push
vazio() { git -C "$r" config core.hooksPath .ganchos; }
sozinho barra vazio 'git push -u origin feat/x'
if [ ! -e "$r/.ganchos" ]; then ok 'core.hooksPath sem pre-push: nada criado'; else ruim 'criou em core.hooksPath'; fi
# husky 9: o _/pre-push gerado só chama o ../pre-push do projeto, com sh -e.
husky() {
    git -C "$r" config core.hooksPath .husky/_; mkdir -p "$r/.husky/_"
    printf 'n=$(basename "$0")\ns=$(dirname "$(dirname "$0")")/$n\n[ ! -f "$s" ] && exit 0\nsh -e "$s" "$@"\n' > "$r/.husky/_/h"
    printf '#!/usr/bin/env sh\n. "$(dirname "$0")/h"\n' > "$r/.husky/_/pre-push"; chmod +x "$r/.husky/_/pre-push"
    terceiro "$r/.husky/pre-push"
}
alheio 'husky' husky .husky/pre-push
sem_x() { de_terceiro; printf '#!/bin/sh\n# auditoria/pre-push\n' > "$r/.git/hooks/pre-push"; }
sozinho barra sem_x 'git push -u origin feat/x'
# git log $( ) não esconde o --no-verify de dentro.
sozinho barra na_branch 'git log $(git push --no-verify origin x)'

# A origem chega ao pre-push como foi digitada: com espaço ou com \c (o echo do dash corta ali).
com_espaco() { GIT_COMMITTER_DATE=2000-01-01T00:00:00 git -C "$r" commit -q --allow-empty -m 'duas palavras ac'; }
cola_em() { # arquivo do gancho alheio: barra uma vez e cola as linhas da mensagem
    json 'git push' "$r" | trava 2>"$c/erro"; cola "$1"
}
colado() { de_terceiro; cola_em "$r/.git/hooks/pre-push"; com_espaco; }
for o in 'HEAD^{/duas palavras}' 'HEAD@{1 day ago}'; do
    par com_espaco "git push origin '$o:main'"
    sozinho sobe com_espaco "git push origin '$o:refs/heads/feat/x'"
done
for o in 'HEAD^{/duas palavras}' 'HEAD@{1 day ago}' 'HEAD^{/a\c}'; do
    par colado "git push origin '$o:main'"
done
sozinho nada colado 'git push origin origin/main:main' # entrada vazia pelas linhas coladas

# A entrada direto no gancho.
direto() { # exit-esperado rótulo entrada
    local rc=0
    printf '%s' "$3" | (cd "$r" && CLAUDE_CODE_CHILD_SESSION=1 bash .git/auditoria/pre-push origin x) 2>/dev/null || rc=$?
    if [ $rc = "$1" ]; then ok "entrada: $2"; else ruim "entrada: $2: exit $rc"; fi
}
novo; instalado
z=0000000000000000000000000000000000000000
direto 2 'linha sem quebra no fim' "x $sha refs/heads/main $z"
direto 2 'várias refs' "x $sha refs/heads/feat/x $z"$'\n'"x $sha refs/heads/main $z"$'\n'
direto 0 'apagar' "(delete) $z refs/heads/main $sha"$'\n'
direto 0 'vazia' ''
direto 0 'linha em branco' $'\n'
direto 2 'linha que não se entende' $'lixo\n'

# Linhas num core.hooksPath de todos os projetos: sem a trava no projeto, nada muda.
global() { git -C "$r" config core.hooksPath .ganchos; terceiro "$r/.ganchos/pre-push"; cola_em "$r/.ganchos/pre-push"; }
sem_trava() { global; rm -rf "$r/.git/auditoria"; desligada; }
for d in feat/x main; do
    sozinho sobe sem_trava "git push origin HEAD:$d"
    if grep -q "refs/heads/$d" "$r/.git/lido"; then ok "sem a trava, a entrada de $d chega a quem lê"; else ruim "sem a trava, entrada de $d perdida"; fi
done
novo; global; rm -rf "$r/.git/auditoria"
antes=$(refs)
if ! (cd "$r" && CLAUDE_CODE_CHILD_SESSION=1 git push -q origin HEAD:main) 2>/dev/null && [ "$antes" = "$(refs)" ]; then ok 'com o arquivo e sem o script, recusado'; else ruim 'com o arquivo e sem o script, passou'; fi
pela_base() { global; desliga; }
sozinho barra pela_base 'git push origin HEAD:main'

# husky sem o _ (dependências não instaladas): o git não roda gancho nenhum.
sem_() { # rótulo trecho-da-mensagem
    envia barra 'git push -u origin feat/x'
    if grep -qF "$2" "$c/erro" && ! grep -qF '.husky/_/pre-push' "$c/erro"; then ok "husky sem _: $1"; else ruim "husky sem _: $1: $(cat "$c/erro")"; fi
}
novo; husky; rm -rf "$r/.husky/_"; sem_ 'sem as linhas, manda colar no .husky/pre-push' '.husky/pre-push'
novo; husky; cola_em "$r/.husky/pre-push"; rm -rf "$r/.husky/_"; sem_ 'com as linhas, pede o prepare' 'prepare'
# Pasta /_ que não é do husky e já chama a trava segue livre.
outra_() { git -C "$r" config core.hooksPath .ganchos/_; terceiro "$r/.ganchos/_/pre-push"; cola_em "$r/.ganchos/_/pre-push"; }
sozinho sobe outra_ 'git push -u origin feat/x'
}

falhas=0
for g in merge lento push; do
    ( tmp=$tmp/$g; mkdir -p "$tmp"; cria_gh; "grupo_$g"; echo "fim $g" ) > "$tmp/$g.log" 2>&1 &
done
wait
for g in merge lento push; do
    cat "$tmp/$g.log"
    grep -qx "fim $g" "$tmp/$g.log" || ruim "o grupo $g não chegou ao fim"
    falhas=$((falhas + $(grep -c '^FALHA' "$tmp/$g.log")))
done
[ "$falhas" = 0 ] && echo "tudo ok" || { echo "$falhas falha(s)"; exit 1; }
