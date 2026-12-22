#!/usr/bin/env bash
set -euo pipefail

# Parameter Store 비밀번호 기반 쿠버네티스 Secret 생성/갱신 스크립트
# 서버 측 적용(kubectl apply --server-side)을 사용하여 last-applied-configuration 에 비밀번호가 평문으로 남지 않게 합니다.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ -f ~/petclinic.env ]; then
    # shellcheck disable=SC1090
    source ~/petclinic.env
fi

# 1. 네임스페이스 존재 여부 사전 점검
if ! kubectl get namespace petclinic >/dev/null 2>&1; then
    echo "오류: 'petclinic' 네임스페이스가 존재하지 않습니다." >&2
    echo "먼저 다음 명령을 실행하여 네임스페이스를 생성하십시오:" >&2
    echo "  kubectl apply -f k8s/base/namespace.yaml" >&2
    exit 1
fi

echo "=== 1. Parameter Store 에서 앱 비밀번호 조회 ==="
DB_PASS="$("${SCRIPT_DIR}/secret-param.sh" get /petclinic/db/app-password)"

if [ -z "${DB_PASS}" ]; then
    echo "오류: Parameter Store 에서 비밀번호를 가져오지 못했습니다." >&2
    exit 1
fi

echo "=== 2. Secret (was-db-secret) 서버 측 적용(Server-side Apply) ==="
# ps 명령줄 노출 방지: 표준 입력 here-doc 사용
# 어노테이션 평문 노출 방지: --server-side --force-conflicts
cat <<EOF | kubectl apply --server-side --force-conflicts -f -
apiVersion: v1
kind: Secret
metadata:
  name: was-db-secret
  namespace: petclinic
type: Opaque
stringData:
  DB_USERNAME: petclinic
  DB_PASSWORD: "${DB_PASS}"
EOF

unset DB_PASS

echo "=== 3. was-db-secret last-applied-configuration 평문 미노출 검증 ==="
ANNOTATIONS=$(kubectl get secret was-db-secret -n petclinic -o jsonpath='{.metadata.annotations}' 2>/dev/null || true)
if echo "${ANNOTATIONS}" | grep -q "last-applied-configuration"; then
    echo "경고: Secret 에 last-applied-configuration 어노테이션이 발견되었습니다! (클라이언트 측 apply 의심)" >&2
    exit 1
else
    echo "확인 완료: last-applied-configuration 어노테이션 없음"
fi

echo "Secret was-db-secret 이 성공적으로 생성/갱신되었습니다."

# StatefulSet 전환 실험 지원 (DB_MODE=statefulset)
DB_MODE="${DB_MODE:-rds}"
if [[ "${DB_MODE}" == "statefulset" ]]; then
    echo "=== 4. Parameter Store 에서 StatefulSet 루트 비밀번호 확보 및 조회 ==="
    "${SCRIPT_DIR}/secret-param.sh" ensure /petclinic/db/statefulset-root-password
    ROOT_PASS="$("${SCRIPT_DIR}/secret-param.sh" get /petclinic/db/statefulset-root-password)"

    if [ -z "${ROOT_PASS}" ]; then
        echo "오류: Parameter Store 에서 StatefulSet 루트 비밀번호를 가져오지 못했습니다." >&2
        exit 1
    fi

    echo "=== 5. Secret (mysql-root-secret) 서버 측 적용(Server-side Apply) ==="
    cat <<EOF | kubectl apply --server-side --force-conflicts -f -
apiVersion: v1
kind: Secret
metadata:
  name: mysql-root-secret
  namespace: petclinic
type: Opaque
stringData:
  MYSQL_ROOT_PASSWORD: "${ROOT_PASS}"
EOF

    unset ROOT_PASS

    echo "=== 6. mysql-root-secret last-applied-configuration 평문 미노출 검증 ==="
    ROOT_ANNOTATIONS=$(kubectl get secret mysql-root-secret -n petclinic -o jsonpath='{.metadata.annotations}' 2>/dev/null || true)
    if echo "${ROOT_ANNOTATIONS}" | grep -q "last-applied-configuration"; then
        echo "경고: Secret mysql-root-secret 에 last-applied-configuration 어노테이션이 발견되었습니다! (클라이언트 측 apply 의심)" >&2
        exit 1
    else
        echo "확인 완료: last-applied-configuration 어노테이션 없음"
    fi

    echo "Secret mysql-root-secret 이 성공적으로 생성/갱신되었습니다."
fi
