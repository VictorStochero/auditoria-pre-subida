#!/bin/bash
# PreToolUse (Bash|PowerShell): abrir PR, mesclar PR e push direto numa branch base só com auditoria APROVADA do commit que sobe.
# Só age em repositório com o arquivo .auditoria-pre-subida na raiz ou numa base de qualquer remoto; os demais projetos da máquina ficam livres.
SECONDS=0
in=$(cat)
cmd=$(printf '%s' "$in" | grep -oE '"command"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"' | head -1 \
    | sed -E 's/^"command"[[:space:]]*:[[:space:]]*"//; s/"$//; s/\\"/"/g; s/\\\\/\\/g')
[ -n "$cmd" ] || exit 0
# \n, \r e \t do JSON colariam uma letra antes do gh no começo da linha
printf '%s' "$cmd" | sed -E 's/\\[nrt]/ /g' | grep -qE '(^|[^[:alnum:]_-])(git(\.exe)?([[:space:]].*)?[[:space:]]push|gh(\.exe)?[[:space:]]+pr[[:space:]]+(create|merge))([^[:alnum:]_-]|$)' || exit 0
wd=$(printf '%s' "$in" | grep -oE '"cwd"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"' | head -1 \
    | sed -E 's/^"cwd"[[:space:]]*:[[:space:]]*"//; s/"$//; s/\\\\/\//g')
[ -n "$wd" ] || wd=$PWD

bloqueia() {
    echo "Subida bloqueada: $1 Rode a skill /auditoria-pre-subida:auditar neste repositório e suba depois do VEREDITO: APROVADO." >&2
    exit 2
}
ativo() { # dir; o arquivo numa base do remoto também ativa: apagá-lo na branch não desliga o bloqueio
    local raiz b r bs; raiz=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || return 1
    [ -f "$raiz/.auditoria-pre-subida" ] && return 0
    bs=$(bases "$1")
    # um processo só, e pela entrada: como argumento, o Git Bash converteria "a/b:c" em lista de caminhos do Windows
    for r in $(git -C "$1" remote); do for b in $bs; do echo "refs/remotes/$r/$b:.auditoria-pre-subida"; done; done \
        | git -C "$1" cat-file --batch-check 2>/dev/null | grep -q ' blob '
}
aprovado() { # dir sha → veredito local em <git-common-dir>/auditoria/<sha>/veredito.md
    local comum
    comum=$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
    [ -n "$2" ] && head -1 "$comum/auditoria/$2/veredito.md" 2>/dev/null | grep -q '^VEREDITO: APROVADO'
}
aprovado_ou_merge() { # dir sha ref-remota; shortcut: merge na base vale pelo segundo pai auditado, sem auditar a resolução de conflito
    git -C "$1" merge-base --is-ancestor "$2" "$3" 2>/dev/null && return 0 # já está no remoto: nada novo sobe
    aprovado "$1" "$2" && return 0
    git -C "$1" rev-parse -q --verify "$2^3" >/dev/null 2>&1 && return 1 # octopus: pais além do segundo não seriam conferidos
    local p
    p=$(git -C "$1" rev-parse -q --verify "$2^2" 2>/dev/null) && aprovado "$1" "$p" || return 1
    p=$(git -C "$1" rev-parse -q --verify "$2^1" 2>/dev/null) && aprovado_ou_merge "$1" "$p" "$3"
}
bases() { # dir
    local padrao; padrao=$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
    echo "${AUDITORIA_BASES:-main master homologacao desenvolvimento develop production producao staging} ${padrao#origin/}"
}
eh_base() { # branch dir
    local b
    for b in $(bases "$2"); do [ "$1" = "$b" ] && return 0; done
    return 1
}
# o que vem depois do trecho atual; ${norm#*"$seg"} leva dezenas de segundos em comando longo, e o hook morto não bloqueia
depois() { printf '\n'; tail -n +$((trecho + 1)) <<<"$norm"; }

