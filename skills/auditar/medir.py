#!/usr/bin/env python3
"""Mede uma auditoria: tempo por etapa, tokens por agente e achados.

Uso: python3 medir.py <D>   (D = <git-common-dir>/auditoria/<sha completo>)
Grava <D>/metricas.json e uma linha por commit em <D>/../metricas.tsv.
Os tokens vêm dos registros de sessão do Claude Code (<config>/projects/**/*.jsonl);
pastas de outras contas entram por MEDIR_CONFIG_DIRS. Agentes de outra família não são medidos.
"""
import json
import os
import re
import sys
from datetime import datetime
from pathlib import Path

CAMPOS = {"entrada": "input_tokens", "cache_escrita": "cache_creation_input_tokens",
          "cache_leitura": "cache_read_input_tokens", "saida": "output_tokens"}


def ler(caminho):
    return caminho.read_text(encoding="utf-8", errors="replace") if caminho.is_file() else ""


def tempos(d):
    marcas = []
    for linha in ler(d / "tempos.tsv").splitlines():
        partes = linha.split("\t")
        if len(partes) == 2 and partes[0].isdigit():
            if partes[1] == "inicio":
                marcas = []  # o mesmo commit auditado de novo: vale a última rodada
            marcas.append((int(partes[0]), partes[1]))
    etapas = {}
    for (t, nome), (prox, _) in zip(marcas, marcas[1:]):
        etapas[nome] = etapas.get(nome, 0) + prox - t
    return (marcas[0][0], marcas[-1][0], etapas) if marcas else (None, None, {})


def blocos(conteudo):
    if isinstance(conteudo, str):
        return [{"type": "text", "text": conteudo}]
    return [b for b in conteudo or [] if isinstance(b, dict)]


def sessao(arquivo, sha):
    """(papel, [(id, epoch, uso)]) da sessão que trabalhou neste commit, ou None."""
    bruto = ler(arquivo)
    if sha not in bruto:
        return None
    usos, chamadas, pedido = [], [], None
    for linha in bruto.splitlines():
        try:
            item = json.loads(linha)
            msg = item.get("message") or {}
            if item.get("type") == "user" and pedido is None:
                pedido = " ".join(b.get("text", "") for b in blocos(msg.get("content")))
            if item.get("type") != "assistant":
                continue
            chamadas += [b for b in blocos(msg.get("content")) if b.get("type") == "tool_use"]
            if msg.get("usage"):
                quando = datetime.fromisoformat(item["timestamp"].replace("Z", "+00:00")).timestamp()
                usos.append((msg.get("id") or item.get("uuid"), quando, msg["usage"]))
        except (ValueError, KeyError, AttributeError):
            continue
    entradas = [json.dumps(c.get("input"), ensure_ascii=False).replace("\\\\", "/") for c in chamadas]
    if any(c.get("name") in ("Bash", "PowerShell") and "tempos.tsv" in e for c, e in zip(chamadas, entradas)):
        return "sessao-principal", usos
    pedido = (pedido or "").replace("\\", "/")
    alvo = [e for e in entradas + [pedido] if f"{sha}/pacote" in e]
    if not alvo:
        return None
    if "Contraprove" in pedido or any(f"{sha}/achados.md" in e for e in entradas):
        return "verificador", usos
    if "foco: segurança" in pedido or any("foco: segurança" in e for e in entradas):
        return "auditor-seguranca", usos
    return "auditor", usos


def tokens(sha, inicio):
    casa = Path.home()
    pastas = [casa / ".claude", *casa.glob(".claude-*")]
    extras = os.environ.get("CLAUDE_CONFIG_DIR", ""), *os.environ.get("MEDIR_CONFIG_DIRS", "").split(os.pathsep)
    pastas += [Path(p) for p in extras if p]
    vistos, arquivos, papeis = set(), set(), {}
    for pasta in pastas:
        for arquivo in (pasta / "projects").glob("**/*.jsonl"):
            real = arquivo.resolve()
            if real in arquivos or arquivo.stat().st_mtime < inicio:
                continue
            arquivos.add(real)
            achada = sessao(arquivo, sha)
            if not achada:
                continue
            papel, usos = achada
            # a mesma mensagem aparece em várias linhas; a última traz o uso final
            novos = {i: uso for i, quando, uso in usos if quando >= inicio and i not in vistos}
            if not novos:
                continue
            vistos.update(novos)
            soma = papeis.setdefault(papel, {"sessoes": 0, **dict.fromkeys(CAMPOS, 0)})
            soma["sessoes"] += 1
            for uso in novos.values():
                for nome, chave in CAMPOS.items():
                    soma[nome] += uso.get(chave) or 0
    return papeis


