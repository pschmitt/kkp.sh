#!/usr/bin/env bash

# https://docs.kubermatic.com/kubermatic/v2.20/references/rest_api_reference/

generate_nonce() {
  head -c 32 /proc/sys/kernel/random/uuid
}

oidc_login() {
  local username="$1" password="$2"
  local api_host=${KKP_API_HOST:-imke.cloud}

  local base_url="https://dex.${api_host}"
  local nonce
  nonce="$(generate_nonce)"

  local init_url="${base_url}/dex/auth?response_type=id_token&client_id=kubermatic&redirect_uri=https://${api_host}/projects&scope=openid%20email%20profile%20groups&nonce=${nonce}"

  local login_endpoint
  login_endpoint="$(curl -fsSL "$init_url" | pup 'form attr{action}' | head -1)"

  local login_url
  login_url="${base_url}${login_endpoint}"

  local final_url
  final_url=$(curl -fsSL -o /dev/null -w '%{url_effective}' \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode "login=${username}" \
    --data-urlencode "password=${password}" \
    "$login_url")

  # FIXME This is obviously a bit ugly
  # shellcheck disable=2034
  local id_token access_token state token_type expires_in
  eval "$(sed -r -e 's|https://[^#]+#||' <<< "$final_url" | tr '&' '\n')"
  echo "$id_token"
}

api_request() {
  local method="${1:-GET}"
  local endpoint="${2}"
  shift 2

  local api_host=${KKP_API_HOST:-imke.cloud}

  local -a extra_args
  if [[ -n "$KKP_API_TOKEN" ]]
  then
    extra_args+=(-H "Authorization: Bearer $KKP_API_TOKEN")
  fi

  curl -X "$method" -fsSL \
    -H "accept: application/json" \
    "${extra_args[@]}" \
    "https://${api_host}/api/${endpoint}" \
    "$@"
}

get_projects() {
  get_request "v1/projects"
}

get_project_id() {
  local project_name="$1"

  get_projects | jq -er --arg name "$project_name" '.[] | select(.name == $name).id'
}

get_clusters() {
  local project_id

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      ;;
    *)
      project_id="$1"
      ;;
  esac

  get_request "v1/projects/${project_id}/clusters"
}

get_cluster_id() {
  local project_id cluster_name

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      cluster_name="$3"
      ;;
    *)
      project_id="$1"
      cluster_name="$2"
      ;;
  esac

  get_clusters "$project_id" | \
    jq -er --arg name "$cluster_name" '.[] | select(.name == $name).id'
}

get_cluster_name() {
  local project_id cluster_id

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      cluster_id="$3"
      ;;
    *)
      project_id="$1"
      cluster_id="$2"
      ;;
  esac

  get_clusters "$project_id" | \
    jq -er --arg id "$cluster_id" '.[] | select(.id == $id).name'
}

get_cluster_project() {
  local cluster_name="$1"
  local project_id
  local data_proj

  data_proj="$(get_projects)"
  for project_id in $(jq -er '.[].id' <<< "$data_proj")
  do
    if get_clusters "$project_id" | jq -er --arg cluster "$cluster_name" '.[] | select(.name == $cluster).id' >/dev/null 2>&1
    then
      <<<"$data_proj" jq -er --arg project_id "$project_id" '.[] | select(.id == $project_id)'
      return
    fi
  done

  return 1
}

get_cluster_project_id() {
  get_cluster_project "$@" | jq -er '.id'
}

get_cluster_project_name() {
  get_cluster_project "$@" | jq -er '.name'
}

get_request() {
  if [[ -n "$RAW" ]]
  then
    api_request GET "$@"
  else
    api_request GET "$@" | jq --exit-status
  fi
}

get_kubeconfig() {
  local project_id
  local cluster_id
  local cluster_name

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      cluster_name="$3"
      cluster_id="$(get_cluster_id "$project_id" "$cluster_name")"
      ;;
    *)
      project_id="$1"
      cluster_id="$2"
      cluster_name="$(get_cluster_name "$project_id" "$cluster_id")"
      ;;
  esac

  RAW=1 get_request "v2/projects/${project_id}/clusters/${cluster_id}/kubeconfig"
}

projects() {
  get_projects | jq -er '.[].name'
}

clusters() {
  local project_name="$1"

  if [[ -n "$project_name" ]]
  then
    get_clusters -n "$project_name" | jq -er '.[].name'
  else
    local proj
    for proj in $(projects)
    do
      get_clusters -n "$proj" | jq -er --arg proj "$proj" '.[] | .name + "\t(" + $proj + ")"'
    done | column -t
  fi
}

kubeconfig() {
  local cluster_name="$1"

  local project_id
  project_id=$(get_cluster_project_id "$cluster_name")

  local cluster_id
  cluster_id="$(get_cluster_id "$project_id" "$cluster_name")"

  get_kubeconfig "$project_id" "$cluster_id" | \
    sed "s/${cluster_id}/${cluster_name}/g" # replace cluster_id with cluster_name
}

# kubectl exec via KKP
kexec() {
  local cluster_name="$1"; shift
  local kubeconfig_data
  kubeconfig_data="$(kubeconfig "$cluster_name")"

  KUBECONFIG='' kubectl "$@" --kubeconfig <(echo "$kubeconfig_data")
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  while [[ -n "$*" ]]
  do
    case "$1" in
      help|h|-h|--help)
        usage
        exit 0
        ;;
      --token|-t)
        KKP_API_TOKEN="$2"
        shift 2
        ;;
      --username|-u)
        KKP_USERNAME="$2"
        shift 2
        ;;
      --password|-p)
        KKP_PASSWORD="$2"
        shift 2
        ;;
      --host|-H)
        KKP_API_HOST="$2"
        shift 2
        ;;
      *)
        break
        ;;
    esac
  done

  # Default values
  KKP_API_HOST=${KKP_API_HOST:-imke.cloud}
  # Log in if no API token provided
  if [[ -z "$KKP_API_TOKEN" ]]
  then
    KKP_API_TOKEN="$(oidc_login "$KKP_USERNAME" "$KKP_PASSWORD")"
  fi

  "$@"
fi