confere_push() { # dir args...
    local dir=$1; shift
    local a remoto="" refs=() pula=0 todas=0 tags=0
    # o que está entre crases não é argumento do push: cada par vira uma crase só
    # shellcheck disable=SC2046 # set -f ativo
    [[ $* != *'`'* ]] || set -- $(sed -E 's/`[^`]*`/`/g' <<<"$*")
    for a in "$@"; do
        if [ $pula = 1 ]; then pula=0; continue; fi
        case "$a" in
            -d|--delete|--dry-run|-n) return 0 ;;
            --all|--branches|--mirror) todas=1 ;;
            --tags) tags=1 ;;
            -o|--push-option|--repo|--receive-pack|--exec) pula=1 ;;
            '>'|'>>'|'&>'|'&>>'|[0-9]'>'|[0-9]'>>') pula=1 ;; # redireção: o arquivo vem na palavra seguinte
            [\<\>]*|'&>'*|[0-9]'>'*) ;;
            -*) ;;
            *) if [ -z "$remoto" ]; then remoto=$a
               elif [ "$a" = tag ]; then pula=1 tags=1 # "tag <nome>" não é branch
               else refs+=("$a"); fi ;;
        esac
    done
    # shellcheck disable=SC2207 # set -f ativo e nome de branch sem espaço; mapfile não existe no bash 3.2 do macOS
    [ $todas = 1 ] && refs=($(git -C "$dir" for-each-ref --format='%(refname:short)' refs/heads))
    [ ${#refs[@]} = 0 ] && [ $tags = 0 ] && refs=("$(git -C "$dir" symbolic-ref -q --short HEAD 2>/dev/null)")
    # $( ) antes do ":" parte o refspec: o destino vem colado no ")", no começo de um trecho adiante
    local b re resto ult=$((${#refs[@]} - 1))
    if [ $ult -ge 0 ] && [[ ${refs[ult]} == *\$ && ${refs[ult]} != *:* ]]; then
        resto=$(depois)
        for b in $(bases "$dir") HEAD @; do
            # colado no ")" só vale sufixo (~1, ^{…}, /x): letra ou número é outra linha do comando
            re=$'\n''([^[:alnum:]_=[:space:]:][^[:space:]:]*)?:(refs/heads/)?'"$b"'([[:space:]]|$)'
            [[ $resto =~ $re ]] && { refs[ult]+=:$b; break; }
        done
    fi
    local r src dst sha atual
    atual=$(git -C "$dir" symbolic-ref -q --short HEAD 2>/dev/null)
    for r in "${refs[@]}"; do
        r=${r#+}
        # variável, $( ) e crase viram *: não dá para saber o que são
        [[ $r != *[\$\`]* ]] || r=$(printf '%s' "$r" | sed -E -e ':a' -e 's/\$\{[^{}]*\}/*/' -e 'ta' -e 's/\$([[:alnum:]_]+|[@*#?!])?|`[^:]*/*/g')
        src=${r%%:*}; dst=${r#*:}
        dst=${dst#refs/heads/}
        # destino com * conta como a branch atual só se ela couber no nome
        # shellcheck disable=SC2053
        [[ $dst != *\** ]] || [[ $atual != $dst ]] || dst=$atual
        case "$dst" in HEAD|@) dst=$atual ;; esac
        eh_base "$dst" "$dir" || continue
        if [[ $src == *\** ]]; then
            [[ $r != *:* ]] || bloqueia "push em '$dst' com origem que não dá para saber (variável, \$(…) ou crase): escreva a branch ou o commit por extenso."
            src=HEAD
        fi
        sha=$(git -C "$dir" rev-parse -q --verify "${src:-HEAD}^{commit}" 2>/dev/null) || continue
        aprovado_ou_merge "$dir" "$sha" "refs/remotes/${remoto:-origin}/$dst" || bloqueia "push direto em '$dst' com ${sha:0:9} sem auditoria aprovada."
    done
}
confere_pr_create() { # dir args...
    local dir=$1; shift
    local a head="" prox=0
    for a in "$@"; do
        [ $prox = 1 ] && { head=$a; prox=0; continue; }
        case "$a" in -H|--head) prox=1 ;; --head=*) head=${a#--head=} ;; esac
    done
    local sha; sha=$(git -C "$dir" rev-parse -q --verify "${head:-HEAD}^{commit}" 2>/dev/null) || return 0
    aprovado "$dir" "$sha" || bloqueia "gh pr create com ${sha:0:9} sem auditoria aprovada."
}
# --jq do gh (regex de Go): sai "<vale|recusado|nenhum> <head>"; nenhum texto do PR chega à saída.
# Qualquer um comenta num repositório público: o corpo só vale fora de fork; o comentário, com vínculo.
marcador='(.headRefOid | strings | select(test("^[0-9a-f]{40}$"))) as $s
| ("auditoria-pre-subida: APROVADO " + $s) as $m
| ("^[ \\t]*([-*+][ \\t]+|[0-9]+[.)][ \\t]+)?[*` \\t]*auditoria-pre-subida: APROVADO [*` ]*" + $s + "([^0-9A-Za-z]|$)") as $linha
| [ (select(.isCrossRepository == false) | .body),
    (.comments[]? | select(.authorAssociation == "OWNER" or .authorAssociation == "MEMBER" or .authorAssociation == "COLLABORATOR") | .body) ] as $confiaveis
| (if any($confiaveis[] | strings | split("\n")[]; test($linha)) then "vale"
   elif any((.body, .comments[]?.body) | strings; contains($m)) then "recusado"
   else "nenhum" end) + " " + $s'
confere_pr_merge() { # dir args...
    local dir=$1; shift
    local a alvo="" pula=0 auto=0 repo=$gh_repo le_repo=0 texto=0 com_r=0
    local repo_tarde="gh pr merge com -R depois de opção com valor, comentário ou corte: ponha o -R logo depois de 'merge', antes de qualquer opção com valor."
    for a in "$@"; do
        if [ $le_repo = 1 ]; then repo=$a; le_repo=0; continue; fi
        # as aspas já saíram: depois de um valor, -R pode ser parte dele
        if [[ $a =~ ^(-[dmrs]*R|--repo)(=?)(.*)$ && $a != --repo[[:alnum:]_-]* ]]; then
            [ $texto = 0 ] || bloqueia "$repo_tarde"
            com_r=1 repo=${BASH_REMATCH[3]}
            [ -n "${BASH_REMATCH[2]}$repo" ] || le_repo=1
            [ -n "$repo" ] || [ $le_repo = 1 ] || bloqueia "gh pr merge com -R sem valor."
            continue
        fi
        # opção com valor ou comentário (#12 é o PR): o valor pode ter espaço ou parênteses
        [[ $a =~ ^(--(body|body-file|subject|match-head-commit|author-email)(=|$)|-[dmrs]*[AFbt]|#($|[^0-9])) ]] && texto=1
        [[ $a == *'`'* || $a == *\$* || $a == *[\<\\] ]] && texto=1 # $( ), $VAR, crase, <( ) e \ no fim da linha
        [[ $a == --auto || $a == --auto=true ]] && auto=1
        [ $texto = 0 ] || continue # daí em diante, nem alvo nem --disable-auto são confiáveis
        if [ $pula = 1 ]; then pula=0; continue; fi
        case "$a" in
            --disable-auto) return 0 ;; # desligar não mescla nada
            '>'|'>>'|'&>'|'&>>'|[0-9]'>'|[0-9]'>>') pula=1 ;; # redireção: o arquivo vem na palavra seguinte
            [\<\>]*|'&>'*|[0-9]'>'*) ;;
            -*) ;;
            *) [ -z "$alvo" ] && alvo=$a ;;
        esac
    done
    # o corte esconde --auto e -R em outro pedaço: o --auto vale no comando inteiro; o -R, daqui para a frente e só se nenhum veio antes
    [ $texto = 0 ] || [[ ! $norm =~ (^|[[:space:]])--auto(=true)?([[:space:]]|$) ]] || auto=1
    [ $auto = 0 ] || bloqueia "gh pr merge --auto mescla depois commits que ninguém auditou; mescle sem --auto."
    [ $le_repo = 0 ] || bloqueia "gh pr merge com -R sem valor."
    [ $texto = 0 ] || [ $com_r = 1 ] || [[ ! $(depois) =~ (^|[[:space:]])(-[dmrs]*R|--repo([=[:space:]]|$)) ]] || bloqueia "$repo_tarde"
    [ $texto = 0 ] || [ -n "$alvo" ] || bloqueia "gh pr merge com opção com valor, comentário, variável ou corte sem o PR antes: ponha o número do PR logo depois de 'merge'."
    [ $via_xargs = 0 ] || [[ $alvo =~ ^#?[0-9]+$ ]] || bloqueia "xargs com gh pr merge sem o número do PR no comando: ponha o número logo depois de 'merge'."
    local estado sha motivo="" resta=$((10 - SECONDS)) falha="não consegui ler o PR pelo gh para conferir a auditoria."
    [ $resta -gt 0 ] || bloqueia "$falha"
    # 10 s no total: o hook é morto aos 20 s e, morto, não bloqueia. exec e 2>/dev/null para o gh não segurar o stderr.
    if ! read -r -t $resta estado sha < <(exec 2>/dev/null; cd "$dir" && exec gh pr view $alvo ${repo:+"--repo=$repo"} --json headRefOid,isCrossRepository,body,comments --jq "$marcador") || [ -z "$sha" ]; then
        kill $! 2>/dev/null # bash 3.2 não dá o pid: lá o gh termina sozinho
        bloqueia "$falha"
    fi
    aprovado "$dir" "$sha" && return 0
    # quem mescla em outra máquina não tem o veredito local: vale o marcador que a skill põe no PR
    [ "$estado" = vale ] && return 0
    [ "$estado" = recusado ] && motivo=" O marcador não valeu: precisa começar a linha, no corpo de PR que não é de fork ou em comentário de dono, membro ou colaborador."
    bloqueia "gh pr merge com ${sha:0:9} sem auditoria aprovada (nem local, nem marcador no PR).$motivo"
}

set -f
# "#12" sem aspas depois de espaço é comentário do shell: vira ##12 para a regra de comentário pegar.
norm=$(printf '%s\n' "$cmd" | sed -E 's/\\r\\n/\\n/g; s/(\\n)(\\t)+/\1/g; s/\\n/\n/g; s/(&&|\|\||;|\||\(|\))/\n/g; s/(^|[^<>&])&([^>&]|$)/\1\n\2/g; s/([[:space:]])#([0-9])/\1##\2/g; s/["'"'"']//g')
laco='(^|[[:space:]])(for|while|until)([[:space:]]|$)' # "do" é palavra do português: só introduz comando onde há laço
com_valor='^(-[[:alnum:]]*[ugkshpCDUTnPILdaeo]|--(user|group|signal|kill-after|unset|chdir|max-args|replace|adjustment))$'
tem_laco=0; [[ $norm =~ $laco ]] && tem_laco=1 # uma vez: por linha, um heredoc longo passa do limite do hook
trecho=0
while IFS= read -r seg; do
    trecho=$((trecho + 1))
    # shellcheck disable=SC2086
    set -- ${seg%[[:space:]]\}} # o } que fecha o bloco não é argumento
    gh_repo="" lancado=0 via_xargs=0
    # pula o que só introduz o comando: atribuições, palavras do shell e lançadores com opções e números
    while [ $# -gt 0 ]; do
        case $1 in
            GH_REPO=*) gh_repo=${1#GH_REPO=} ;;
            -*) [ $lancado = 1 ] || break
                # opção com valor separado (sudo -u x) engole a palavra seguinte, menos outra opção, git e gh
                [[ $1 =~ $com_valor && ! ${2:-git} =~ (^-|(^|/)(git|gh)(\.exe)?$) ]] && shift ;;
            *=*) ;;
            *) case ${1##*[/\\]} in
                   then|else|elif|if|while|until|'!'|'{') ;;
                   do) [ $tem_laco = 1 ] || break ;;
                   xargs) lancado=1 via_xargs=1 ;;
                   time|timeout|env|command|exec|nohup|nice|sudo|bash|sh|zsh|pwsh|powershell|eval) lancado=1 ;;
                   [0-9]*) [ $lancado = 1 ] || break ;;
                   *) break ;;
               esac ;;
        esac
        shift
    done
    [ $# -gt 0 ] || continue
    prog=${1##*[/\\]}; prog=${prog%.exe}; shift
    dir=$wd
    case "$prog" in
        cd|pushd|Set-Location|sl)
            case "${1:-}" in -Path|-LiteralPath) shift ;; esac
            case "${1:-}" in
                '') ;;
                /*|[A-Za-z]:*) wd=$1 ;;
                \~*) wd=$HOME${1#\~} ;;
                *) wd=$wd/$1 ;;
            esac
            ;;
        git)
            while [ $# -gt 0 ]; do
                case "$1" in
                    -C) case "$2" in /*|[A-Za-z]:*) dir=$2 ;; *) dir=$dir/$2 ;; esac; shift 2 ;;
                    -c) shift 2 ;;
                    -*) shift ;;
                    *) break ;;
                esac
            done
            [ "${1:-}" = push ] && ativo "$dir" && { shift; confere_push "$dir" "$@"; }
            ;;
        gh)
            [ "${1:-}" = pr ] && ativo "$dir" || continue
            case "${2:-}" in
                create) shift 2; confere_pr_create "$dir" "$@" ;;
                merge) shift 2; confere_pr_merge "$dir" "$@" ;;
            esac
            ;;
    esac
done <<<"$norm"
exit 0
