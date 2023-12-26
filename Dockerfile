FROM debian:11

# NOTE bsdmainutils is for the `column` command
# hadolint ignore=DL3008,DL4006
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      bsdmainutils ca-certificates jq curl wget && \
    curl -fsSL https://curl-pipe.sh/kubectl | bash && \
    rm -rf /var/lib/apt/lists/*

COPY ./kkp.sh /usr/local/bin/kkp.sh
COPY ./imke.sh /usr/local/bin/imke.sh

RUN ln -sf /usr/local/bin/imke.sh /usr/local/bin/gks

ENV KKP_API_HOST=gks.gec.io \
    KKP_USERNAME= \
    KKP_PASSWORD= \
    KKP_PROJECT= \
    KKP_KUBECONFIG_DIR=/data \
    KKP_KUBECONFIG_PREFIX=gks \
    KKP_KUBECONFIG_SUFFIX=

VOLUME /data

ENTRYPOINT ["/usr/local/bin/gks"]
CMD ["--help"]
