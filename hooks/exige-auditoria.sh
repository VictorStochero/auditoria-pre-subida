#!/bin/bash
# PreToolUse (Bash|PowerShell): abrir PR, mesclar PR e push direto numa branch base só com auditoria APROVADA do commit que sobe.
# Só age em repositório com o arquivo .auditoria-pre-subida na raiz ou numa base de qualquer remoto; os demais projetos da máquina ficam livres.
in=$(cat)
cmd=$(printf '%s' "$in" | grep -oE '"command"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"' | head -1 \
    | sed -E 's/^"command"[[:space:]]*:[[:space:]]*"//; s/"$//; s/\\"/"/g; s/\\\\/\\/g')
[ -n "$cmd" ] || exit 0
printf '%s' "$cmd" | grep -qE '(^|[^[:alnum:]_-])(git(\.exe)?([[:space:]].*)?[[:space:]]push|gh(\.exe)?[[:space:]]+pr[[:space:]]+(create|merge))([[:space:]]|$)' || exit 0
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

confere_push() { # dir args...
    local dir=$1; shift
    local a remoto="" refs=() pula=0 todas=0 tags=0
    for a in "$@"; do
        if [ $pula = 1 ]; then pula=0; continue; fi
        case "$a" in
            -d|--delete|--dry-run|-n) return 0 ;;
            --all|--branches|--mirror) todas=1 ;;
            --tags) tags=1 ;;
            -o|--push-option|--repo|--receive-pack|--exec) pula=1 ;;
            -*) ;;
            *) if [ -z "$remoto" ]; then remoto=$a; else refs+=("$a"); fi ;;
        esac
    done
    # shellcheck disable=SC2207 # set -f ativo e nome de branch sem espaço; mapfile não existe no bash 3.2 do macOS
    [ $todas = 1 ] && refs=($(git -C "$dir" for-each-ref --format='%(refname:short)' refs/heads))
    [ ${#refs[@]} = 0 ] && [ $tags = 0 ] && refs=("$(git -C "$dir" symbolic-ref -q --short HEAD 2>/dev/null)")
    local r src dst sha
    for r in "${refs[@]}"; do
        r=${r#+}; src=${r%%:*}; dst=${r#*:}
        dst=${dst#refs/heads/}
        case "$dst" in HEAD|@) dst=$(git -C "$dir" symbolic-ref -q --short HEAD 2>/dev/null) ;; esac
        eh_base "$dst" "$dir" || continue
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
    local a alvo="" pula=0 auto=0 repo=$gh_repo le_repo=0
    for a in "$@"; do
        if [ $pula = 1 ]; then pula=0; continue; fi
        if [ $le_repo = 1 ]; then repo=$a; le_repo=0; continue; fi
        if [[ $a =~ ^(-[dmrs]*R|--repo)(=?)(.*)$ ]]; then
            repo=${BASH_REMATCH[3]}
            [ -n "$repo${BASH_REMATCH[2]}" ] || le_repo=1
            [ -n "$repo" ] || [ $le_repo = 1 ] || bloqueia "gh pr merge com --repo vazio."
            continue
        fi
        case "$a" in
            -t|--subject|-b|--body|-F|--body-file|-A|--match-head-commit|--author-email) pula=1 ;;
            --disable-auto) return 0 ;; # desligar não mescla nada
            --auto|--auto=true) auto=1 ;;
            -*) ;;
            *) [ -z "$alvo" ] && alvo=$a ;;
        esac
    done
    [ $auto = 0 ] || bloqueia "gh pr merge --auto mescla depois commits que ninguém auditou; mescle sem --auto."
    [ $le_repo = 0 ] || bloqueia "gh pr merge com -R sem valor."
    [ $texto_solto = 0 ] || bloqueia "gh pr merge com -R e texto que o hook não separa do comando; use --body-file."
    local info estado sha motivo=""
    info=$(cd "$dir" 2>/dev/null && gh pr view $alvo ${repo:+"--repo=$repo"} --json headRefOid,isCrossRepository,body,comments --jq "$marcador" 2>/dev/null) \
        || bloqueia "não consegui ler o PR pelo gh para conferir a auditoria."
    read -r estado sha <<<"$info"
    aprovado "$dir" "$sha" && return 0
    # quem mescla em outra máquina não tem o veredito local: vale o marcador que a skill põe no PR
    [ "$estado" = vale ] && return 0
    [ "$estado" = recusado ] && motivo=" O marcador não valeu: precisa começar a linha, no corpo de PR que não é de fork ou em comentário de dono, membro ou colaborador."
    bloqueia "gh pr merge com ${sha:0:9} sem auditoria aprovada (nem local, nem marcador no PR).$motivo"
}

# Troca por x o valor entre aspas de --body/--subject: não é opção nem separa comando. As aspas são lidas em
# pares, da esquerda para a direita; texto duplo com $ ou crase fica, porque pode executar comando.
esconde_texto() {
    awk '{
        s = $0; o = ""
        while (match(s, /\\.|"([^"\\]|\\.)*"|\047[^\047]*\047/)) {
            o = o substr(s, 1, RSTART - 1); q = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
            t = q; gsub(/\\./, "", t)
            if (q != "\\n" && !(t ~ /^"/ && t ~ /[$`]/) &&
                o ~ /(^|[ \t])((--body|--subject)([ \t]+|=)|-[dmrs]*[bt][ \t]*=?)[^ \t;&|()<>"\047\\]*$/) q = "x"
            o = o q
        }
        print o s
    }'
}
texto_solto=0 linha=$cmd
if printf '%s' "$cmd" | grep -qE 'gh(\.exe)?[[:space:]]+pr[[:space:]]+merge'; then
    linha=$(printf '%s\n' "$cmd" | sed -E 's/\\\\n/ /g' | esconde_texto) # junta a linha continuada
    printf '%s' "$linha" | grep -qE '(^|[[:space:]])((--body|--subject)([[:space:]]+|=)|-[dmrs]*[bt][[:space:]]*=?)[^[:space:]]*["'\''`$]' \
        && printf '%s' "$linha" | grep -qE '(^|[[:space:]])(-[dmrs]*R|--repo)' && texto_solto=1
fi

set -f
while IFS= read -r seg; do
    # shellcheck disable=SC2086
    set -- $seg
    gh_repo=""
    while [ $# -gt 0 ] && [[ $1 == *=* && $1 != -* ]]; do
        case "$1" in GH_REPO=*) gh_repo=${1#GH_REPO=} ;; esac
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
done < <(printf '%s\n' "$linha" | sed -E 's/\\n/\n/g; s/(&&|\|\||;|\||\(|\))/\n/g; s/["'"'"']//g')
exit 0
