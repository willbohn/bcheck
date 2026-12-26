FROM alpine:3.20
ADD --chown=root:root app.conf /etc/app.conf
COPY README.md /README.md
