# Add to .zshrc
```
for config in $(find ~/.config/kube/kkp -type f -name "*.yaml"); do export KUBECONFIG="$KUBECONFIG":"$config"; done
```