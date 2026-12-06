#!/usr/bin/env bash
set -u

eval "$(grep -E '^(export )?(PRIME_LIMIT|URL_CPU|URL_MEM)=' roda-tudo.sh)"
export PRIME_LIMIT

echo "=== [1/6] Completando cpu-bound (vpa-agressiva) ==="
./executar-experimento.sh cpu-bound deployment "$URL_CPU" vpa-agressiva

for POL in baseline hpa-conservadora hpa-agressiva vpa-conservadora vpa-agressiva; do
  echo "=================================================================="
  echo "INICIANDO: App=memory-bound | Tipo=deployment | Politica=$POL | $(date)"
  echo "=================================================================="
  ./executar-experimento.sh memory-bound deployment "$URL_MEM" "$POL"
done

./gerar-relatorio-tabela.sh | tee resultados/tabela-consolidada.txt
