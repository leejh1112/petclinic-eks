# syntax=docker/dockerfile:1
# 1단계: 빌드 환경 (Maven + JDK 17)
FROM maven:3.9.9-eclipse-temurin-17 AS builder

WORKDIR /build

# upstream 소스 복사 (사전에 git clone 및 커밋 체크아웃 완료)
COPY petclinic-src/ /build/

# 롤링 업데이트 확인용 버전 표기 ARG (v2 빌드 시 "(v2)" 주입)
ARG WELCOME_SUFFIX=""
RUN if [ -n "$WELCOME_SUFFIX" ]; then \
      for f in src/main/resources/messages/messages*.properties; do \
        if [ -f "$f" ]; then \
          sed -i "s/\(welcome=.*\)/\1 ${WELCOME_SUFFIX}/" "$f"; \
        fi \
      done \
    fi

# MySQL 드라이버 최신 표준 좌표 패치 (mysql:mysql-connector-java -> com.mysql:mysql-connector-j)
# upstream pom의 mysql:mysql-connector-java:8.1.0은 Maven Central에 jar가 없으므로 빌드 컨테이너 안에서만 바꿉니다.
RUN sed -i 's/<groupId>mysql<\/groupId>/<groupId>com.mysql<\/groupId>/g' pom.xml && \
    sed -i 's/<artifactId>mysql-connector-java<\/artifactId>/<artifactId>mysql-connector-j<\/artifactId>/g' pom.xml && \
    grep -q '<artifactId>mysql-connector-j</artifactId>' pom.xml

# MySQL 프로필 활성화하여 WAR 패키징 (-P MySQL)
# Maven 리소스 필터링이 datasource-config.xml의 ${jdbc.*}를 빌드 시점 값(localhost, petclinic)으로 바꾸므로,
# 필터링 전 원본으로 WAR 안의 파일을 되돌려 실행 시 -Djdbc.* 덮어쓰기가 동작하게 합니다.
# 마지막 grep은 플레이스홀더가 WAR에 남았는지 검증하며, 남지 않았으면 빌드를 실패시킵니다.
RUN mvn -B -P MySQL -DskipTests package \
 && WAR="$(ls /build/target/*.war)" \
 && mkdir -p /tmp/orig/WEB-INF/classes/spring \
 && cp /build/src/main/resources/spring/datasource-config.xml /tmp/orig/WEB-INF/classes/spring/ \
 && (cd /tmp/orig && jar uf "$WAR" WEB-INF/classes/spring/datasource-config.xml) \
 && mkdir /tmp/check && (cd /tmp/check && jar xf "$WAR" WEB-INF/classes/spring/datasource-config.xml) \
 && grep -q '${jdbc.url}' /tmp/check/WEB-INF/classes/spring/datasource-config.xml

# 2단계: 런타임 환경 (Tomcat 11 + JRE 17)
FROM tomcat:11.0.5-jre17-temurin-noble

# 기본 webapps 제거 및 빌드된 WAR를 ROOT.war로 배치
RUN rm -rf /usr/local/tomcat/webapps/*
COPY --from=builder /build/target/*.war /usr/local/tomcat/webapps/ROOT.war

# JVM 인자 내 비밀번호의 로그 유출 방지 (logArgs="false")
RUN sed -i 's/<Listener className="org.apache.catalina.startup.VersionLoggerListener"/<Listener className="org.apache.catalina.startup.VersionLoggerListener" logArgs="false"/' /usr/local/tomcat/conf/server.xml

# 비특권 사용자(UID/GID 10001) 생성 및 소유권 부여
RUN groupadd -g 10001 tomcat && \
    useradd -u 10001 -g tomcat -s /bin/false tomcat && \
    chown -R tomcat:tomcat /usr/local/tomcat

USER 10001

EXPOSE 8080

CMD ["catalina.sh", "run"]
