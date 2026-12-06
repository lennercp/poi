#!/usr/bin/env bash
# 1. Defina as URLs de cada aplicacao e o limite de primos
export PRIME_LIMIT=100000
URL_CPU="http://150.165.85.77:8106"
URL_MEM="http://150.165.85.77:8306"
URL_IO="http://150.165.85.77:8206"

POLITICAS="baseline hpa-conservadora hpa-agressiva vpa-conservadora vpa-agressiva"

# 2. Executa as 15 rodadas sequencialmente (3 apps x 5 cenarios)
for SPEC in \
  "cpu-bound:deployment:${URL_CPU}" \
  "memory-bound:deployment:${URL_MEM}" \
  "io-bound:statefulset:${URL_IO}"
do
  IFS=':' read -r APP KIND URL <<< "$SPEC"
  # Reconstroi a URL caso contenha ':' (ex: http://ip:porta)
  URL="${SPEC#*:*:}"

  for POL in $POLITICAS; do
    echo "=================================================================="
    echo "INICIANDO: App=$APP | Tipo=$KIND | Politica=$POL | $(date)"
    echo "=================================================================="
    ./executar-experimento.sh "$APP" "$KIND" "$URL" "$POL"
  done
done

# 3. Gera a tabela consolidada ao final de todas as execucoes
./gerar-relatorio-tabela.sh | tee resultados/tabela-consolidada.txt
