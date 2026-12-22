#!/usr/bin/env bash
set -euo pipefail

# ECR 이미지 푸시 스크립트
# 사용법: ./scripts/ecr-push.sh <web|was> <v1|v2|...>

if [ -f ~/petclinic.env ]; then
    # shellcheck disable=SC1090
    source ~/petclinic.env
fi

if [ $# -lt 2 ]; then
    echo "사용법: $0 <web|was> <버전(예: v1)>" >&2
    exit 1
fi

COMPONENT="$1"
TAG="$2"

if [[ "${COMPONENT}" != "web" && "${COMPONENT}" != "was" ]]; then
    echo "오류: 컴포넌트는 'web' 또는 'was' 만 지정할 수 있습니다." >&2
    exit 1
fi

if [[ ! "${TAG}" =~ ^v[0-9]+$ ]]; then
    echo "오류: 버전 태그는 'v'로 시작하고 숫자로 끝나야 합니다. (예: v1, v2)" >&2
    exit 1
fi

LOCAL_IMAGE="petclinic-${COMPONENT}:${TAG}"
if ! docker image inspect "${LOCAL_IMAGE}" >/dev/null 2>&1; then
    echo "오류: 로컬에 이미지 '${LOCAL_IMAGE}' 가 존재하지 않습니다. 먼저 빌드하십시오." >&2
    exit 1
fi

AWS_REGION="${AWS_REGION:-ap-northeast-2}"
ACCOUNT_ID="${ACCOUNT_ID:-$(aws sts get-caller-identity --query Account --output text)}"
REGISTRY="${REGISTRY:-${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com}"
REPO_NAME="petclinic-${COMPONENT}"
TARGET_IMAGE="${REGISTRY}/${REPO_NAME}:${TAG}"

echo "=== 1. AWS ECR 로그인 (${REGISTRY}) ==="
aws ecr get-login-password --region "${AWS_REGION}" | docker login --username AWS --password-stdin "${REGISTRY}"

echo "=== 2. 이미지 태그 지정 (${TARGET_IMAGE}) ==="
docker tag "${LOCAL_IMAGE}" "${TARGET_IMAGE}"

echo "=== 3. ECR 푸시 시작 ==="
if ! docker push "${TARGET_IMAGE}"; then
    echo "------------------------------------------------------------------" >&2
    echo "푸시 실패: ECR 리포지토리가 'Immutable(태그 변경 불가능)' 상태일 수 있습니다." >&2
    echo "이미 존재하는 태그에는 덮어쓸 수 없으므로, 새 버전 태그(예: v2)를 사용하십시오." >&2
    echo "------------------------------------------------------------------" >&2
    exit 1
fi

echo "=== 4. ECR 등록 이미지 확인 ==="
aws ecr describe-images \
    --repository-name "${REPO_NAME}" \
    --image-ids imageTag="${TAG}" \
    --region "${AWS_REGION}" \
    --query 'imageDetails[0].[imageTags[0], imageSizeInBytes, imagePushedAt]' \
    --output text

echo "ECR 푸시가 성공적으로 완료되었습니다: ${TARGET_IMAGE}"
