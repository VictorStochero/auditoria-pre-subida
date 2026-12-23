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


def achados(d):
    refutados = {m.group(1) for m in re.finditer(
        r"^## (A\d+)\b(?:(?!^## ).)*?Resultado:\s*REFUTADO", ler(d / "verificacao.md"), re.M | re.S)}
    lista = []
    for bloco in re.split(r"^(?=## )", ler(d / "achados.md"), flags=re.M):
        cab = re.match(r"## (A\d+)\b(.*)", bloco)
        # bloco da contraprova concatenado não é achado
        if (not cab or cab.group(1) in refutados or "Escopo: pré-existente" in bloco
                or re.search(r"^- Resultado: (CONFIRMADO|REFUTADO|INCONCLUSIVO)", bloco, re.M)):
            continue
        # nas auditorias reais os campos também vêm na mesma linha, com "·", ou a prioridade só no título
        campo = lambda nome: (re.search(rf"(?:^- |· ){nome}(?: proposta)?: ([^\n—·]+)", bloco, re.M)
                              or [None, "?"])[1].strip()
        prio = re.search(r"\bP[0-3]\b", campo("Prioridade")) or re.search(r"\bP[0-3]\b", cab.group(2))
        lista.append({"prioridade": prio[0] if prio else "?", "dimensao": campo("Dimensão"),
                      "criterio": campo("Critério")})
    return lista


def main(d):
    sha, veredito = d.name, ler(d / "veredito.md")
    inicio, fim, etapas = tempos(d)
    pega = lambda padrao: (re.search(padrao, veredito, re.M) or [None, "?"])[1].strip()
    dados = {
        "sha": sha,
        "branch": pega(r"^Branch: (.+?) ·"),
        "veredito": pega(r"^VEREDITO: (\w+)"),
        "nivel": pega(r"^Nível: (alto risco|normal)"),  # "normal": vereditos anteriores à 1.8.0
        "fatias": len(list(d.glob("pacote-*.md"))) or 1,
        "segundos_total": fim - inicio if inicio else None,
        "segundos_por_etapa": etapas,
        "achados": achados(d),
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
    texto = ler(d / "achados.md")
    if texto.strip() and not re.search(r"^(## A\d+\b|Nenhum achado|Resumo: (0|[Nn]enhum) achados?)", texto, re.M):
        print("AVISO: nenhum achado foi lido de achados.md (fora do formato `## A<k>`); a contagem não vale.")
    if any(a["prioridade"] == "?" for a in dados["achados"]):
        print("AVISO: há achado sem prioridade lida; a contagem por prioridade não vale.")


if __name__ == "__main__":
    if len(sys.argv) != 2 or not Path(sys.argv[1]).is_dir():
        sys.exit(__doc__)
    sys.stdout.reconfigure(encoding="utf-8")
    main(Path(sys.argv[1]).resolve())
