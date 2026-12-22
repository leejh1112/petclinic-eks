#!/usr/bin/env bash
set -euo pipefail

# 야간 자원 정지 스크립트 (CloudShell 서울 리전에서 실행)
# 과금 방어를 위해 노드그룹 desired=0, RDS stop, 관리서버 EC2 stop, CloudWatch 알람 액션 해제를 수행합니다.

AWS_REGION="ap-northeast-2"
CLUSTER_NAME="petclinic-eks"
NODEGROUP_NAME="petclinic-ng"
DB_INSTANCE_ID="petclinic-db"
ALARM_NAME="petclinic-was-down"
MGMT_TAG_NAME="petclinic-mgmt"

echo "====================================================================="
echo "PetClinic 야간 자원 정지 프로세스를 시작합니다. (리전: ${AWS_REGION})"
echo "====================================================================="

echo "=== 1. CloudWatch 경보 확인 및 알림 비활성화 ==="
if aws cloudwatch describe-alarms --alarm-names "${ALARM_NAME}" --region "${AWS_REGION}" --query 'MetricAlarms[0].AlarmName' --output text 2>/dev/null | grep -q "${ALARM_NAME}"; then
    echo "경보 ${ALARM_NAME} 발견. 알림 동작을 비활성화합니다..."
    aws cloudwatch disable-alarm-actions --alarm-names "${ALARM_NAME}" --region "${AWS_REGION}"
    echo "경보 알림 비활성화 완료."
else
    echo "경보 ${ALARM_NAME} 이(가) 존재하지 않습니다. 건너뜁니다."
fi

echo "=== 2. EKS 노드그룹 확인 및 용량 축소 (desired=0) ==="
if aws eks describe-nodegroup --cluster-name "${CLUSTER_NAME}" --nodegroup-name "${NODEGROUP_NAME}" --region "${AWS_REGION}" >/dev/null 2>&1; then
    NG_STATUS=$(aws eks describe-nodegroup --cluster-name "${CLUSTER_NAME}" --nodegroup-name "${NODEGROUP_NAME}" --region "${AWS_REGION}" --query 'nodegroup.status' --output text)
    NG_DESIRED=$(aws eks describe-nodegroup --cluster-name "${CLUSTER_NAME}" --nodegroup-name "${NODEGROUP_NAME}" --region "${AWS_REGION}" --query 'nodegroup.scalingConfig.desiredSize' --output text)
    echo "노드그룹 상태: ${NG_STATUS}, 현재 Desired: ${NG_DESIRED}"
    if [[ "${NG_DESIRED}" -gt 0 ]]; then
        echo "노드그룹 ${NODEGROUP_NAME} 용량을 0으로 축소합니다..."
        aws eks update-nodegroup-config \
            --cluster-name "${CLUSTER_NAME}" \
            --nodegroup-name "${NODEGROUP_NAME}" \
            --scaling-config minSize=0,desiredSize=0,maxSize=3 \
            --region "${AWS_REGION}" >/dev/null
        echo "노드그룹 용량 축소 요청 완료."
    else
        echo "노드그룹이 이미 Desired=0 상태입니다."
    fi
else
    echo "노드그룹 ${NODEGROUP_NAME} 이(가) 존재하지 않습니다. 건너뜁니다."
fi

echo "=== 3. RDS DB 인스턴스 확인 및 중지 ==="
if aws rds describe-db-instances --db-instance-identifier "${DB_INSTANCE_ID}" --region "${AWS_REGION}" >/dev/null 2>&1; then
    DB_STATUS=$(aws rds describe-db-instances --db-instance-identifier "${DB_INSTANCE_ID}" --region "${AWS_REGION}" --query 'DBInstances[0].DBInstanceStatus' --output text)
    echo "RDS 인스턴스 상태: ${DB_STATUS}"
    if [[ "${DB_STATUS}" == "available" ]]; then
        echo "RDS ${DB_INSTANCE_ID} 중지를 요청합니다..."
        aws rds stop-db-instance --db-instance-identifier "${DB_INSTANCE_ID}" --region "${AWS_REGION}" >/dev/null
        echo "RDS 중지 요청 완료."
    else
        echo "RDS가 available 상태가 아니므로(현재: ${DB_STATUS}) 중지 명령을 건너뜁니다."
    fi
else
    echo "RDS 인스턴스 ${DB_INSTANCE_ID} 가 존재하지 않습니다. 건너뜁니다."
fi

echo "=== 4. 관리 서버 EC2 인스턴스 확인 및 중지 ==="
MGMT_INSTANCE_IDS=$(aws ec2 describe-instances \
    --filters "Name=tag:Name,Values=${MGMT_TAG_NAME}" "Name=instance-state-name,Values=running" \
    --region "${AWS_REGION}" \
    --query 'Reservations[*].Instances[*].InstanceId' \
    --output text)

if [[ -n "${MGMT_INSTANCE_IDS}" ]]; then
    echo "실행 중인 관리 서버 인스턴스 발견: ${MGMT_INSTANCE_IDS}. 중지합니다..."
    aws ec2 stop-instances --instance-ids ${MGMT_INSTANCE_IDS} --region "${AWS_REGION}" >/dev/null
    echo "관리 서버 중지 요청 완료."
else
    echo "실행 중인 관리 서버(${MGMT_TAG_NAME})가 없습니다. 건너뜁니다."
fi

echo "=== 5. 주요 자원 현재 상태 요약 ==="
if aws eks describe-nodegroup --cluster-name "${CLUSTER_NAME}" --nodegroup-name "${NODEGROUP_NAME}" --region "${AWS_REGION}" >/dev/null 2>&1; then
    NG_SUMMARY=$(aws eks describe-nodegroup --cluster-name "${CLUSTER_NAME}" --nodegroup-name "${NODEGROUP_NAME}" --region "${AWS_REGION}" --query 'nodegroup.[status,scalingConfig.desiredSize]' --output text)
    echo "- EKS 노드그룹: ${NG_SUMMARY}"
fi

if aws rds describe-db-instances --db-instance-identifier "${DB_INSTANCE_ID}" --region "${AWS_REGION}" >/dev/null 2>&1; then
    RDS_SUMMARY=$(aws rds describe-db-instances --db-instance-identifier "${DB_INSTANCE_ID}" --region "${AWS_REGION}" --query 'DBInstances[0].DBInstanceStatus' --output text)
    echo "- RDS DB: ${RDS_SUMMARY}"
fi

MGMT_ALL=$(aws ec2 describe-instances \
    --filters "Name=tag:Name,Values=${MGMT_TAG_NAME}" \
    --region "${AWS_REGION}" \
    --query 'Reservations[*].Instances[*].[InstanceId,State.Name]' \
    --output text)
if [[ -n "${MGMT_ALL}" ]]; then
    echo "- 관리 서버 EC2: ${MGMT_ALL}"
fi

echo "====================================================================="
echo "야간 자원 정지 절차가 완료되었습니다."
echo "====================================================================="
