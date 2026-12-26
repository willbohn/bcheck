FROM alpine:3.20
RUN <<'EOF'
echo keep trailing spaces  
from not-an-instruction
EOF
COPY <<"FILE" /tmp/file
contents
FILE