# formas levantadas em auditorias reais: S-A1, G-A1 (prefixo), Aa6 (fatia), G1 e V1 (grupo)
ID = r"(?:[A-Z]{1,4}-)?(?:A[a-z]?|G|V)\d+"
# onde começa um bloco; "# " solto só em título de relatório, para comentário de código não cortar
CORTE = rf"^(?=## |# +(?:(?:Re)?[Aa]uditoria|Achados|Contraprova)\b|#{{2,6}} +\**{ID}\b)"
# prioridade no `- Prioridade:` da contraprova; a primeira forma na linha é a do próprio achado
FINAL = re.compile(r"^\s*\**(?P<solta>P[0-3])\b|\bmantida\s+\**(?P<mantida>P[0-3])\b|\bfica\s+\**(?P<fica>P[0-3])\b"
                   r"|\brevista\b[^→\n.;]*?(?:→|->|\bpara\b)\s*\**(?P<revista>P[0-3])\b")


def markdown(caminho):
    def citado(m):
        if re.search(rf"^\s*#{{2,6}} +\**{ID}\b", m[2], re.M):
            return m[0]  # relatório inteiro colado dentro de cerca
        return m[1] + re.sub(r"^(?=.)", "> ", m[2], flags=re.M) + m[3]  # código não é título nem campo

    texto = re.sub(r"(?ms)^([ \t]*(?:```|~~~)[^`\n]*\n)(.*?)(^[ \t]*(?:```|~~~)[ \t]*$)", citado, ler(caminho))
    # relatório colado do worker_done vem recuado; "# " recuado só se for título de relatório
    return re.sub(rf"^[ \t]+(?=##|# +(?:(?:Re)?[Aa]uditoria|Achados|Contraprova)\b|- |\**{ID}\b)", "",
                  texto, flags=re.M)


def campos(nome):
    return rf"(?:^(?:- )?|· )\**{nome}(?: proposta)?\**:\**"


def contraprova(d):
    """(ids refutados, {id: (forma, prioridade)}, texto)."""
    texto, refutados, finais = markdown(d / "verificacao.md"), set(), {}

    def anota(ident, valor):
        final = FINAL.search(valor)
        if final:
            finais[ident] = (final.lastgroup, final[final.lastgroup])

    for bloco in re.split(CORTE, texto, flags=re.M):
        cab = re.match(rf"#{{2,6}} +\**({ID})\b", bloco)
        if not cab:
            continue
        if re.search(campos("Resultado") + r"\s*\**REFUTADO", bloco, re.M):
            refutados.add(cab[1])
        valor = re.search(campos("Prioridade") + r"(.*)", bloco, re.M)
        if valor:
            anota(cab[1], valor[1])
    # contraprova resumida: "A1 REFUTADO …", "- A2: CONFIRMADO, revista P1 → P2 …"
    for m in re.finditer(rf"^(?:- )?\**({ID})\b\**\s*[:—-]?\s*\**(REFUTADO|CONFIRMADO|INCONCLUSIVO)\b(.*)",
                         texto, re.M):
        if m[2] == "REFUTADO":
            refutados.add(m[1])
        else:
            anota(m[1], re.sub(r"^(?: EM PARTE)?\W*", "", m[3]))
    return refutados, finais, texto


