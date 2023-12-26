# Requirements

- bash 5+
- column
- curl
- jq

# Run locally

```shell
export KKP_USERNAME=firstname.lastname[.ext]@german-edge-cloud.io
export KKP_PASSWORD=<GKS_PASSWORD>

kkp.sh all_kubeconfigs
```

# Add to .zshrc

```shell
for config in $(find ~/.config/kube/kkp -type f -name "*.yaml"); do export KUBECONFIG="$KUBECONFIG":"$config"; done
```

