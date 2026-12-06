#!/usr/bin/env bash
set -euo pipefail

printf "%-13s | %-16s | %7s | %7s | %8s | %8s | %5s | %4s | %11s | %11s | %11s | %11s\n" \
  "APLICACAO" "POLITICA" "RPS_MED" "ERRO_%" "P95_MS" "P99_MS" "PODS" "REST" "REQ_CPU_MAX" "LIM_CPU_MAX" "REQ_MEM_MAX" "LIM_MEM_MAX"
printf "%s\n" "--------------------------------------------------------------------------------------------------------------------------------------------------------"

for app in cpu-bound memory-bound io-bound; do
  for pol in baseline hpa-conservadora hpa-agressiva vpa-conservadora vpa-agressiva; do
    dir="resultados/${app}/${pol}"
    k6_json="${dir}/resumo-k6.json"
    k8s_csv="${dir}/metricas-cluster.csv"
    [[ -f "$k6_json" && -f "$k8s_csv" ]] || continue

    rps=$(jq -r '.metrics.http_reqs.values.rate // 0' "$k6_json")
    err=$(jq -r '(.metrics.http_req_failed.values.rate // 0) * 100' "$k6_json")
    p95=$(jq -r '.metrics.http_req_duration.values["p(95)"] // 0' "$k6_json")
    p99=$(jq -r '.metrics.http_req_duration.values["p(99)"] // 0' "$k6_json")

    stats=$(awk -F',' 'NR>1 {
      if ($2 > mp)  mp  = $2;
      if ($4 > mr)  mr  = $4;
      if ($5 > rcm) rcm = $5;
      if ($6 > lcm) lcm = $6;
      if ($7 > rmm) rmm = $7;
      if ($8 > lmm) lmm = $8;
    } END {
      printf "%d %d %.0fm %.0fm %.0fMi %.0fMi", mp, mr, rcm, lcm, rmm, lmm
    }' "$k8s_csv")

    read -r max_pods restarts req_cpu lim_cpu req_mem lim_mem <<< "$stats"

    printf "%-13s | %-16s | %7.1f | %6.2f%% | %8.1f | %8.1f | %5d | %4d | %11s | %11s | %11s | %11s\n" \
      "$app" "$pol" "$rps" "$err" "$p95" "$p99" "$max_pods" "$restarts" "$req_cpu" "$lim_cpu" "$req_mem" "$lim_mem"
  done
done

