# PetClinic on EKS

> Spring 애플리케이션을 컨테이너로 만들어 EKS에 배포하고, 확장·노드 점검·스토리지 동작을 직접 실험한 개인 프로젝트

| 항목 | 내용 |
|---|---|
| 기간 | 2026.10.22 ~ 10.28 |
| 인원 | 1명 |
| 기술 | EKS 1.37, Docker, Kustomize, Nginx, Tomcat 11, RDS MySQL 8.4 Multi-AZ, AWS Load Balancer Controller, Gateway API, CloudWatch |

## 결과

| 실험 | 결과 |
|---|---|
| WAS에 부하를 줘 HPA 확인 | CPU 252%에서 약 15초 뒤 파드 **2 → 4개**, 부하를 멈추자 다시 2개 |
| 노드를 비우면서(drain) PDB 확인 | 남은 WEB 파드의 축출을 막고, 새 파드가 준비된 뒤 이어서 진행 |
| DB를 EBS 볼륨을 쓰는 파드로 옮긴 뒤 노드 비우기 | DB 파드가 다른 가용 영역에 뜨지 못하고 `Pending` |
| Ingress로 완성한 뒤 Gateway API 전환 실습 | 두 ALB를 함께 띄워 응답을 확인한 뒤 Ingress 제거 |
| WAS 중단 알람 | 실행 중인 WAS가 1개 미만이면 CloudWatch 경보로 메일 수신 |

**HPA가 WAS를 2개에서 4개로 늘린 화면**

![HPA 화면: CPU 252%에서 WAS가 2개에서 4개로 늘어남](images/hpa-scale-out.png)

## 구성

**AWS 구성**

![AWS 구성: 가용 영역 2개에 나눈 EKS 노드와 RDS Multi-AZ](images/architecture-aws.png)

**쿠버네티스 구성**

![쿠버네티스 구성: Gateway API, WEB, WAS, HPA와 RDS 연결](images/architecture-k8s.png)

외부 접속은 ALB Ingress로 먼저 완성했고, 그다음 확장 실습으로 Gateway API로 옮겼습니다. 그림은 옮긴 뒤의 구성입니다. 이 규모에는 Ingress로도 충분하지만, 전환 과정을 익히려고 했습니다.

## 한 일

- **이미지:** 빌드와 실행 단계를 나누고, WAS는 root가 아닌 사용자(UID 10001)로 실행했습니다.
- **접근 통제:** EKS API를 프라이빗으로만 열고, SSH 없이 SSM으로 접속하는 관리 서버에서 배포했습니다. AWS 권한은 Pod Identity로 파드에 필요한 만큼만 줬습니다.
- **DB 격리:** RDS는 인터넷 경로가 없는 전용 서브넷에 두었습니다.
- **비밀값:** DB 비밀번호는 SSM Parameter Store에 두고 배포할 때 Secret으로 만들었습니다.
- **배포 설정:** Kustomize로 공통 설정을 두고, 외부 노출 방식과 DB 종류를 컴포넌트로 바꿔 끼웠습니다.
- **비용:** 24시간 켜 두면 하루 약 $10~11가 들 것으로 계산해, 작업이 끝나면 노드를 0대로 줄이고 관리 서버를 껐습니다.

## 트러블슈팅

### 1. 비밀번호를 올바르게 넣었는데 DB 접속이 거부됐습니다

| | |
|---|---|
| **문제** | 실행할 때 Parameter Store의 비밀번호를 넣었는데도 WAS에서 `Access denied`가 났습니다. |
| **원인** | Maven이 빌드하면서 설정 파일의 `${jdbc.password}` 자리를 기본값으로 바꿔 넣었습니다. 바꿀 자리가 이미 사라져서 실행할 때 넣은 값이 무시됐습니다. |
| **해결** | 원본 코드는 그대로 두고, Dockerfile에서 바뀌기 전 설정 파일을 WAR에 다시 넣었습니다. 자리가 남아 있지 않으면 빌드가 실패하도록 검사도 추가했습니다. |
| **결과** | 비밀번호를 이미지에 넣지 않고, 같은 이미지를 로컬과 EKS에서 함께 쓸 수 있게 됐습니다. |

