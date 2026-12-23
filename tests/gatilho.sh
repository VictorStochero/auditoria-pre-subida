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

# atribuição em massa: propriedades, atributos, métodos da guarda, contorno e entrada sem filtro
linha sim 'protected $guarded = [];'
linha sim "protected \$fillable = ['nome', 'is_admin'];"
linha sim '#[Guarded([])]'
linha sim '#[Unguarded]'
linha sim "#[Table('x'), Unguarded]"
linha sim "#[Fillable(['nome'])]"
linha sim 'use Illuminate\Database\Eloquent\Attributes\Unguarded;'
linha sim '$this->guard([]);'
linha sim '$this->mergeGuarded([]);'
linha sim "\$this->fillable(['is_admin']);"
linha sim "\$this->mergeFillable(['is_admin']);"
linha sim 'Model::unguard();'
linha sim 'Model::unguarded(fn () => User::create($d));'
linha sim 'Model::reguard();'
linha sim '$user->forceFill($dados);'
linha sim 'User::forceCreate($dados);'
linha sim '$post->comments()->forceCreateMany($dados);'
linha sim 'User::forceCreateQuietly($dados);'
linha sim 'User::fillAndInsert($linhas);'
linha sim '$user->update($request->all());'
linha sim '$user->fill(request()->all());'
linha sim '$user->update($request->input());'
linha sim '$user->update($request->post());'
linha sim "\$user->update(\$request->except('role'));"
linha sim "fields = '__all__'"
linha sim '$user->update($request->collect()->all());'
linha sim '$user->update($request->toArray());'
linha sim '$user->update($request->query());'
linha sim '$user->update($request->json()->all());'
linha sim 'User::create(Request::all());'
linha sim '#[FailOnUnknownFields]'
linha sim 'DB::select($sql);'
linha sim 'DB::statement($sql);'
linha sim 'DB::unprepared($sql);'
linha sim "DB::update('update pedidos set pago = 1');"
linha sim "DB::delete('delete from pedidos');"
linha sim "DB::insert('insert into pedidos values (1)');"
linha sim "#[Auth('admin')] User \$user"
linha sim '@guest'
linha sim 'if (! $user->tokenCan("x")) {'
linha sim 'if (! $request->hasValidSignature()) {'
linha nao 'DB::transaction(function () {'
# escopo global: registro, remoção, escopo próprio e consulta que o contorna
linha sim '#[ScopedBy([EscopoDaEmpresa::class])]'
linha sim "static::addGlobalScope('pedido', fn (\$q) => \$q);"
linha sim 'static::addGlobalScopes([Tenant::class]);'
linha sim 'Model::setAllGlobalScopes([]);'
linha sim 'Pedido::query()->withoutGlobalScope(Tenant::class)->get();'
linha sim 'Pedido::withoutGlobalScopes()->get();'
linha sim 'Pedido::withoutGlobalScopesExcept([Tenant::class])->get();'
linha sim 'class EscopoDaEmpresa implements Scope'
linha sim '$pedido->newQueryWithoutScopes()->get();'
linha sim "\$pedido->newQueryWithoutScope('empresa')->get();"
linha sim '$pedido->newModelQuery()->get();'
linha sim 'Pedido::query()->getQuery()->get();'
linha sim "DB::table('pedidos')->get();"
linha sim 'Pedido::withTrashed()->get();'
linha sim 'Pedido::onlyTrashed()->get();'
linha sim 'use SoftDeletes;'
# middleware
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
linha sim '->withoutMiddleware(Csrf::class)'
linha sim "Route::resource('x', X::class)->withoutMiddlewareFor('show', Csrf::class);"
linha sim "Route::resource('x', X::class)->middlewareFor('show', 'verified');"
linha sim "\$this->middleware('verified');"
linha sim "#[Middleware('auth')]"
linha sim "#[WithoutMiddleware('verified')]"
linha sim "\$middleware->alias(['x' => X::class]);"
linha sim "\$middleware->removeFromGroup('web', X::class);"
linha sim "\$router->aliasMiddleware('x', X::class);"
linha sim '->persistentMiddleware(['
linha sim '->tenantMiddleware(['
# autorização: atributo, gate, policy, blade, papéis, guardas e helpers
linha sim "#[Authorize('update', 'post')]"
linha sim "Gate::authorize('x');"
linha sim "\$this->authorize('update', \$post);"
linha sim "\$this->authorizeResource(Post::class, 'post');"
linha sim 'public function authorize(): bool'
linha sim '$this->autorizar($obra);'
linha sim 'if ($user->cannot("update", $post)) {'
linha sim 'if ($user->canAny(["update"], $post)) {'
linha sim "@cannot('update', \$post)"
linha sim "@canany(['update'], \$post)"
linha sim "@elsecan('delete', \$post)"
linha sim 'public static function canAccess(): bool'
linha sim 'public static function canViewAny(): bool'
linha sim 'return $gate->allows("x") && ! $gate->denies("y");'
linha sim 'abort_unless($user->ativo, 403);'
linha sim 'abort_if(! $dono, 404);'
linha sim 'abort(403);'
linha sim "if (! \$user->hasRole('admin')) {"
linha sim "\$user->hasAnyPermission(['x'])"
linha sim 'return $user->isSuperAdmin();'
linha sim 'if (! $user->podeEditar($obra)) {'
linha sim 'CargoAccess::podeVerPrivado($user)'
linha sim 'Post::class => PostPolicy::class,'
linha sim '#[UsePolicy(PostPolicy::class)]'
# outros do gatilho
linha sim 'DB::raw($x)'
# não dispara
linha nao '$post->author_id = 1;'
linha nao 'return $total * 2;'
linha nao 'protected $table = "pedidos";'
linha nao 'scan: true,'
linha nao 'scanFile($x);'
linha nao '$canvas->draw();'
linha nao '$podium = 1;'
linha nao '$autor = $livro->authors;'
linha nao '$dados = $request->validated();'
linha nao '$nome = $request->input("nome");'
linha nao 'return $itens->all();'

caminho sim bootstrap/app.php
caminho sim app/Http/Kernel.php
caminho sim app/Http/Middleware/X.php
caminho sim app/Policies/PostPolicy.php
# item de array em várias linhas não tem palavra-chave: quem pega é o caminho
caminho sim app/Models/Pedido.php
caminho sim app/Models/Scopes/EscopoDaEmpresa.php
caminho sim loja/models.py
caminho sim app/Scopes/Tenant.php
caminho nao app/Services/Total.php
caminho nao app/Support/capitulo.php
caminho nao app/Enums/EscopoReforma.php
caminho nao app/Services/Telescope.php

[ $falhas = 0 ] && echo "tudo ok" || { echo "$falhas falha(s)"; exit 1; }
