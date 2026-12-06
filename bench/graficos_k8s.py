"""Gráficos dos experimentos de HPA/VPA (experimentos/resultados/<app>/<politica>/).

Uso: python bench/graficos_k8s.py [--entrada experimentos/resultados] [--saida experimentos/graficos]

Lê, por app e política: k6-agregado-10s.csv (latência/vazão em janelas de 10 s, gerado a partir do
metricas-temporais-k6.csv bruto), metricas-cluster.csv (pods, requests/limits, uso de CPU/memória)
e tabela-consolidada.txt (resumo final de cada execução).
"""
import argparse
from pathlib import Path

import matplotlib
import pandas as pd

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

APPS = ["cpu-bound", "io-bound", "memory-bound"]
POLITICAS = ["baseline", "hpa-conservadora", "hpa-agressiva", "vpa-conservadora", "vpa-agressiva"]
ROTULOS = {"baseline": "Baseline", "hpa-conservadora": "HPA conservadora", "hpa-agressiva": "HPA agressiva",
           "vpa-conservadora": "VPA conservadora", "vpa-agressiva": "VPA agressiva"}
# cinza = sem autoscaling; azuis = HPA; laranjas = VPA (claro = conservadora, escuro = agressiva)
CORES = {"baseline": "#898781", "hpa-conservadora": "#7ab0ec", "hpa-agressiva": "#1d5fb0",
         "vpa-conservadora": "#f2a37a", "vpa-agressiva": "#c24a14"}
ESTILOS = {"baseline": "-", "hpa-conservadora": "-", "hpa-agressiva": "-",
           "vpa-conservadora": "--", "vpa-agressiva": "--"}
TINTA, TINTA_SEC, EIXO, GRADE = "#0b0b0b", "#52514e", "#c3c2b7", "#e1e0d9"

# Perfil de carga do teste-carga.js (minutos desde o início): 0-10 aquecimento, 10-16 pico, 16-22 resfriamento
PICO = (11, 16)

plt.rcParams.update({
    "font.size": 10, "axes.edgecolor": EIXO, "axes.labelcolor": TINTA_SEC, "axes.titlecolor": TINTA,
    "axes.titlesize": 11, "axes.spines.top": False, "axes.spines.right": False, "axes.grid": True,
    "grid.color": GRADE, "grid.linewidth": 0.6, "xtick.color": TINTA_SEC, "ytick.color": TINTA_SEC,
    "legend.frameon": False, "savefig.dpi": 150,
})


def carregar(entrada):
    k6, cluster = {}, {}
    for app in APPS:
        for pol in POLITICAS:
            pasta = entrada / app / pol
            a = pd.read_csv(pasta / "k6-agregado-10s.csv")
            a["min"] = (a["timestamp"] - a["timestamp"].min()) / 60
            a["rps"] = a["reqs"] / 10
            k6[app, pol] = a
            c = pd.read_csv(pasta / "metricas-cluster.csv", parse_dates=["timestamp"])
            c["min"] = (c["timestamp"] - c["timestamp"].min()).dt.total_seconds() / 60
            cluster[app, pol] = c
    return k6, cluster


def carregar_resumo(entrada):
    linhas = [l for l in (entrada / "tabela-consolidada.txt").read_text().splitlines() if "|" in l]
    cab = [x.strip() for x in linhas[0].split("|")]
    dados = [[x.strip() for x in l.split("|")] for l in linhas[1:]]
    df = pd.DataFrame(dados, columns=cab)
    df["APLICACAO"] = df["APLICACAO"].str.strip()
    for col in ["RPS_MED", "ERRO_%", "P95_MS", "PODS", "REST"]:
        df[col] = df[col].str.rstrip("%").astype(float)
    for col in ["REQ_CPU_MAX", "LIM_CPU_MAX"]:
        df[col] = df[col].str.rstrip("m").astype(float)
    for col in ["REQ_MEM_MAX", "LIM_MEM_MAX"]:
        df[col] = df[col].str.rstrip("Mi").astype(float)
    return df


def sombrear_pico(ax):
    ax.axvspan(*PICO, color="#e1e0d9", alpha=0.6, lw=0)


def series_por_app(k6_ou_cluster, coluna, titulo, ylabel, arquivo, saida, ylim0=True, suavizar=0, escala=1):
    """Uma figura com 3 painéis (um por app), uma linha por política."""
    fig, eixos = plt.subplots(1, 3, figsize=(15, 4.2), sharex=True)
    for ax, app in zip(eixos, APPS):
        sombrear_pico(ax)
        for pol in POLITICAS:
            d = k6_ou_cluster[app, pol]
            y = d[coluna] / escala
            if suavizar:
                y = y.rolling(suavizar, min_periods=1, center=True).mean()
            ax.plot(d["min"], y, color=CORES[pol], ls=ESTILOS[pol], lw=1.8, label=ROTULOS[pol])
        ax.set_title(app)
        ax.set_xlabel("tempo (min)")
        if ylim0:
            ax.set_ylim(bottom=0)
    eixos[0].set_ylabel(ylabel)
    eixos[-1].legend(loc="upper right", fontsize=8)
    fig.suptitle(titulo + "  (faixa cinza = pico de carga)", color=TINTA)
    fig.tight_layout()
    fig.savefig(saida / arquivo)
    plt.close(fig)


