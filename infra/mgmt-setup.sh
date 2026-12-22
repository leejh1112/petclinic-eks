#!/usr/bin/env bash
set -euo pipefail

# 관리 서버(Amazon Linux 2023, x86_64) 도구 설치 스크립트
# 사용법: ./mgmt-setup.sh <K8S_MINOR_VERSION> (예: ./mgmt-setup.sh 1.34)

if [[ $# -ne 1 ]]; then
    echo "사용법: $0 <K8S_MINOR_VERSION>"
    echo "예시:   $0 1.34"
    exit 1
fi

K8S_MINOR="$1"

echo "=== 1. 기본 패키지 설치 (docker, git, openssl, unzip) ==="
sudo dnf install -y docker git openssl unzip

echo "=== 2. Docker 서비스 활성화 및 ec2-user 그룹 등록 ==="
sudo systemctl enable --now docker
sudo usermod -aG docker ec2-user

echo "=== 3. kubectl 설치 (Kubernetes ${K8S_MINOR} 최신 패치) ==="
STABLE_URL="https://dl.k8s.io/release/stable-${K8S_MINOR}.txt"
K8S_VERSION=$(curl -fsSL "${STABLE_URL}" || true)

if [[ -z "${K8S_VERSION}" ]]; then
    echo "오류: ${STABLE_URL} 에서 버전을 조회할 수 없습니다."
    echo "마이너 버전 형식을 확인하십시오. (예: 1.34)"
    exit 1
fi

echo "확인된 최신 패치 버전: ${K8S_VERSION}"
TEMP_DIR=$(mktemp -d)
pushd "${TEMP_DIR}" > /dev/null

curl -fsSLO "https://dl.k8s.io/release/${K8S_VERSION}/bin/linux/amd64/kubectl"
curl -fsSLO "https://dl.k8s.io/release/${K8S_VERSION}/bin/linux/amd64/kubectl.sha256"

echo "$(<kubectl.sha256)  kubectl" | sha256sum --check
sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl

popd > /dev/null
rm -rf "${TEMP_DIR}"

echo "=== 4. Helm v3 설치 ==="
if ! command -v helm &> /dev/null; then
    TEMP_HELM=$(mktemp -d)
    pushd "${TEMP_HELM}" > /dev/null
    curl -fsSL -o get_helm.sh https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3
    chmod 700 get_helm.sh
    ./get_helm.sh
    popd > /dev/null
    rm -rf "${TEMP_HELM}"
else
    echo "Helm이 이미 설치되어 있습니다. 건너뜁니다."
fi

echo "=== 5. kubectl bash 자동완성 설정 ==="
if ! grep -q 'kubectl completion bash' "${HOME}/.bashrc" 2>/dev/null; then
    echo 'source <(kubectl completion bash)' >> "${HOME}/.bashrc"
    echo "kubectl completion이 ${HOME}/.bashrc 에 추가되었습니다."
fi

echo "=== 6. 설치된 도구 버전 확인 ==="
aws --version
docker --version
git --version
kubectl version --client
helm version --short

echo ""
echo "====================================================================="
echo "설치가 완료되었습니다."
echo "docker 그룹 적용을 위해 SSM 세션을 종료 후 다시 접속하거나,"
echo "'newgrp docker' 명령을 실행하십시오."
echo "====================================================================="
