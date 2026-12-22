#!/usr/bin/env bash
set -euo pipefail

# 배포나 노드 작업 중 서비스 응답 코드를 기록하는 스크립트
# 사용법: ./scripts/http-watch.sh [URL] [간격초(기본: 0.2)]

if [ -f ~/petclinic.env ]; then
    # shellcheck disable=SC1090
    source ~/petclinic.env
fi

TARGET_URL="${1:-}"
INTERVAL="${2:-0.2}"

# URL 미입력 시 현재 노출 방식(WEB_EXPOSE)에 따라 자동 탐색
if [ -z "${TARGET_URL}" ]; then
    EXPOSE_MODE="${WEB_EXPOSE:-lb}"
    echo "URL이 지정되지 않아 ${EXPOSE_MODE} 모드에 따른 엔드포인트를 자동 탐색합니다..."
    
    if [[ "${EXPOSE_MODE}" == "ingress" ]]; then
        HOST=$(kubectl get ingress web -n petclinic -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
        if [ -z "${HOST}" ]; then
            HOST=$(kubectl get ingress web -n petclinic -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
        fi
    elif [[ "${EXPOSE_MODE}" == "gateway" ]]; then
        HOST=$(kubectl get gateway web -n petclinic -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || true)
        if [ -z "${HOST}" ]; then
            echo "오류: Gateway가 아직 Programmed 상태가 아닙니다." >&2
            exit 1
        fi
    else
        HOST=$(kubectl get service web -n petclinic -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
        if [ -z "${HOST}" ]; then
            HOST=$(kubectl get service web -n petclinic -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
        fi
    fi

    if [ -z "${HOST}" ]; then
        echo "오류: 활성화된 로드밸런서/인그레스 호스트 주소를 찾을 수 없습니다." >&2
        echo "직접 URL을 인자로 전달하십시오. (예: $0 http://<로드밸런서-주소>/)" >&2
        exit 1
    fi

    TARGET_URL="http://${HOST}/"
fi

if [[ "${TARGET_URL}" != http* ]]; then
    TARGET_URL="http://${TARGET_URL}"
fi

echo "====================================================================="
echo "PetClinic HTTP 가용성 모니터링을 시작합니다."
echo "대상 URL: ${TARGET_URL}"
echo "요청 간격: ${INTERVAL} 초 (종료하려면 Ctrl+C)"
echo "====================================================================="

TOTAL_COUNT=0
NON_200_COUNT=0
FIRST_ERROR_TIME=""
LAST_ERROR_TIME=""
declare -A CODE_COUNTS

print_summary() {
    echo ""
    echo "====================================================================="
    echo "HTTP 가용성 모니터링 요약 보고서"
    echo "====================================================================="
    echo "총 요청 수: ${TOTAL_COUNT} 회"
    
    if [ "${TOTAL_COUNT}" -gt 0 ]; then
        echo "응답 코드별 건수:"
        for code in "${!CODE_COUNTS[@]}"; do
            echo "  - HTTP ${code}: ${CODE_COUNTS[$code]} 건"
        done
        
        ERROR_RATE=$(awk "BEGIN {printf \"%.2f\", (${NON_200_COUNT} / ${TOTAL_COUNT}) * 100}")
        echo "비정상(200 외) 오류 비율: ${ERROR_RATE}% (${NON_200_COUNT}/${TOTAL_COUNT})"
        
        if [ -n "${FIRST_ERROR_TIME}" ]; then
            echo "최초 오류 발생 시각: ${FIRST_ERROR_TIME}"
            echo "최종 오류 발생 시각: ${LAST_ERROR_TIME}"
        else
            echo "확인한 모든 요청이 HTTP 200을 반환했습니다."
        fi
    fi
    echo "====================================================================="
    exit 0
}

trap print_summary SIGINT SIGTERM

while true; do
    TIMESTAMP=$(date "+%Y-%m-%d %H:%M:%S")
    TOTAL_COUNT=$((TOTAL_COUNT + 1))
    
    # curl 수행 (연결 타임아웃 3초, 전체 타임아웃 5초)
    HTTP_OUTPUT=$(curl -s -o /dev/null -w "%{http_code} %{time_total}" \
        --connect-timeout 3 --max-time 5 "${TARGET_URL}" 2>/dev/null || echo "000 0.000")
    
    STATUS_CODE=$(echo "${HTTP_OUTPUT}" | awk '{print $1}')
    RESP_TIME=$(echo "${HTTP_OUTPUT}" | awk '{print $2}')
    
    CODE_COUNTS["${STATUS_CODE}"]=$((${CODE_COUNTS["${STATUS_CODE}"]:-0} + 1))
    
    if [ "${STATUS_CODE}" != "200" ]; then
        NON_200_COUNT=$((NON_200_COUNT + 1))
        if [ -z "${FIRST_ERROR_TIME}" ]; then
            FIRST_ERROR_TIME="${TIMESTAMP}"
        fi
        LAST_ERROR_TIME="${TIMESTAMP}"
        echo "[${TIMESTAMP}] HTTP ${STATUS_CODE} (응답시간: ${RESP_TIME}s) [WARN/FAIL]"
    else
        echo "[${TIMESTAMP}] HTTP ${STATUS_CODE} (응답시간: ${RESP_TIME}s)"
    fi
    
    sleep "${INTERVAL}"
done
