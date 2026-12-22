#!/usr/bin/env bash
set -euo pipefail

# Kustomize AWS Overlay 동적 생성 스크립트
# 사용법: ./scripts/render-overlay.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [ -f ~/petclinic.env ]; then
    # shellcheck disable=SC1090
    source ~/petclinic.env
fi

# DB_MODE 기본값 및 유효성 검증 (StatefulSet 전환 실험 지원)
DB_MODE="${DB_MODE:-rds}"
if [[ "${DB_MODE}" != "rds" && "${DB_MODE}" != "statefulset" ]]; then
    echo "오류: DB_MODE 는 'rds' 또는 'statefulset' 이어야 합니다. (현재: ${DB_MODE})" >&2
    exit 1
fi

# 필수 환경변수 검증
: "${REGISTRY:?오류: REGISTRY 환경변수가 설정되지 않았습니다.}"
: "${WEB_TAG:?오류: WEB_TAG 환경변수가 설정되지 않았습니다.}"
: "${WAS_TAG:?오류: WAS_TAG 환경변수가 설정되지 않았습니다.}"
: "${WEB_EXPOSE:?오류: WEB_EXPOSE 환경변수가 설정되지 않았습니다.}"

if [[ "${DB_MODE}" == "rds" ]]; then
    : "${RDS_ENDPOINT:?오류: DB_MODE=rds 인 경우 RDS_ENDPOINT 환경변수가 설정되어야 합니다.}"
fi

if [[ "${WEB_EXPOSE}" != "lb" && "${WEB_EXPOSE}" != "ingress" && "${WEB_EXPOSE}" != "gateway" ]]; then
    echo "오류: WEB_EXPOSE 는 'lb', 'ingress', 'gateway' 중 하나여야 합니다. (현재: ${WEB_EXPOSE})" >&2
    exit 1
fi

OVERLAY_DIR="${PROJECT_ROOT}/k8s/overlays/aws"
mkdir -p "${OVERLAY_DIR}"

COMPONENTS_YAML=""
if [[ "${WEB_EXPOSE}" == "lb" ]]; then
    COMPONENTS_YAML="  - ../../components/expose-lb"
elif [[ "${WEB_EXPOSE}" == "ingress" ]]; then
    COMPONENTS_YAML="  - ../../components/expose-ingress"
elif [[ "${WEB_EXPOSE}" == "gateway" ]]; then
    COMPONENTS_YAML="  - ../../components/expose-gateway"
fi

if [[ "${DB_MODE}" == "statefulset" ]]; then
    if [ -n "${COMPONENTS_YAML}" ]; then
        COMPONENTS_YAML="${COMPONENTS_YAML}
  - ../../components/db-statefulset"
    else
        COMPONENTS_YAML="  - ../../components/db-statefulset"
    fi
fi

PATCHES_BLOCK=""
if [[ "${DB_MODE}" == "rds" ]]; then
    PATCHES_BLOCK="
patches:
  - target:
      group: \"\"
      version: v1
      kind: Service
      name: mysql
    patch: |-
      - op: replace
        path: /spec/externalName
        value: ${RDS_ENDPOINT}"
fi

cat <<EOF > "${OVERLAY_DIR}/kustomization.yaml"
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

resources:
  - ../../base

components:
${COMPONENTS_YAML}

images:
  - name: petclinic-was
    newName: ${REGISTRY}/petclinic-was
    newTag: ${WAS_TAG}
  - name: petclinic-web
    newName: ${REGISTRY}/petclinic-web
    newTag: ${WEB_TAG}${PATCHES_BLOCK}
EOF

echo "k8s/overlays/aws/kustomization.yaml 생성이 완료되었습니다."
echo "=== Kustomize 렌더링 검증 ==="
if command -v kubectl >/dev/null 2>&1; then
    RENDERED=$(kubectl kustomize "${OVERLAY_DIR}")
    echo "렌더링 성공! 핵심 매핑 요약:"
    echo "${RENDERED}" | grep -E 'image:|externalName:' | sed 's/^/  /'
else
    echo "(참고: 현재 환경에 kubectl 이 없어 렌더링 검증 출력을 건너뜁니다.)"
fi
