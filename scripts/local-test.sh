#!/usr/bin/env bash
set -euo pipefail

# 관리 서버 로컬 3-Tier 컨테이너 통합 검증 스크립트
# 사용법:
#   ./scripts/local-test.sh up       (3개 컨테이너 기동 및 헬스체크)
#   ./scripts/local-test.sh failover (WAS 장애 시 50x 장애 페이지 검증)
#   ./scripts/local-test.sh down     (로컬 검증 컨테이너 및 네트워크 정리)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NET_NAME="petclinic-net"
MYSQL_CONT="mysql"
WAS_CONT="was"
WEB_CONT="web"

case "${1:-}" in
    up)
        echo "=== 1. Parameter Store 앱 비밀번호 확인 및 생성 ==="
        "${SCRIPT_DIR}/secret-param.sh" ensure /petclinic/db/app-password
        APP_PASSWORD=$("${SCRIPT_DIR}/secret-param.sh" get /petclinic/db/app-password)
        ROOT_PASSWORD=$(openssl rand -hex 16)

        echo "=== 2. 브리지 네트워크 생성 (${NET_NAME}) ==="
        if ! docker network inspect "${NET_NAME}" >/dev/null 2>&1; then
            docker network create "${NET_NAME}" >/dev/null
        fi

        echo "=== 3. MySQL 8.4 컨테이너 기동 ==="
        docker rm -f "${MYSQL_CONT}" 2>/dev/null || true
        MYSQL_PWD_VAR="${APP_PASSWORD}" MYSQL_ROOT_PWD_VAR="${ROOT_PASSWORD}" \
        docker run -d --name "${MYSQL_CONT}" --network "${NET_NAME}" \
            -e MYSQL_ROOT_PASSWORD="${ROOT_PASSWORD}" \
            -e MYSQL_DATABASE=petclinic \
            -e MYSQL_USER=petclinic \
            -e MYSQL_PASSWORD="${APP_PASSWORD}" \
            mysql:8.4.4 >/dev/null

        echo "MySQL 준비 대기 중..."
        until docker logs "${MYSQL_CONT}" 2>&1 | grep -q "ready for connections.*port: 3306" && \
              docker exec "${MYSQL_CONT}" mysqladmin ping -h 127.0.0.1 -P 3306 -u petclinic -p"${APP_PASSWORD}" --silent >/dev/null 2>&1; do
            sleep 2
        done
        echo "MySQL 컨테이너 준비 완료."

        echo "=== 4. WAS 컨테이너 기동 (petclinic-was:v1) ==="
        docker rm -f "${WAS_CONT}" 2>/dev/null || true
        CATALINA_OPTS="-Djdbc.url=jdbc:mysql://${MYSQL_CONT}:3306/petclinic?useUnicode=true -Djdbc.username=petclinic -Djdbc.password=${APP_PASSWORD} -XX:MaxRAMPercentage=70"
        docker run -d --name "${WAS_CONT}" --network "${NET_NAME}" \
            -e CATALINA_OPTS="${CATALINA_OPTS}" \
            petclinic-was:v1 >/dev/null

        echo "=== 5. WEB 컨테이너 기동 (petclinic-web:v1) ==="
        docker rm -f "${WEB_CONT}" 2>/dev/null || true
        docker run -d --name "${WEB_CONT}" --network "${NET_NAME}" \
            -p 8080:80 \
            petclinic-web:v1 >/dev/null

        echo "=== 6. 서비스 정상 기동 헬스체크 (최대 180초) ==="
        START_TIME=$(date +%s)
        TIMEOUT=180
        SUCCESS=0

        while [ $(($(date +%s) - START_TIME)) -lt ${TIMEOUT} ]; do
            HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:8080/ || true)
            if [ "${HTTP_CODE}" = "200" ]; then
                SUCCESS=1
                break
            fi
            sleep 3
        done

        ELAPSED=$(($(date +%s) - START_TIME))
        if [ ${SUCCESS} -eq 1 ]; then
            echo "웹 애플리케이션 기동 성공! (소요 시간: ${ELAPSED}초)"
        else
            echo "오류: ${TIMEOUT}초 내에 200 OK 응답을 받지 못했습니다. (현재 응답: ${HTTP_CODE})" >&2
            docker logs "${WAS_CONT}" | tail -n 30
            exit 1
        fi

        echo "=== 7. 수의사(Vets) 데이터베이스 연동 확인 ==="
        VETS_OUTPUT=$(curl -s http://localhost:8080/vets || true)
        if echo "${VETS_OUTPUT}" | grep -q "James Carter"; then
            echo "DB 연동 정상 확인: 'James Carter' 데이터 조회 성공!"
        else
            echo "오류: /vets 에서 'James Carter' 데이터를 찾을 수 없습니다." >&2
            exit 1
        fi
        echo "로컬 3-Tier 컨테이너 통합 검증 성공!"
        ;;

    failover)
        echo "=== WAS 장애 시나리오 시뮬레이션 ==="
        echo "WAS 컨테이너를 중지합니다..."
        docker stop "${WAS_CONT}" >/dev/null

        echo "Nginx 502/503 점검 페이지 노출 여부 확인 중..."
        HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:8080/ || true)
        PAGE_CONTENT=$(curl -s http://localhost:8080/ || true)

        if [ "${HTTP_CODE}" = "502" ] && echo "${PAGE_CONTENT}" | grep -q "점검"; then
            echo "정상 확인: HTTP 502 상태 코드와 한국어 점검 페이지 노출 확인 완료."
        else
            echo "경고: 기대했던 502 점검 페이지가 아닙니다. (HTTP 코드: ${HTTP_CODE})"
        fi

        echo "WAS 컨테이너를 다시 시작합니다..."
        docker start "${WAS_CONT}" >/dev/null
        echo "복구 완료."
        ;;

    down)
        echo "로컬 검증 컨테이너 및 네트워크를 정리합니다..."
        docker rm -f "${WEB_CONT}" "${WAS_CONT}" "${MYSQL_CONT}" 2>/dev/null || true
        docker network rm "${NET_NAME}" 2>/dev/null || true
        echo "정리 완료."
        ;;

    *)
        echo "사용법: $0 <up|failover|down>" >&2
        exit 1
        ;;
esac
