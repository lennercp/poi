#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${1:-default}"
APP_NAME="${2:?Informe o nome da aplicacao (ex: cpu-bound)}"
POD_SELECTOR="${3:?Informe o selector dos pods (ex: app.kubernetes.io/name=cpu-bound)}"
OUT_DIR="${4:?Informe o diretorio de saida}"

mkdir -p "$OUT_DIR"
OUT_CSV="$OUT_DIR/metricas-cluster.csv"
OUT_EVENTS="$OUT_DIR/eventos-k8s.log"

echo "timestamp,pods_ativos,pods_ready,restarts_total,req_cpu_total_m,lim_cpu_total_m,req_mem_total_mi,lim_mem_total_mi,uso_cpu_total_m,uso_mem_total_mi,hpa_curr,hpa_desired,hpa_cpu_pct,vpa_target_cpu,vpa_target_mem,vpa_upper_cpu,vpa_upper_mem" > "$OUT_CSV"

kubectl get events -n "$NAMESPACE" -w \
  -o custom-columns=TIME:.lastTimestamp,TYPE:.type,REASON:.reason,OBJECT:.involvedObject.name,MESSAGE:.message \
  > "$OUT_EVENTS" &
EVENT_PID=$!
trap "kill $EVENT_PID 2>/dev/null || true" EXIT

to_millicores() {
  local val="${1:-0}"
  if [[ "$val" == *m ]]; then echo "${val%m}"
  elif [[ "$val" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then awk "BEGIN {printf \"%.0f\", $val * 1000}"
  else echo "0"; fi
}

to_mib() {
  local val="${1:-0}"
  if [[ "$val" == *Ki ]]; then awk "BEGIN {printf \"%.1f\", ${val%Ki} / 1024}"
  elif [[ "$val" == *Mi ]]; then echo "${val%Mi}"
  elif [[ "$val" == *Gi ]]; then awk "BEGIN {printf \"%.1f\", ${val%Gi} * 1024}"
  elif [[ "$val" =~ ^[0-9]+$ ]]; then awk "BEGIN {printf \"%.1f\", $val / 1048576}"
  else echo "0"; fi
}

while true; do
  TS=$(date +"%Y-%m-%dT%H:%M:%S")

  PODS_JSON=$(kubectl get pods -n "$NAMESPACE" -l "$POD_SELECTOR" -o json)
  PODS_ATIVOS=$(echo "$PODS_JSON" | jq '[.items[] | select(.metadata.deletionTimestamp == null)] | length')
  PODS_READY=$(echo "$PODS_JSON" | jq '[.items[] | select(.metadata.deletionTimestamp == null) | select(.status.conditions[]? | select(.type=="Ready" and .status=="True"))] | length')
  RESTARTS_TOTAL=$(echo "$PODS_JSON" | jq '[.items[].status.containerStatuses[]?.restartCount // 0] | add // 0')

  REQ_CPU_SUM=0
  LIM_CPU_SUM=0
  REQ_MEM_SUM=0
  LIM_MEM_SUM=0

  while IFS=',' read -r rc lc rm lm; do
    [[ -z "$rc" ]] && continue
    REQ_CPU_SUM=$(awk "BEGIN {print $REQ_CPU_SUM + $(to_millicores "$rc")}")
    LIM_CPU_SUM=$(awk "BEGIN {print $LIM_CPU_SUM + $(to_millicores "$lc")}")
    REQ_MEM_SUM=$(awk "BEGIN {print $REQ_MEM_SUM + $(to_mib "$rm")}")
    LIM_MEM_SUM=$(awk "BEGIN {print $LIM_MEM_SUM + $(to_mib "$lm")}")
  done < <(echo "$PODS_JSON" | jq -r '.items[] | select(.metadata.deletionTimestamp == null) | "\(.spec.containers[0].resources.requests.cpu // "0"),\(.spec.containers[0].resources.limits.cpu // "0"),\(.spec.containers[0].resources.requests.memory // "0"),\(.spec.containers[0].resources.limits.memory // "0")"')

  USO_CPU_SUM=0
  USO_MEM_SUM=0
  while read -r _ cpu_str mem_str; do
    [[ -z "${cpu_str:-}" ]] && continue
    USO_CPU_SUM=$(awk "BEGIN {print $USO_CPU_SUM + $(to_millicores "$cpu_str")}")
    USO_MEM_SUM=$(awk "BEGIN {print $USO_MEM_SUM + $(to_mib "$mem_str")}")
  done < <(kubectl top pods -n "$NAMESPACE" -l "$POD_SELECTOR" --no-headers 2>/dev/null || true)

  HPA_JSON=$(kubectl get hpa "$APP_NAME" -n "$NAMESPACE" -o json 2>/dev/null || echo "{}")
  HPA_CURR=$(echo "$HPA_JSON" | jq -r '.status.currentReplicas // 0')
  HPA_DESIRED=$(echo "$HPA_JSON" | jq -r '.status.desiredReplicas // 0')
  HPA_CPU_PCT=$(echo "$HPA_JSON" | jq -r '[.status.currentMetrics[]? | select(.resource.name=="cpu") | .resource.current.averageUtilization][0] // 0')

  VPA_JSON=$(kubectl get vpa "$APP_NAME" -n "$NAMESPACE" -o json 2>/dev/null || echo "{}")
  VPA_T_CPU=$(echo "$VPA_JSON" | jq -r '.status.recommendation.containerRecommendations[0].target.cpu // "0"')
  VPA_T_MEM=$(echo "$VPA_JSON" | jq -r '.status.recommendation.containerRecommendations[0].target.memory // "0"')
  VPA_U_CPU=$(echo "$VPA_JSON" | jq -r '.status.recommendation.containerRecommendations[0].upperBound.cpu // "0"')
  VPA_U_MEM=$(echo "$VPA_JSON" | jq -r '.status.recommendation.containerRecommendations[0].upperBound.memory // "0"')

  echo "$TS,$PODS_ATIVOS,$PODS_READY,$RESTARTS_TOTAL,$REQ_CPU_SUM,$LIM_CPU_SUM,$REQ_MEM_SUM,$LIM_MEM_SUM,$USO_CPU_SUM,$USO_MEM_SUM,$HPA_CURR,$HPA_DESIRED,$HPA_CPU_PCT,$VPA_T_CPU,$VPA_T_MEM,$VPA_U_CPU,$VPA_U_MEM" >> "$OUT_CSV"
  sleep 15
done
