#!/usr/bin/env bash
set -euo pipefail

# Uso:
# ./executar-experimento.sh <app> <kind> <endpoint> <politica> [pod_selector]
# Exemplos:
# ./executar-experimento.sh cpu-bound deployment "/compute" hpa-conservadora
# ./executar-experimento.sh io-bound statefulset "/io" vpa-agressiva

APP_NAME="${1:?Ex: cpu-bound | memory-bound | io-bound}"
KIND="${2:?Ex: deployment | statefulset}"
ENDPOINT="${3:-/}"
POLITICA="${4:?Ex: baseline | hpa-conservadora | hpa-agressiva | vpa-conservadora | vpa-agressiva}"
POD_SELECTOR="${5:-app.kubernetes.io/name=${APP_NAME}}"
NAMESPACE="default"

APP_MANIFEST="../k8s/${APP_NAME}.yaml"
OUT_DIR="resultados/${APP_NAME}/${POLITICA}"
mkdir -p "$OUT_DIR"

echo "=== [1/5] Removendo politicas anteriores e restaurando '$APP_NAME' ==="
kubectl delete hpa "$APP_NAME" -n "$NAMESPACE" --ignore-not-found
kubectl delete vpa "$APP_NAME" -n "$NAMESPACE" --ignore-not-found

if [[ -f "$APP_MANIFEST" ]]; then
  kubectl apply -f "$APP_MANIFEST" -n "$NAMESPACE"
else
  # Fallback caso o caminho do manifesto base seja diferente: restaura replicas originais
  if [[ "$APP_NAME" == "io-bound" ]]; then
    kubectl scale "$KIND" "$APP_NAME" -n "$NAMESPACE" --replicas=1
  else
    kubectl scale "$KIND" "$APP_NAME" -n "$NAMESPACE" --replicas=2
  fi
fi

# Forca recriacao limpa dos pods para zerar estado de memoria/JVM e recursos alterados pelo VPA
kubectl scale "$KIND/$APP_NAME" -n "$NAMESPACE" --replicas=0 && sleep 5 && kubectl apply -f "$APP_MANIFEST" -n "$NAMESPACE"
kubectl rollout status "$KIND/$APP_NAME" -n "$NAMESPACE" --timeout=300s
sleep 15

echo "=== [2/5] Aplicando politica: $POLITICA ==="
if [[ "$POLITICA" != "baseline" ]]; then
  TIPO="${POLITICA%%-*}"     # hpa ou vpa
  PERFIL="${POLITICA#*-}"    # conservadora ou agressiva
  MANIFEST_POL="../k8s/${TIPO}/${APP_NAME}-${PERFIL}.yaml"

  if [[ ! -f "$MANIFEST_POL" ]]; then
    echo "ERRO: Manifesto nao encontrado em $MANIFEST_POL"
    exit 1
  fi
  kubectl apply -f "$MANIFEST_POL" -n "$NAMESPACE"
fi

# Salva snapshot inicial dos pods (requests, limits e quantidade)
kubectl get pods -n "$NAMESPACE" -l "$POD_SELECTOR" \
  -o jsonpath='{range .items[*]}{.metadata.name}{" -> "}{.spec.containers[0].resources}{"\n"}{end}' \
  > "$OUT_DIR/recursos-inicial.txt"

echo "=== [3/5] Iniciando coleta de telemetria (15s) ==="
./coletar-metricas.sh "$NAMESPACE" "$APP_NAME" "$POD_SELECTOR" "$OUT_DIR" &
COLLECTOR_PID=$!
trap "kill $COLLECTOR_PID 2>/dev/null || true" EXIT

echo "=== [4/5] Executando carga k6 ($APP_NAME | $POLITICA) ==="
TARGET_URL=$(minikube service "$APP_NAME" -n "$NAMESPACE" --url | head -n 1)
echo "Alvo: ${TARGET_URL}${ENDPOINT}"

WORKLOAD="$APP_NAME" \
TARGET_URL="$TARGET_URL" \
ENDPOINT="$ENDPOINT" \
OUT_DIR="$OUT_DIR" \
k6 run --out "csv=${OUT_DIR}/metricas-temporais-k6.csv" teste-carga.js

echo "=== [5/5] Encerrando coleta e registrando estado final ==="
kill $COLLECTOR_PID 2>/dev/null || true
trap - EXIT

kubectl get pods -n "$NAMESPACE" -l "$POD_SELECTOR" \
  -o jsonpath='{range .items[*]}{.metadata.name}{" -> "}{.spec.containers[0].resources}{"\n"}{end}' \
  > "$OUT_DIR/recursos-final.txt"

echo "Concluido! Arquivos em: $OUT_DIR"
