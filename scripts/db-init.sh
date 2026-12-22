#!/usr/bin/env bash
set -euo pipefail

# RDS MySQL 앱 전용 계정(petclinic) 생성 및 권한 부여 스크립트
# 관리 서버에 로컬 mysql 클라이언트를 설치하지 않고 공식 mysql:8.4.4 컨테이너를 임시 실행하여 처리합니다.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ -f ~/petclinic.env ]; then
    # shellcheck disable=SC1090
    source ~/petclinic.env
fi

if [ -z "${RDS_ENDPOINT:-}" ]; then
    echo "오류: ~/petclinic.env 에 'RDS_ENDPOINT' 가 설정되어 있지 않습니다." >&2
    echo "생성한 RDS 엔드포인트를 먼저 환경변수에 등록하십시오." >&2
    exit 1
fi

echo "=== 1. Parameter Store 비밀번호 조회 ==="
MASTER_PASSWORD=$("${SCRIPT_DIR}/secret-param.sh" get /petclinic/db/master-password)
APP_PASSWORD=$("${SCRIPT_DIR}/secret-param.sh" get /petclinic/db/app-password)

if [ -z "${MASTER_PASSWORD}" ] || [ -z "${APP_PASSWORD}" ]; then
    echo "오류: Parameter Store 에서 마스터 또는 앱 비밀번호를 가져올 수 없습니다." >&2
    exit 1
fi

echo "=== 2. RDS에 admin 계정으로 접속하여 petclinic 계정 및 권한 설정 ==="
# SQL 인젝션 및 명령줄 노출 방지를 위해 표준 입력으로 쿼리 전달
cat <<EOF | docker run --rm -i \
    -e MYSQL_PWD="${MASTER_PASSWORD}" \
    mysql:8.4.4 \
    mysql -h "${RDS_ENDPOINT}" -P 3306 -u admin petclinic
CREATE USER IF NOT EXISTS 'petclinic'@'%' IDENTIFIED BY '${APP_PASSWORD}';
ALTER USER 'petclinic'@'%' IDENTIFIED BY '${APP_PASSWORD}';
GRANT ALL PRIVILEGES ON petclinic.* TO 'petclinic'@'%';
FLUSH PRIVILEGES;
EOF

echo "=== 3. 생성된 petclinic 계정 접속 및 권한 검증 ==="
docker run --rm -i \
    -e MYSQL_PWD="${APP_PASSWORD}" \
    mysql:8.4.4 \
    mysql -h "${RDS_ENDPOINT}" -P 3306 -u petclinic petclinic \
    -e "SELECT CURRENT_USER(), DATABASE(), @@hostname;"

echo "RDS 데이터베이스 앱 계정 초기화가 성공적으로 완료되었습니다."
