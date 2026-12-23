#!/bin/bash
# Prova o gatilho do auditor de segurança (etapa 4), com as regex lidas do próprio SKILL.md.
# Uso: bash tests/gatilho.sh
raiz=$(cd "$(dirname "$0")/.." && pwd)
skill=$raiz/skills/auditar/SKILL.md
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
ci=$(sed -n "s/.*grep -Ei '\([^']*\)'.*/\1/p" "$skill")
cs=$(sed -n "s/.*grep -E '\(Api|[^']*\)'.*/\1/p" "$skill")
conteudo=$(sed -n 's/.*com `<regex>` = `\([^`]*\)`.*/\1/p' "$skill")
[ -n "$ci" ] && [ -n "$cs" ] && [ -n "$conteudo" ] || { echo "FALHA regex não encontrada no SKILL.md"; exit 1; }
falhas=0
git init -q "$tmp"
g() { git -C "$tmp" -c user.name=t -c user.email=t@t "$@"; }

confere() { # esperado(sim|nao) rótulo
    if [ "$r" = "$1" ]; then echo "ok   $1 $2"; else echo "FALHA esperado $1: $2"; falhas=$((falhas + 1)); fi
}
linha() { # esperado linha: a linha removida e a linha adicionada, num arquivo de caminho neutro
    local sentido
    for sentido in removida adicionada; do
        printf 'a\n' > "$tmp/x.txt"; [ $sentido = removida ] && printf '%s\n' "$2" >> "$tmp/x.txt"
        g add -A; g commit -qm antes --allow-empty
        printf 'a\n' > "$tmp/x.txt"; [ $sentido = adicionada ] && printf '%s\n' "$2" >> "$tmp/x.txt"
        g add -A; g commit -qm depois
        r=nao; [ -n "$(g diff --no-renames HEAD~1..HEAD -G "$conteudo" --name-only)" ] && r=sim
        confere "$1" "$sentido: $2"
    done
}
caminho() { # esperado caminho
    r=nao; { printf '%s' "$2" | grep -qEi "$ci" || printf '%s' "$2" | grep -qE "$cs"; } && r=sim
    confere "$1" "caminho: $2"
}

# atribuição em massa e escopo global
linha sim 'protected $guarded = [];'
linha sim 'Model::unguard();'
linha sim '$user->forceFill($request->all());'
linha sim 'User::forceCreate($dados);'
linha sim 'Pedido::query()->withoutGlobalScope(Tenant::class)->get();'
linha sim 'Pedido::withoutGlobalScopes()->get();'
# middleware e auth
linha sim "Route::get('/x', X::class)->middleware('auth');"
linha sim "->middleware(EnsureIsAdmin::class)"
linha sim "Route::middleware(['web'])->group(function () {"
linha sim '$middleware->append(Registra::class);'
linha sim '->authMiddleware(['
linha sim "    'auth',"
linha sim "    'auth:sanctum',"
linha sim '    Authenticate::class,'
linha sim 'if (! auth()->check()) {'
linha sim '$id = Auth::id();'
linha sim "->can('update', 'post')"
linha sim "    'can:update,post',"
linha sim "@can('delete', \$post)"
linha sim '@login_required'
linha sim 'permission_classes = [IsAuthenticated]'
linha sim 'router.get("/x", requireAuth, handler)'
# já cobertos antes
linha sim "Gate::authorize('x');"
linha sim 'DB::raw($x)'
linha sim '->withoutMiddleware(Csrf::class)'
# não dispara
linha nao '$post->author_id = 1;'
linha nao 'return $total * 2;'
linha nao 'protected $table = "pedidos";'
linha nao 'scan: true,'
linha nao '$autor = $livro->authors;'

caminho sim bootstrap/app.php
caminho sim app/Http/Kernel.php
caminho sim app/Http/Middleware/X.php
caminho sim app/Policies/PostPolicy.php
caminho nao app/Services/Total.php
caminho nao app/Support/capitulo.php

[ $falhas = 0 ] && echo "tudo ok" || { echo "$falhas falha(s)"; exit 1; }