**배운 점:** 실행할 때 넣은 값이 무시되면, 빌드할 때 이미 정해진 값이 없는지 먼저 확인해야 합니다.

### 2. 노드를 비우자 DB 파드가 다시 뜨지 못했습니다

| | |
|---|---|
| **문제** | MySQL을 StatefulSet으로 옮기고 노드를 비우니, WEB과 WAS는 다른 노드에서 떴는데 DB 파드만 `Pending`에 머물렀습니다. |
| **원인** | EBS 볼륨은 만들어진 가용 영역에서만 붙일 수 있는데, 남은 노드는 다른 가용 영역에 있었습니다(`didn't match PersistentVolume's node affinity`). |
| **해결** | 노드를 되돌려 DB를 복구한 뒤, 두 가용 영역에 데이터를 복제하는 RDS Multi-AZ로 돌아왔습니다. 실험용 StatefulSet과 볼륨은 지웠습니다. |
| **결과** | 운영 DB를 RDS로 둔 이유를 실험으로 확인했습니다. |

![노드를 비운 뒤 화면: WEB과 WAS는 Running, DB 파드 mysql-0은 Pending](images/drain-db-pending.png)

**배운 점:** 파드는 옮겨 다녀도 볼륨은 가용 영역을 넘지 못합니다. 상태가 있는 서비스는 스토리지의 범위부터 봐야 합니다.

## 기술 선택 이유

| 선택 | 이유 | 감수한 점 |
|---|---|---|
| `sed` 치환 대신 **Kustomize** | 기본 YAML은 그대로 두고, 이미지 태그와 외부 노출 방식처럼 바뀌는 부분만 갈아 끼울 수 있음 | 조건문이 없어, 어떤 컴포넌트를 넣을지는 별도 스크립트로 정함 |
| Bastion 대신 **SSM 관리 서버** | SSH 포트와 키를 관리하지 않아도 됨 | SSM에 접속할 수 없으면 클러스터 관리도 못 함 |
| NAT Gateway **1개** | 가용 영역마다 두면 비용이 2배. S3 트래픽은 Gateway Endpoint로 우회 | NAT가 있는 영역에 장애가 나면 외부 통신이 끊김 |
| **t3.medium** 노드 | WAS 메모리 한도가 1GiB라 2GiB인 t3.small로는 부족 | 파드가 최대로 늘면 노드 여유가 적음 |

## 코드

| 위치 | 내용 |
|---|---|
| [`app/was/Dockerfile`](app/was/Dockerfile) | WAS 이미지. 트러블슈팅 1번의 해결 방법이 들어 있습니다 |
| [`app/web/`](app/web) | Nginx 이미지와 설정, WAS가 응답하지 않을 때 보여 줄 점검 페이지 |
| [`k8s/base/`](k8s/base) | WEB, WAS, PDB 등 공통 설정 |
| [`k8s/components/`](k8s/components) | 바꿔 끼우는 설정: Classic LB, Ingress, Gateway API, DB StatefulSet |
| [`k8s/addons/`](k8s/addons) | HPA, GatewayClass |
| [`scripts/`](scripts) | 이미지 올리기, Secret 만들기, 배포 설정 만들기, 부하 주기, 응답 확인 |
| [`infra/`](infra) | 관리 서버 준비, 밤에 자원을 끄고 아침에 켜는 스크립트 |

애플리케이션은 [spring-framework-petclinic](https://github.com/spring-petclinic/spring-framework-petclinic)을 썼고, 사용한 커밋은 [`UPSTREAM_COMMIT`](app/was/UPSTREAM_COMMIT)에 적었습니다. 계정 ID와 DB 주소가 들어가는 설정은 [`render-overlay.sh`](scripts/render-overlay.sh)가 배포할 때 만들며, 저장소에는 넣지 않았습니다.
