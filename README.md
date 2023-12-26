# 🚀 kkp.sh - Kubermatic Kubernetes Platform Utility Script 🌈

`kkp.sh` is a versatile tool for interacting with the
[Kubermatic Kubernetes Platform](https://www.kubermatic.com/) (KKP),
simplifying command-line management of KKP resources.

## 🌟 Features

- Listing KKP resources
- Fetching Kubeconfig files for KKP clusters

## 📋 Requirements

- bash 5+
- column
- curl
- jq

## 💾 Installation

### 🧑‍💻 Standard Installation

Clone the repository or download the script:

```shell
git clone https://github.com/pschmitt/kkp.sh
cd kkp.sh
chmod +x kkp.sh
```

### 🐳 The container

You can also run the script using Podman/Docker:

```shell
podman run -it --rm ghcr.io/pschmitt/kkp.sh ARGS
```

> [!NOTE]
> The container targets GEC'S GKSv2 by default. To change this set `KKP_API_HOST`

## 🛠️ Usage

Execute `kkp.sh` as follows:

```shell
./kkp.sh [options] [arguments]
```

> [!NOTE]
> The `gks.sh` script is a preset for German Edge Cloud's GKS v2 that
> targets https://gks.gec.io

### 🗝️ Authentication

You can authenticate by setting these environment variables:

- `KKP_API_HOST`: Hostname of the KKP API server
- `KKP_USERNAME`: Your KKP username
- `KKP_PASSWORD`: Your KKP password

### 📚 Examples

**Example 1: List KKP Projects**

```shell
./kkp.sh projects
```

**Example 2: List KKP Clusters**

```shell
./kkp.sh clusters
```

To limit to a specific project, set the `KKP_PROJECT` environment variable:

```shell
KKP_PROJECT=my-project ./kkp.sh clusters
````

**Example 3: Fetch the Kubeconfigs for all clusters**

```shell
./kkp.sh all_kubeconfigs
```

**Example 3: Issue kubectl commands directly**

```shell
KKP_CLUSTER=my-cluster ./kkp.sh kubectl get nodes
```

## 📜 License

Licensed under the GNU General Public License v3.0 - see the [LICENSE](LICENSE)
file for details.