def achados(d):
    """(achados lidos na branch, avisos do que há nos arquivos e não entrou na conta)."""
    refutados, finais, contra = contraprova(d)
    # exceção do dono, inconclusivo descartado e fundido: os ids ficam numa linha própria do veredito
    linha = re.search(r"^Fora da conta:(.*)$", ler(d / "veredito.md"), re.M)
    fora = set(re.findall(rf"(?:^|,)\s*\**({ID})\b", linha[1])) if linha else set()

    texto = markdown(d / "achados.md")
    lista, ids, nao_lidos, derrubados = [], [], [], []
    for bloco in re.split(CORTE, texto, flags=re.M):
        # bloco da contraprova concatenado não é achado
        if re.search(r"^(?:- )?\**Resultado\**:\**\s*\**(CONFIRMADO|REFUTADO|INCONCLUSIVO)", bloco, re.M):
            continue
        vezes = {n: len(re.findall(campos(n), bloco, re.M)) for n in ("Escopo", "Dimensão", "Prioridade")}
        cab = re.match(rf"#{{2,6}} +\**({ID})\b(.*)", bloco)
        if not cab:
            if any(vezes.values()) and not re.match(r"#+ +\**(Pré-existente|Achados anteriores)", bloco):
                nao_lidos.append(bloco.strip().splitlines()[0])
            continue
        ids.append(cab[1])
        if vezes["Escopo"] > 1 or vezes["Dimensão"] > 1:
            nao_lidos.append(f"dentro de {cab[1]}")
        if cab[1] in refutados or cab[1] in fora:
            derrubados.append(cab[1])
            continue
        if re.search(campos("Escopo") + r"\s*\**pré-existente", bloco, re.M):
            continue
        # nas auditorias reais os campos também vêm na mesma linha, com "·", ou a prioridade só no título
        campo = lambda nome: (re.search(campos(nome) + r" ([^\n—·]+)", bloco, re.M) or [None, "?"])[1].strip()
        prio = re.search(r"\bP[0-3]\b", campo("Prioridade")) or re.search(r"\bP[0-3]\b", cab[2])
        prio = prio[0] if prio else "?"
        forma, revista = finais.get(cab[1], (None, None))
        if forma and (forma != "mantida" or prio == "?"):  # "mantida" não muda o que o auditor deu
            prio = revista
        lista.append({"prioridade": prio, "dimensao": campo("Dimensão"), "criterio": campo("Critério")})
    # achado em linha solta ("A2 (P2, …)" ou "A2 P1 …"), sem bloco próprio
    nao_lidos += [m[0] for m in re.finditer(rf"^\**({ID})\**\s*(?:\(\s*P[0-3]|P[0-3]\b).*", texto, re.M)
                  if m[1] not in ids]

    avisos = []
    if nao_lidos:
        avisos.append(f"bloco de achado não lido ({len(nao_lidos)}, ex.: {nao_lidos[0][:60]!r}); "
                      "a contagem não vale.")
    elif texto.strip() and not ids and not re.search(r"^(Nenhum achado|Resumo: (0|[Nn]enhum) achados?)", texto, re.M):
        avisos.append("nenhum achado foi lido de achados.md (fora do formato `## A<k>`); a contagem não vale.")
    placar = [int(n) for n in re.findall(r"Placar:[^\n]*?\b(\d+) refutados?\b", contra)]
    if placar and sum(placar) != len(refutados):
        avisos.append(f"a contraprova declara {sum(placar)} refutado(s) e {len(refutados)} foram lidos.")
    declarou = [int(n) for n in re.findall(r"Placar:[^\n]*?\b(\d+) (?:com prioridade revista|prioridades? revistas?)",
                                           contra)]
    aplicadas = sum(forma == "revista" for ident, (forma, _) in finais.items() if ident in ids)
    if declarou and sum(declarou) != aplicadas:
        avisos.append(f"a contraprova declara {sum(declarou)} prioridade(s) revista(s) e {aplicadas} "
                      "foram aplicadas; a contagem por prioridade não vale.")
    if fora - set(ids):
        avisos.append(f"a linha Fora da conta cita {', '.join(sorted(fora - set(ids)))}, que não está em achados.md.")
    mudados = refutados | fora | {ident for ident, (forma, _) in finais.items() if forma != "mantida"}
    if any(ids.count(i) > 1 for i in mudados):
        avisos.append("id repetido em achados.md: refutação, revisão ou exclusão pegou mais de um achado.")
    if any(a["prioridade"] == "?" for a in lista):
        avisos.append("há achado sem prioridade lida; a contagem por prioridade não vale.")
    return lista, avisos


