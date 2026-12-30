#!/bin/bash
# PreToolUse (Bash|PowerShell|Monitor): abrir PR, mesclar PR e push numa branch base só com auditoria APROVADA do commit que sobe.
# Copiado para <git-common-dir>/auditoria/pre-push, é também o gancho que o git roda no envio.
# Só age em repositório com o arquivo .auditoria-pre-subida na raiz ou numa base de qualquer remoto.
# push de pessoa no terminal não pode depender de mais nada daqui
[ "${0##*/}" != pre-push ] || [ -n "$CLAUDE_CODE_CHILD_SESSION" ] || exit 0
set -f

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
    local b; for b in $(bases "$2"); do [ "$1" = "$b" ] && return 0; done; return 1
}
gancho() { # remoto; entrada: <ref local> <sha local> <ref remota> <sha remoto>
    local l sha ref antigo b campos=' ([0-9a-f]{40,64}) ([^ ]+) ([0-9a-f]{40,64})$'
    git rev-parse --show-toplevel >/dev/null || bloqueia "o pre-push não conseguiu ler o repositório."
    ativo . || exit 0
    while IFS= read -r l || [ -n "$l" ]; do
        [ -n "$l" ] || continue # as linhas coladas mandam uma em branco quando não há ref
        # a origem vem como foi digitada e pode ter espaço: os campos contam da direita
        [[ $l =~ $campos ]] || bloqueia "o pre-push não entendeu a entrada do git."
        sha=${BASH_REMATCH[1]} ref=${BASH_REMATCH[2]} antigo=${BASH_REMATCH[3]}
        b=${ref#refs/heads/}
        [ "$b" != "$ref" ] && eh_base "$b" . || continue
        [[ ! $sha =~ ^0+$ ]] || continue # apagar não envia commit
        git cat-file -e "$antigo^{commit}" 2>/dev/null || antigo=refs/remotes/$1/$b
        aprovado_ou_merge . "$sha" "$antigo" || bloqueia "push em '$b' com ${sha:0:9} sem auditoria aprovada."
    done
    exit 0
}
[ "${0##*/}" != pre-push ] || gancho "$@"

# o que se cola num pre-push alheio; a entrada é devolvida a quem também a lê (git-lfs)
linhas='if [ -n "${CLAUDE_CODE_CHILD_SESSION:-}" ] && { [ -f .auditoria-pre-subida ] || [ -f "$(git rev-parse --git-common-dir)/auditoria/pre-push" ]; }; then
    refs=$(cat)
    printf "%s\n" "$refs" | bash "$(git rev-parse --git-common-dir)/auditoria/pre-push" "$@" || exit 1
    exec <<EOF
$refs
EOF
fi'
grava() { # arquivo; troca de uma vez: há agentes em paralelo no mesmo repositório
    local t
    mkdir -p "${1%/*}" && t=$(mktemp "$1.XXXXXX") || return 1
    cat >"$t" && chmod 755 "$t" && mv -f "$t" "$1" || { rm -f "$t"; return 1; }
} 2>/dev/null
# devolve 1, com o motivo em $erro, se o push deste repositório não passaria pela trava
instala() { # dir
    local raiz comum hooks h usado
    ativo "$1" || return 0
    raiz=$(git -C "$1" rev-parse --show-toplevel) && comum=$(git -C "$raiz" rev-parse --path-format=absolute --git-common-dir) &&
        hooks=$(git -C "$raiz" rev-parse --path-format=absolute --git-path hooks) || { erro="não achei o repositório de $1."; return 1; }
    erro="não consegui gravar o pre-push da trava em $comum/auditoria e em $hooks."
    cmp -s "$0" "$comum/auditoria/pre-push" || grava "$comum/auditoria/pre-push" <"$0" || return 1
    h=$hooks/pre-push usado=$hooks/pre-push
    # core.hooksPath é de quem o configurou: ali nada é criado
    if [ ! -e "$h" ] && [ ! -L "$h" ] && ! git -C "$raiz" config core.hooksPath >/dev/null; then
        printf '%s\n' '#!/bin/sh' '# atalho da auditoria-pre-subida: só age no Claude Code' '[ -n "$CLAUDE_CODE_CHILD_SESSION" ] || exit 0' \
            'exec bash "$(git rev-parse --git-common-dir)/auditoria/pre-push" "$@"' | grava "$h" || return 1
    fi
    # husky: o _/pre-push gerado só chama o ../pre-push do projeto; sem instalar as dependências, o _ nem existe
    [[ $hooks != */_ ]] || { [ ! -f "$hooks/h" ] && [ -e "$h" ]; } || usado=${hooks%/_}/pre-push
    if grep -v '^[[:space:]]*#' "$usado" 2>/dev/null | grep -q 'auditoria/pre-push'; then
        [ ! -x "$h" ] || return 0
        [ "$usado" = "$h" ] || [ -e "$h" ] || { erro="o husky não está ativo neste repositório: instale as dependências ou rode o script prepare do projeto."; return 1; }
    fi
    erro="o pre-push do git neste repositório não chama a trava da auditoria. Acrescente em $usado, logo depois da primeira linha (#!), e deixe o arquivo executável:
$linhas"
    return 1
}
caminho() { # base destino → $alvo
    case "$2" in /*|[A-Za-z]:*) alvo=$2 ;; \~*) alvo=$HOME${2#\~} ;; *) alvo=$1/$2 ;; esac
}

SECONDS=0
in=$(cat)
cmd=$(printf '%s' "$in" | grep -oE '"command"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"' | head -1 \
    | sed -E 's/^"command"[[:space:]]*:[[:space:]]*"//; s/"$//; s/\\"/"/g; s/\\\\/\\/g')
[ -n "$cmd" ] || exit 0
# \n, \r e \t do JSON colariam uma letra antes do gh no começo da linha
menciona() { printf '%s' "$cmd" | sed -E 's/\\[nrt]/ /g' | grep -qE "(^|[^[:alnum:]_-])($1)([^[:alnum:]_-]|\$)"; }
envia=0; menciona 'git(\.exe)?([[:space:]].*)?[[:space:]]push' && envia=1
[ $envia = 1 ] || menciona 'gh(\.exe)?[[:space:]]+pr[[:space:]]+(create|new|merge)' || exit 0
wd=$(printf '%s' "$in" | grep -oE '"cwd"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"' | head -1 \
    | sed -E 's/^"cwd"[[:space:]]*:[[:space:]]*"//; s/"$//; s/\\\\/\//g')
[ -n "$wd" ] || wd=$PWD
[ $envia = 0 ] || instala "$wd"

# o que vem depois do trecho atual; ${norm#*"$seg"} leva dezenas de segundos em comando longo, e o hook morto não bloqueia
depois() { printf '\n'; printf '%s\n' "$norm" | tail -n +$((trecho + 1)); } # sem here-string: com o disco cheio ela falha e libera

confere_pr_create() { # dir args...
    local dir=$1 a head="" prox=0 sha; shift
    for a in "$@"; do
        [ $prox = 1 ] && { head=$a; prox=0; continue; }
        case "$a" in -H|--head) prox=1 ;; --head=*) head=${a#--head=} ;; esac
    done
    # dono:branch é a branch; head que não se resolve ($( ), $VAR, texto do --body) confere o HEAD
    sha=$(git -C "$dir" rev-parse -q --verify "${head##*:}^{commit}" 2>/dev/null) ||
        sha=$(git -C "$dir" rev-parse -q --verify "HEAD^{commit}" 2>/dev/null) || return 0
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
    # o gh pr view daqui leria o PR da branch de antes da troca
    [ $trocou = 0 ] || [ -n "$alvo" ] || bloqueia "gh pr merge depois de trocar de branch no mesmo comando: ponha o número do PR logo depois de 'merge'."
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

# o $( ) num git vai para o fim da linha, entre parênteses: o comando de dentro e o --no-verify de depois seguem vistos
norm=$(printf '%s\n' "$cmd" | sed -E 's/\\r\\n/\\n/g; s/(\\n)(\\t)+/\1/g; s/\\n/\n/g' \
    | sed -E -e ':j' -e '/git[[:space:]][^;&|]*push[^;&|]*[[:space:]]\\$/{N; s/\\\n//; bj' -e '}' \
        -e ':s' -e 's/((^|[^[:alnum:]_.-])git[[:space:]][^;&|()]*)\$\(([^()]*)\)(.*)$/\1$X\4\n(\3)/' -e 'ts')
# "#12" sem aspas depois de espaço é comentário do shell: vira ##12 para a regra de comentário pegar.
# O valor de VAR="a b" vai para o fim da linha como (x …), que não é posição de comando (com $( ) dentro fica, porque roda);
# ( e ) ficam sozinhos para o cd valer só lá dentro.
valor='"([^"$`]|\$[^("`])*[[:space:]]([^"$`]|\$[^("`])*"|'"'[^']*[[:space:]][^']*'"
norm=$(printf '%s\n' "$norm" | sed -E -e ':v' -e "s/(^|[[:space:];&|(])([A-Za-z_][A-Za-z0-9_]*=)($valor)([[:space:]])(.*)\$/\\1\\2x \\6\\7\\n(x \\3)/" -e 'tv' \
    | sed -E 's/\}[[:space:]]*(else|elseif|catch|finally)([[:space:]{(]|$)/\n\1\2/g; s/(&&|\|\||;|\|)/\n/g; s/([()])/\n\1\n/g; s/(^|[^<>&])&([^>&]|$)/\1\n\2/g; s/([[:space:]])#([0-9])/\1##\2/g; s/["'"'"']//g')
laco='(^|[[:space:]])(for|while|until)([[:space:]]|$)' # "do" é palavra do português: só introduz comando onde há laço
com_valor='^(-[[:alnum:]]*[ugkshpCDUTnPILdaeo]|--(user|group|signal|kill-after|unset|chdir|max-args|replace|adjustment))$'
tem_laco=0; [[ $norm =~ $laco ]] && tem_laco=1 # uma vez: por linha, um heredoc longo passa do limite do hook
trecho=0 trocou=0 pilha=()
while IFS= read -r seg; do
    trecho=$((trecho + 1))
    case $seg in
        '(') pilha+=("$wd"); continue ;;
        ')') n=${#pilha[@]}; [ "$n" = 0 ] || { wd=${pilha[n-1]}; unset "pilha[n-1]"; }; continue ;;
    esac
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
                   then|else|elif|if|while|until|try|catch|finally|'!'|'{'|'}') ;;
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
            [ -n "${1:-}" ] || continue
            caminho "$wd" "$1"
            [ -d "$alvo" ] || continue # $VAR, $( ) ou pasta que ainda não existe: vale a anterior
            [ $envia = 0 ] || instala "$alvo"
            [ $lancado = 1 ] || wd=$alvo # o cd de um bash -c ou sudo morre com o processo
            ;;
        git)
            while [ $# -gt 0 ]; do
                case "$1" in
                    -C) caminho "$dir" "${2:-.}"
                        [ ! -d "$alvo" ] || { dir=$alvo; [ $envia = 0 ] || instala "$dir"; }
                        shift; shift ;;
                    -c) shift; shift ;;
                    -*) shift ;;
                    *) break ;;
                esac
            done
            case "${1:-}" in checkout|switch) trocou=1 ;; esac
            [ "${1:-}" = push ] && ativo "$dir" || continue
            # Claude Code antigo não põe a marca: o pre-push sairia sem conferir
            [ -n "$CLAUDE_CODE_CHILD_SESSION" ] || { echo "Subida bloqueada: atualize o Claude Code (2.1.172 ou mais novo): sem isso o pre-push não reconhece o agente." >&2; exit 2; }
            instala "$dir" || { echo "Subida bloqueada: $erro" >&2; exit 2; }
            for a in "$@"; do # o git aceita a opção abreviada
                [[ $a != --no-v* || --no-verify != "$a"* ]] || bloqueia "push com --no-verify pula o pre-push que confere a auditoria; suba sem essa opção."
            done
            ;;
        gh)
            [ "${1:-}" != pr ] || [ "${2:-}" != checkout ] || trocou=1
            [ "${1:-}" = pr ] && ativo "$dir" || continue
            case "${2:-}" in
                create|new) shift 2; confere_pr_create "$dir" "$@" ;;
                merge) shift 2; confere_pr_merge "$dir" "$@" ;;
            esac
            ;;
    esac
done < <(printf '%s\n' "$norm")
exit 0