def barras(resumo, coluna, titulo, ylabel, arquivo, saida, fmt="{:.0f}"):
    fig, eixos = plt.subplots(1, 3, figsize=(15, 4.2))
    for ax, app in zip(eixos, APPS):
        d = resumo[resumo["APLICACAO"] == app].set_index("POLITICA").loc[POLITICAS]
        barras_ = ax.bar(range(len(d)), d[coluna], color=[CORES[p] for p in d.index])
        for b, v in zip(barras_, d[coluna]):
            ax.annotate(fmt.format(v), (b.get_x() + b.get_width() / 2, v), ha="center", va="bottom", fontsize=8,
                        xytext=(0, 2), textcoords="offset points")
        ax.set_xticks(range(len(d)))
        ax.set_xticklabels([ROTULOS[p].replace(" ", "\n") for p in d.index], fontsize=8)
        ax.set_title(app, pad=14)
        ax.grid(axis="x", visible=False)
        ax.set_ylim(0, max(d[coluna].max() * 1.15, 1e-9 if d[coluna].max() else 1))
    eixos[0].set_ylabel(ylabel)
    fig.suptitle(titulo, color=TINTA)
    fig.tight_layout()
    fig.savefig(saida / arquivo)
    plt.close(fig)


def ganho_relativo(resumo, saida):
    """Variação percentual de p95, vazão e réplicas em relação ao baseline de cada app."""
    fig, eixos = plt.subplots(1, 2, figsize=(12, 4.2), sharey=False)
    pols = [p for p in POLITICAS if p != "baseline"]
    largura = 0.2
    for ax, (col, titulo) in zip(eixos, [("P95_MS", "Variação do p95 vs baseline (menor = melhor)"),
                                          ("RPS_MED", "Variação da vazão vs baseline (maior = melhor)")]):
        for i, pol in enumerate(pols):
            vals = []
            for app in APPS:
                d = resumo[resumo["APLICACAO"] == app].set_index("POLITICA")[col]
                vals.append((d[pol] / d["baseline"] - 1) * 100)
            xs = [j + (i - 1.5) * largura for j in range(len(APPS))]
            ax.bar(xs, vals, width=largura, color=CORES[pol], label=ROTULOS[pol])
        ax.axhline(0, color=TINTA_SEC, lw=0.8)
        ax.set_xticks(range(len(APPS)))
        ax.set_xticklabels(APPS)
        ax.set_ylabel("%")
        ax.set_title(titulo)
        ax.grid(axis="x", visible=False)
    eixos[1].legend(fontsize=8, loc="center left", bbox_to_anchor=(1.02, 0.5))
    fig.tight_layout()
    fig.savefig(saida / "variacao_vs_baseline.png")
    plt.close(fig)


def recursos_solicitados(cluster, saida):
    """CPU e memória solicitadas (requests somados dos pods) ao longo do tempo: mostra HPA (mais pods) e VPA (pods maiores)."""
    for coluna, ylabel, arq, esc in [("req_cpu_total_m", "CPU solicitada total (cores)", "cpu_requests.png", 1000),
                                     ("req_mem_total_mi", "memória solicitada total (GiB)", "mem_requests.png", 1024)]:
        series_por_app(cluster, coluna, "Recursos solicitados (requests) ao longo do tempo", ylabel, arq, saida,
                       escala=esc)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--entrada", default="experimentos/resultados", type=Path)
    ap.add_argument("--saida", default="experimentos/graficos", type=Path)
    a = ap.parse_args()
    a.saida.mkdir(parents=True, exist_ok=True)

    k6, cluster = carregar(a.entrada)
    resumo = carregar_resumo(a.entrada)

    # resumo por política (fim do experimento)
    barras(resumo, "P95_MS", "Latência p95 por política", "p95 (ms)", "resumo_latencia_p95.png", a.saida)
    barras(resumo, "RPS_MED", "Vazão média por política", "requisições/s", "resumo_vazao.png", a.saida, fmt="{:.1f}")
    barras(resumo, "PODS", "Máximo de réplicas atingido por política", "pods (máximo)", "resumo_replicas.png", a.saida)
    barras(resumo, "ERRO_%", "Taxa de erro por política", "erros (%)", "resumo_erros.png", a.saida, fmt="{:.2f}")
    ganho_relativo(resumo, a.saida)

    # séries temporais
    series_por_app(k6, "p95_ms", "Latência p95 ao longo do tempo (janelas de 10 s)", "p95 (ms)",
                   "tempo_latencia_p95.png", a.saida, suavizar=3)
    series_por_app(k6, "rps", "Vazão ao longo do tempo (janelas de 10 s)", "requisições/s",
                   "tempo_vazao.png", a.saida, suavizar=3)
    series_por_app(cluster, "pods_ativos", "Réplicas ao longo do tempo", "pods ativos", "tempo_replicas.png", a.saida)
    series_por_app(cluster, "uso_cpu_total_m", "Uso de CPU total ao longo do tempo", "CPU usada (cores)",
                   "tempo_uso_cpu.png", a.saida, escala=1000)
    series_por_app(cluster, "uso_mem_total_mi", "Uso de memória total ao longo do tempo", "memória usada (MiB)",
                   "tempo_uso_memoria.png", a.saida)
    recursos_solicitados(cluster, a.saida)
    print("gráficos em", a.saida)


if __name__ == "__main__":
    main()
