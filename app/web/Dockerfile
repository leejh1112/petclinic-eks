FROM nginx:1.27.4-alpine

# 기본 설정 대체 및 50x 점검 페이지 복사
COPY default.conf /etc/nginx/conf.d/default.conf
COPY 50x.html /usr/share/nginx/html/50x.html

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
