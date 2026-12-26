FROM alpine:3.20
RUN cd /tmp && echo abcd && gcd --help
WORKDIR /app
RUN echo "no change"
