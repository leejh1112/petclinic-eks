#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# 경고: HPA 부하 테스트와 노드 drain 시연을 동시에 수행하지 마십시오.
# - t3.medium 노드 1대의 할당 가능 메모리는 약 3.3GiB이며, HPA 최대치(WAS 4개)의
#   메모리 요청 합계만 3GiB입니다. drain으로 노드가 1대만 남으면 시스템 파드까지
#   수용할 수 없습니다. PDB는 Ready 파드 수만 보므로 drain은 끝까지 진행되지만,
#   축출된 WAS의 대체 파드가 Pending으로 남아 처리 용량이 줄어듭니다.
# - WAS의 메모리 limit(1Gi)이 request(768Mi)보다 커서, 부하로 실제 사용량이 늘면
#   노드 메모리 부족에 따른 파드 축출이나 OOMKilled가 발생할 수 있습니다.
# - drain 전에 `./scripts/load-test.sh stop` 후 `kubectl get hpa was -n petclinic`의
#   REPLICAS가 2로 돌아왔는지 확인하십시오.
# =============================================================================

ACTION="${1:-}"

case "${ACTION}" in
    start)
        NUM_PODS="${2:-3}"
        echo "=== 부하 테스트 파드 ${NUM_PODS}개 생성을 시작합니다 ==="
        for i in $(seq 1 "${NUM_PODS}"); do
            echo "부하 파드 load-${i} 생성 중..."
            cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: Pod
metadata:
  name: load-${i}
  namespace: petclinic
  labels:
    app: load-test
spec:
  restartPolicy: Never
  containers:
    - name: loader
      image: busybox:1.37.0
      command: ["sh", "-c", "while true; do wget -q -O - http://was:8080/vets >/dev/null; done"]
      resources:
        requests:
          cpu: 50m
          memory: 16Mi
EOF
        done
        echo "부하 파드가 성공적으로 생성되었습니다. HPA 반응을 모니터링하려면 다음을 실행하십시오:"
        echo "  $0 watch"
        ;;

    stop)
        echo "=== 모든 부하 테스트 파드(app=load-test)를 삭제합니다 ==="
        kubectl delete pod -n petclinic -l app=load-test --now 2>/dev/null || true
        echo "부하 파드 삭제 요청 완료."
        ;;

    watch)
        echo "=== WAS HPA 오토스케일링 실시간 모니터링 (종료: Ctrl+C) ==="
        kubectl get hpa was -n petclinic -w
        ;;

    *)
        echo "사용법: $0 <start [파드수(기본 3)] | stop | watch>" >&2
        echo "  start [N] : petclinic 네임스페이스에 N개의 부하 생성 파드 기동" >&2
        echo "  stop      : 생성된 모든 부하 파드 즉시 종료" >&2
        echo "  watch     : HPA CPU 사용률 및 파드 수 실시간 추적" >&2
        exit 1
        ;;
esac