def main(d):
    sha, veredito = d.name, ler(d / "veredito.md")
    inicio, fim, etapas = tempos(d)
    lidos, avisos = achados(d)
    pega = lambda padrao: (re.search(padrao, veredito, re.M) or [None, "?"])[1].strip()
    dados = {
        "sha": sha,
        "branch": pega(r"^Branch: (.+?) ·"),
        "veredito": pega(r"^VEREDITO: (\w+)"),
        "nivel": pega(r"^Nível: (alto risco|normal)"),  # "normal": vereditos anteriores à 1.8.0
        "fatias": len(list(d.glob("pacote-*.md"))) or 1,
        "segundos_total": fim - inicio if inicio else None,
        "segundos_por_etapa": etapas,
        "achados": lidos,
        "tokens": tokens(sha, inicio) if inicio else {},
    }
    historico = d.parent / "metricas.tsv"
    colunas = ["sha", "branch", "rodada", "veredito", "nivel", "fatias", "minutos", "P0", "P1", "P2", "P3",
               "tokens_novos", "tokens_cache_lidos"]
    linhas = [l.split("\t") for l in ler(historico).splitlines()[1:]]
    linhas = [l for l in linhas if l[0] != sha]
    dados["rodada"] = 1 + sum(l[1] == dados["branch"] for l in linhas)
    soma = lambda *c: sum(p[n] for p in dados["tokens"].values() for n in c)
    medido = bool(dados["tokens"])
    linhas.append([str(x) for x in (
        sha, dados["branch"], dados["rodada"], dados["veredito"], dados["nivel"], dados["fatias"],
        round(dados["segundos_total"] / 60, 1) if inicio else "?",
        *(sum(a["prioridade"] == p for a in dados["achados"]) for p in ("P0", "P1", "P2", "P3")),
        soma("entrada", "cache_escrita", "saida") if medido else "?",
        soma("cache_leitura") if medido else "?")])
    historico.write_text("".join("\t".join(l) + "\n" for l in [colunas] + linhas), encoding="utf-8")
    (d / "metricas.json").write_text(json.dumps(dados, ensure_ascii=False, indent=2), encoding="utf-8")

    print(f"Rodada {dados['rodada']} · {dados['nivel']} · {dados['fatias']} fatia(s) · {dados['veredito']}")
    for nome, seg in etapas.items():
        print(f"  {nome}: {seg / 60:.1f} min")
    if not inicio:
        print("AVISO: tempo não medido (sem marcas em tempos.tsv).")
    for papel, p in dados["tokens"].items():
        print(f"  {papel} ({p['sessoes']}): {p['entrada'] + p['cache_escrita'] + p['saida']} tokens novos, "
              f"{p['cache_leitura']} lidos do cache")
    # sem pacote não houve auditor (a validação falhou)
    auditores = {"auditor", "auditor-seguranca"} if any(d.glob("pacote*.md")) else set()
    faltam = ({"sessao-principal"} | auditores) - set(dados["tokens"])
    if faltam:
        print(f"AVISO: tokens não medidos para: {', '.join(sorted(faltam))}.")
    if dados["veredito"] == "?":
        print("AVISO: veredito não lido (veredito.md ausente ou sem a linha `VEREDITO:`).")
    conta = re.search(r"^Na branch: (\d+) confirmados?(?: abertos| em aberto)?(?: \((P[0-3] \d+(?: · P[0-3] \d+)*)\))?",
                      veredito, re.M)
    if conta:
        por = {p: sum(a["prioridade"] == p for a in lidos) for p in ("P0", "P1", "P2", "P3")}
        dito = dict.fromkeys(por, 0) | {p: int(n) for p, n in re.findall(r"(P[0-3]) (\d+)", conta[2] or "")}
        if len(lidos) != int(conta[1]) or (conta[2] and dito != por):
            texto = lambda c: " · ".join(f"{p} {n}" for p, n in c.items() if n)
            avisos.append(f"o veredito declara {conta[1]} confirmados ({texto(dito) if conta[2] else 'sem prioridades'}) "
                          f"e foram contados {len(lidos)} ({texto(por)}).")
    for aviso in avisos:
        print(f"AVISO: {aviso}")

if __name__ == "__main__":
    if len(sys.argv) != 2 or not Path(sys.argv[1]).is_dir():
        sys.exit(__doc__)
    sys.stdout.reconfigure(encoding="utf-8")
    main(Path(sys.argv[1]).resolve())
