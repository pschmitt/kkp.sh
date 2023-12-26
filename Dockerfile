FROM alpine:3

# hadolint ignore=DL3008,DL4006,DL3018
RUN apk add --no-cache bash ca-certificates curl jq util-linux wget && \
    curl -fsSL https://curl-pipe.sh/kubectl | bash

COPY ./kkp.sh /usr/local/bin/kkp.sh
COPY ./imke.sh /usr/local/bin/imke.sh

RUN ln -sf /usr/local/bin/imke.sh /usr/local/bin/gks

ENV LANG=en_US.UTF-8 \
    KKP_API_HOST=gks.gec.io \
    KKP_USERNAME= \
    KKP_PASSWORD= \
    KKP_PROJECT= \
    KKP_KUBECONFIG_DIR=/data \
    KKP_KUBECONFIG_PREFIX=gks \
    KKP_KUBECONFIG_SUFFIX=

VOLUME /data

ENTRYPOINT ["/usr/local/bin/gks"]
CMD ["--help"]
