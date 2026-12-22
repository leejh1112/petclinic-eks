#!/usr/bin/env bash
set -euo pipefail

# Parameter Store 비밀번호 생성·조회 스크립트
# 사용법:
#   ./scripts/secret-param.sh ensure <파라미터이름>  (없으면 생성, 있으면 무시)
#   ./scripts/secret-param.sh get <파라미터이름>     (복호화된 값 1줄 출력)

if [ $# -lt 2 ]; then
    echo "사용법: $0 <ensure|get> <파라미터_이름>" >&2
    exit 1
fi

ACTION="$1"
PARAM_NAME="$2"

# 네임스페이스 보안 규칙: /petclinic/ 으로 시작하는 파라미터만 허용
if [[ "${PARAM_NAME}" != /petclinic/* ]]; then
    echo "오류: 파라미터 이름은 '/petclinic/' 으로 시작해야 합니다." >&2
    exit 1
fi

AWS_REGION="${AWS_REGION:-ap-northeast-2}"

case "${ACTION}" in
    ensure)
        # 이미 존재하는지 확인
        if aws ssm get-parameter --name "${PARAM_NAME}" --region "${AWS_REGION}" >/dev/null 2>&1; then
            # 이미 존재하므로 아무 작업도 하지 않음
            exit 0
        fi

        # 비밀번호 생성: catalina.sh eval 해석 오류를 방지하기 위해 16바이트 hex 문자열(32자) 생성
        NEW_VAL=$(openssl rand -hex 16)

        # ps 명령줄 유출 방지 및 AWS CLI v2 파이프 버그 회피를 위해 안전한 1회성 임시 파일 사용
        TMP_JSON=$(mktemp)
        trap 'rm -f "${TMP_JSON}"' EXIT
        printf '{"Name":"%s","Value":"%s","Type":"SecureString","Overwrite":false}\n' "${PARAM_NAME}" "${NEW_VAL}" > "${TMP_JSON}"
        aws ssm put-parameter --region "${AWS_REGION}" --cli-input-json "file://${TMP_JSON}" >/dev/null
        rm -f "${TMP_JSON}"
        ;;

    get)
        # 복호화된 값만 단일 라인으로 표준 출력 (명령 치환 $(...) 전용)
        aws ssm get-parameter \
            --name "${PARAM_NAME}" \
            --with-decryption \
            --region "${AWS_REGION}" \
            --query 'Parameter.Value' \
            --output text
        ;;

    *)
        echo "오류: 지원하지 않는 동작입니다. (ensure 또는 get 만 가능)" >&2
        exit 1
        ;;
esac
