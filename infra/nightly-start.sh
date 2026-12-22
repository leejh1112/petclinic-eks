#!/usr/bin/env bash
set -euo pipefail

# 아침 자원 기동 스크립트 (CloudShell 서울 리전에서 실행)
# 3-Tier 시스템 의존성에 맞춰 RDS 기동 대기 -> 노드그룹 증설 -> 관리서버 기동 -> 경보 활성화 순으로 수행합니다.

AWS_REGION="ap-northeast-2"
CLUSTER_NAME="petclinic-eks"
NODEGROUP_NAME="petclinic-ng"
DB_INSTANCE_ID="petclinic-db"
ALARM_NAME="petclinic-was-down"
MGMT_TAG_NAME="petclinic-mgmt"

echo "====================================================================="
echo "PetClinic 아침 자원 기동 프로세스를 시작합니다. (리전: ${AWS_REGION})"
echo "====================================================================="

echo "=== 1. RDS DB 인스턴스 기동 및 대기 ==="
if aws rds describe-db-instances --db-instance-identifier "${DB_INSTANCE_ID}" --region "${AWS_REGION}" >/dev/null 2>&1; then
    DB_STATUS=$(aws rds describe-db-instances --db-instance-identifier "${DB_INSTANCE_ID}" --region "${AWS_REGION}" --query 'DBInstances[0].DBInstanceStatus' --output text)
    echo "RDS 인스턴스 현재 상태: ${DB_STATUS}"
    if [[ "${DB_STATUS}" == "stopped" ]]; then
        echo "RDS ${DB_INSTANCE_ID} 기동을 요청합니다..."
        aws rds start-db-instance --db-instance-identifier "${DB_INSTANCE_ID}" --region "${AWS_REGION}" >/dev/null
        echo "RDS Multi-AZ 인스턴스 기동 대기 중입니다 (AWS 내부 동기화로 약 10~15분 소요)..."
        aws rds wait db-instance-available --db-instance-identifier "${DB_INSTANCE_ID}" --region "${AWS_REGION}"
        echo "RDS 인스턴스가 available 상태가 되었습니다."
    elif [[ "${DB_STATUS}" == "available" ]]; then
        echo "RDS가 이미 available 상태입니다."
    else
        echo "RDS 상태가 ${DB_STATUS} 입니다. available 상태가 될 때까지 대기합니다..."
        echo "RDS Multi-AZ 인스턴스 기동 대기 중입니다 (AWS 내부 동기화로 약 10~15분 소요)..."
        aws rds wait db-instance-available --db-instance-identifier "${DB_INSTANCE_ID}" --region "${AWS_REGION}"
        echo "RDS 인스턴스가 available 상태가 되었습니다."
    fi
else
    echo "RDS 인스턴스 ${DB_INSTANCE_ID} 가 존재하지 않습니다. 건너뜁니다."
fi

echo "=== 2. EKS 노드그룹 기동 (desired=2) 및 대기 ==="
if aws eks describe-nodegroup --cluster-name "${CLUSTER_NAME}" --nodegroup-name "${NODEGROUP_NAME}" --region "${AWS_REGION}" >/dev/null 2>&1; then
    NG_DESIRED=$(aws eks describe-nodegroup --cluster-name "${CLUSTER_NAME}" --nodegroup-name "${NODEGROUP_NAME}" --region "${AWS_REGION}" --query 'nodegroup.scalingConfig.desiredSize' --output text)
    if [[ "${NG_DESIRED}" -lt 2 ]]; then
        echo "노드그룹 ${NODEGROUP_NAME} 용량을 desired=2, min=2, max=3 으로 변경합니다..."
        aws eks update-nodegroup-config \
            --cluster-name "${CLUSTER_NAME}" \
            --nodegroup-name "${NODEGROUP_NAME}" \
            --scaling-config minSize=2,desiredSize=2,maxSize=3 \
            --region "${AWS_REGION}" >/dev/null
        echo "노드그룹이 ACTIVE 상태가 될 때까지 대기합니다..."
        aws eks wait nodegroup-active --cluster-name "${CLUSTER_NAME}" --nodegroup-name "${NODEGROUP_NAME}" --region "${AWS_REGION}"
        echo "노드그룹이 ACTIVE 상태가 되었습니다."
    else
        echo "노드그룹이 이미 Desired >= 2 상태입니다."
    fi
else
    echo "노드그룹 ${NODEGROUP_NAME} 이(가) 존재하지 않습니다. 건너뜁니다."
fi

echo "=== 3. 관리 서버 EC2 인스턴스 기동 및 대기 ==="
MGMT_STOPPED_IDS=$(aws ec2 describe-instances \
    --filters "Name=tag:Name,Values=${MGMT_TAG_NAME}" "Name=instance-state-name,Values=stopped" \
    --region "${AWS_REGION}" \
    --query 'Reservations[*].Instances[*].InstanceId' \
    --output text)

if [[ -n "${MGMT_STOPPED_IDS}" ]]; then
    echo "중지된 관리 서버 발견: ${MGMT_STOPPED_IDS}. 시작합니다..."
    aws ec2 start-instances --instance-ids ${MGMT_STOPPED_IDS} --region "${AWS_REGION}" >/dev/null
    echo "관리 서버가 running 상태가 될 때까지 대기합니다..."
    aws ec2 wait instance-running --instance-ids ${MGMT_STOPPED_IDS} --region "${AWS_REGION}"
    echo "관리 서버가 running 상태가 되었습니다."
else
    echo "중지된 관리 서버(${MGMT_TAG_NAME})가 없습니다. (이미 실행 중이거나 미생성 상태)"
fi

echo "=== 4. CloudWatch 경보 확인 및 알림 재활성화 ==="
if aws cloudwatch describe-alarms --alarm-names "${ALARM_NAME}" --region "${AWS_REGION}" --query 'MetricAlarms[0].AlarmName' --output text 2>/dev/null | grep -q "${ALARM_NAME}"; then
    echo "경보 ${ALARM_NAME} 발견. 파드 기동 및 지표 수집 안정화를 위해 5분간 대기합니다..."
    sleep 300
    aws cloudwatch enable-alarm-actions --alarm-names "${ALARM_NAME}" --region "${AWS_REGION}"
    echo "경보 알림 재활성화 완료."
else
    echo "경보 ${ALARM_NAME} 이(가) 존재하지 않습니다. 건너뜁니다."
fi

echo "====================================================================="
echo "아침 자원 기동 절차가 완료되었습니다."
echo "관리 서버에서 'kubectl get pods -n petclinic' 으로 상태를 확인하십시오."
echo "WAS가 Running이 아니면 다음 명령을 실행하십시오:"
echo "  kubectl rollout restart deployment/was -n petclinic"
echo "====================================================================="
