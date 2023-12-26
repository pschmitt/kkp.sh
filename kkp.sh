#!/usr/bin/env bash

# https://docs.kubermatic.com/kubermatic/v2.20/references/rest_api_reference/

usage() {
  echo "Usage: $(basename "$0") [--flags] ARGS"
  echo
  echo "Flags:"
  echo "    --debug|-D                 Debug mode."
  echo "    --token|-t      TOKEN      KKP API token       [\$KKP_API_TOKEN]"
  echo "    --username|-u   USERNAME   KKP Username        [\$KKP_USERNAME]"
  echo "    --password|-p   PASSWORD   KKP Password        [\$KKP_PASSSWORD]"
  echo "    --host|-H       HOST       KKP API host        [\$KKP_API_HOST]"
  echo "    --project|-P    PROJECT    Target KKP project  [\$KKP_PROJECT]"
  echo "    --cluster|-c    CLUSTER    Target KKP cluster  [\$KKP_CLUSTER]"
  echo "    --json|-j                  JSON output mode"
  echo "    --no-logout|-L             Do not invalidate token after exit"
  echo
  echo "ARGS:"
  STR_PREFIX="  - " list_available_cli_functions
}

list_available_cli_functions() {
  local ignored_funcs=(
    "${FUNCNAME[0]}"
    usage
    curl
    echo_
    trap_handler
    path_prepend # FIXME what is that even?
    generate_nonce
    api_request
    get_request
    post_request
    put_request
    delete_request
    check_
    kubeconfig_smart_edit
    # guess_
  )
  local ignored_funcs_str
  ignored_funcs_str="$(IFS='|'; echo "${ignored_funcs[*]}")"

  local prefix="${STR_PREFIX:-""}"

  typeset -F | awk -v "prefix=$prefix" '/^declare -f/ {print prefix $NF}' | \
    grep -vE "${ignored_funcs_str}" | sort
}

# Logging and console output
echo_debug() {
  [[ -z "$DEBUG" ]] && return
  echo -e "\e[35m[DEBUG] $*\e[0m" >&2
}

echo_info() {
  echo -e "\e[34m[INFO] $*\e[0m" >&2
}

echo_error() {
  echo -e "\e[31m[ERROR] $*\e[0m" >&2
}

# curl wrapper, with caching
curl() {
  local curl_cmd="curl ${*@Q}"

  if [[ -n "$KKP_PASSWORD" ]] && grep -q "$KKP_PASSWORD" <<< "$curl_cmd"
  then
    curl_cmd="$(sed "s|${KKP_PASSWORD}|**PASSWORD**|g" <<< "$curl_cmd")"
  fi

  if [[ -n "$KKP_API_TOKEN" ]] && grep -q "${KKP_API_TOKEN}" <<< "$curl_cmd"
  then
    curl_cmd="$(sed "s|${KKP_API_TOKEN}|**SECRET_TOKEN**|g" <<< "$curl_cmd")"
  fi

  echo_debug "$curl_cmd"

  if [[ -n "$NO_CACHE" ]]
  then
    command curl "$@"
    return "$?"
  fi

  local -a args=("$@")
  local -a curl_args
  local curl_output_file

  while [[ -n "$*" ]]
  do
    case "$1" in
      # pop out --output and its value since it changes every time
      -o|--output)
        curl_output_file="$2"
        shift 2
        ;;
      *)
        curl_args+=("$1")
        shift
        ;;
    esac
  done

  local args_checksum
  args_checksum="$(sha256sum <<< "${curl_args[*]}" | awk '{print $1}')"
  local cache_dir="${KKP_CACHE_DIR}/${args_checksum}"

  if [[ -d "${cache_dir}" ]] && [[ -r "${cache_dir}"/output ]]
  then
    echo_debug "Cache hit!"
    cat "${cache_dir}/output"

    if [[ -n "$curl_output_file" ]]
    then
      ln -sf "${cache_dir}/output2" "$curl_output_file" >&2
    fi

    return
  fi

  local curl_output
  if curl_output="$(command curl "${args[@]}")"
  then
    mkdir -p "$cache_dir"
    tee "$cache_dir/output" <<< "$curl_output"

    # symlink curl's --output file to the file in our cache
    # the curl wrapper will then remove the symlink after reading its content
    if [[ -n "$curl_output_file" ]]
    then
      cp -f "$curl_output_file" "${cache_dir}/output2"
      ln -sf "${cache_dir}/output2" "$curl_output_file" >&2
    fi

    return
  fi

  echo "$curl_output"
  # Invalidate cache since curl command failed
  rm -rf "$cache_dir"
  return 1
}

check_args_project() {
  local project="${1:-${KKP_PROJECT}}"

  if [[ -z "$project" ]]
  then
    echo_error "Missing project ID or name"
    {
      echo "Available projects:"
      projects
    } >&2
    return 1
  fi
}

check_args_project_cluster() {
  local project="${1:-${KKP_PROJECT}}"
  local cluster="${2:-${KKP_CLUSTER}}"

  if ! check_args_project "$project"
  then
    return 1
  fi

  if [[ -z "$cluster" ]]
  then
    echo_error "Missing cluster ID or name"
    {
      echo "Available clusters for $project:"
      KKP_PROJECT="$project" clusters
    } >&2
    return 1
  fi
}

guess_project() {
  local name_or_id="$1"

  get_projects | \
    jq -er --arg x "$name_or_id" '.[] | select(.id == $x or (.name | test($x; "i")))'
}

get_all_cluster_data() {
  local cache_dir
  cache_dir="${KKP_CACHE_DIR}/clusters"
  mkdir -p "$cache_dir"

  local project_id project_ids
  mapfile -t project_ids < <(get_projects | jq -er '.[].id')

  for project_id in "${project_ids[@]}"
  do
    (
      get_clusters "$project_id" | \
        jq -er --arg project_id "$project_id" '.[] + {"project": $project_id}' \
        > "${cache_dir}/${project_id}.json"
    )&
  done
  wait

  cat "${cache_dir}"/*.json
  rm -rf "$cache_dir"
}

guess_cluster() {
  local name_or_id
  local cluster_data

  if [[ "$#" -eq 1 ]]
  then
    name_or_id="$1"
    cluster_data="$(get_all_cluster_data)"
  elif [[ "$#" -gt 1 ]]
  then
    local project_id="$1"
    name_or_id="$2"

    cluster_data="$(get_clusters "$project_id" | \
      jq -er --arg project_id "$project_id" '.[] + {"project": $project_id}')"
  fi

  local res
  res="$(jq -r --arg x "$name_or_id" \
    '[select(.id == $x or (.name | test($x; "i")))] | select(length > 0)[0]' \
       <<< "$cluster_data")"

  if [[ -z "$res" ]]
  then
    return 1
  fi

  echo "$res"
}

guess_cluster_project_ids() {
  local project
  local name_or_id

  if [[ "$#" -eq 1 ]]
  then
    name_or_id="$1"
  elif [[ "$#" -gt 1 ]]
  then
    project="$(guess_project "$1" | jq -er .id)"
    name_or_id="$2"
  fi

  if [[ -z "$name_or_id" ]]
  then
    echo_error "Missing name or ID"
    return 2
  fi

  local -a args
  if [[ -n "$project" ]]
  then
    args+=("$project")
  fi

  guess_cluster "${args[@]}" "$name_or_id" | jq -er '.project + " " + .id'
}

# API helper funcs

generate_nonce() {
  local length=40

  if [[ -r /proc/sys/kernel/random/uuid ]]
  then
    head -c "$length" /proc/sys/kernel/random/uuid
  else
    shuf -er -n "${length}" {A..Z} {a..z} {0..9} -- - | tr -d '\n'
  fi
}

oidc_login() {
  local username="$1" password="$2"
  local api_host=${KKP_API_HOST:-gks.gec.io}

  local base_url="https://dex.${api_host}"
  local nonce
  nonce="$(generate_nonce)"

  local init_url="${base_url}/dex/auth?response_type=id_token&client_id=kubermatic&redirect_uri=https://${api_host}/projects&scope=openid%20email%20profile%20groups&nonce=${nonce}"

  local login_endpoint
  login_endpoint="$(NO_CACHE=1 curl -fsSL "$init_url" | \
    sed -nr 's/.*<form .*action="([^"]+)".*/\1/p' | head -1)"

  local login_url
  login_url="${base_url}${login_endpoint}"

  local final_url
  # FIXME The form may contain deprecated ';' separators, hence the /;/&/
  # https://gec-chat.slack.com/archives/C8FJLPPEU/p1662023927224019
  if ! final_url=$(NO_CACHE=1 curl -fsSL -o /dev/null -w '%{url_effective}' \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode "login=${username}" \
    --data-urlencode "password=${password}" \
    "${login_url//;/\&}")
  then
    echo_error "OIDC Login failed." >&2
    return 1
  fi

  # FIXME This is obviously a bit ugly
  # shellcheck disable=2034
  local id_token access_token state token_type expires_in
  eval "$(sed -r -e 's|https://[^#]+#||' <<< "$final_url" | tr '&' '\n')"
  echo "$id_token"

  [[ -z "$oid_token" ]]
}

api_request() {
  local method="${1:-GET}"
  local endpoint="${2}"
  shift 2

  local api_host=${KKP_API_HOST:-gks.gec.io}

  local -a extra_args
  if [[ -n "$KKP_API_TOKEN" ]]
  then
    extra_args+=(-H "Authorization: Bearer $KKP_API_TOKEN")
  fi

  local status_code output
  output="$(mktemp)"
  # shellcheck disable=2064
  trap "rm -f $output" EXIT

  status_code="$(curl -fsSL --write-out "%{http_code}" --output "$output" \
    -X "$method" \
    -H "accept: application/json" \
    "${extra_args[@]}" \
    "https://${api_host}/api/${endpoint}" \
    "$@")"

  # echo "status code: $status_code" >&2

  case "$status_code" in
    401)
      echo_error "Auth failed! Please verify the provided credentials."
      return 1
      ;;
    404)
      echo_error "No such API object"
      return 1
      ;;
  esac

  # Output response
  if [[ -n "$RAW" ]]
  then
    cat "$output"
  else
    jq . "$output"
  fi

  # clean up
  rm -f "$output"
}

get_request() {
  api_request GET "$@"
}

post_request() {
  api_request POST "$@"
}

patch_request() {
  api_request PATCH "$@"
}

put_request() {
  api_request PUT "$@"
}

delete_request() {
  api_request DELETE "$@"
}

# API functions

whoami() {
  get_request "v1/me"
}

logout() {
  echo_debug "logout: Invalidating current API token"
  # The output of a successful logout is '{}'
  RAW=1 post_request "v1/me/logout" >/dev/null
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
      if ! project_id="$(get_project_id "$2")"
      then
        echo_error "Failed to determine project id for $2"
        return 1
      fi
      ;;
    *)
      project_id="$1"
      ;;
  esac

  if [[ -z "$project_id" ]]
  then
    echo_error "${FUNCNAME[0]}: Missing project ID"
    return 1
  fi

  get_request "v1/projects/${project_id}/clusters"
}

show_cluster() {
  local project_id
  local cluster_id

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      cluster_id="$(get_cluster_id "$project_id" "$3")"
      ;;
    *)
      project_id="$1"
      cluster_id="$2"
      ;;
  esac

  get_request "v2/projects/${project_id}/clusters/${cluster_id}"
}

get_machinedeployments() {
  local project_id
  local cluster_id

  check_args_project_cluster "$1" "$2" || return 2

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      cluster_id="$(get_cluster_id "$project_id" "$3")"
      ;;
    *)
      project_id="$1"
      cluster_id="$2"
      ;;
  esac

  get_request "v2/projects/${project_id}/clusters/${cluster_id}/machinedeployments"
}

get_machinedeployment_id() {
  local project_id cluster_id machinedeploy_name

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      cluster_id="$(get_cluster_id "$project_id" "$3")"
      machinedeploy_name="$4"
      ;;
    *)
      project_id="$1"
      cluster_id="$2"
      machinedeploy_name="$3"
      ;;
  esac

  get_machinedeployments "$project_id" "$cluster_id" "$machinedeploy_name" | \
    jq -er --arg name "$machinedeploy_name" '.[] | select(.name == $name).id'
}

show_machinedeployment() {
  local project_id
  local cluster_id
  local machinedeploy_id

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      cluster_id="$(get_cluster_id "$project_id" "$3")"
      machinedeploy_id="$(get_machinedeployment_id "$project_id" "$cluster_id" "$4")"
      ;;
    *)
      project_id="$1"
      cluster_id="$2"
      machinedeploy_id="$3"
      ;;
  esac

  get_request "v2/projects/${project_id}/clusters/${cluster_id}/machinedeployments/${machinedeploy_id}"
}

machinedeployment_restart() {
  local project_id
  local cluster_id
  local machinedeploy_id

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      cluster_id="$(get_cluster_id "$project_id" "$3")"
      machinedeploy_id="$(get_machinedeployment_id "$project_id" "$cluster_id" "$4")"
      ;;
    *)
      project_id="$1"
      cluster_id="$2"
      machinedeploy_id="$3"
      ;;
  esac

  if [[ -z "$machinedeploy_id" ]]
  then
    if ! machinedeploy_id="$(get_machinedeployments "$project_id" "$cluster_id" | jq -er '.[0].id')"
    then
      echo_error "No machine deployment found for ${cluster_id} [${project_id}]"
      return 2
    fi
  fi

  post_request "v2/projects/${project_id}/clusters/${cluster_id}/machinedeployments/${machinedeploy_id}/restart"
}

get_ssh_keys() {
  local project_id

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      shift 2
      ;;
    *)
      project_id="$1"
      shift
      ;;
  esac

  get_request "v1/projects/${project_id}/sshkeys"
}

get_cluster_ssh_keys() {
  local project_id
  local cluster_id

  check_args_project_cluster "$1" "$2" || return 2

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      cluster_id="$(get_cluster_id "$project_id" "$3")"
      ;;
    *)
      project_id="$1"
      cluster_id="$2"
      ;;
  esac

  get_request "v2/projects/${project_id}/clusters/${cluster_id}/sshkeys"
}

add_ssh_key() {
  local project_id

  check_args_project "$1" "$2" || return 2

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      shift 2
      ;;
    *)
      project_id="$1"
      shift
      ;;
  esac

  local pubkey_path="$1"
  if [[ ! -r "$pubkey_path" ]]
  then
    echo_error "No such file: $pubkey_path"
    return 2
  fi

  local name pubkey now
  name="${2:-$(awk '{ print $NF }' "$pubkey_path")}"
  pubkey="$(cat "$pubkey_path")"
  now="$(date -Iseconds)"

  if [[ -z "$name" ]]
  then
    name="kkp_sh-$(date '+%s')"
  fi

  local data='{
    "id": "does-not-matter",
    "name": "'"${name}"'",
    "creationTimestamp": "'"${now}"'",
    "spec": {
      "publicKey": "'"${pubkey}"'"
    }
  }'

  post_request "v1/projects/${project_id}/sshkeys" -d "$data"
}

delete_ssh_key() {
  local project_id

  check_args_project "$1" "$2" || return 2

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      shift 2
      ;;
    *)
      project_id="$1"
      shift
      ;;
  esac

  local key_id="$1"
  if [[ -z "$key_id" ]]
  then
    echo_error "Missing SSH key ID"
    return 2
  fi

  delete_request \
    "v1/projects/${project_id}/sshkeys/${key_id}"
}

assign_ssh_key_to_cluster() {
  local project_id cluster_id key_id

  check_args_project_cluster "$1" "$2" || return 2

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      cluster_id="$(get_cluster_id "$project_id" "$3")"
      shift 3
      ;;
    *)
      project_id="$1"
      cluster_id="$2"
      shift 2
      ;;
  esac

  key_id="$1"
  if [[ -z "$key_id" ]]
  then
    echo "Missing key ID" >&2
    return 2
  fi

  put_request \
    "v2/projects/${project_id}/clusters/${cluster_id}/sshkeys/${key_id}"
}

remove_ssh_key_from_cluster() {
  local project_id cluster_id key_id

  check_args_project_cluster "$1" "$2" || return 2

  case "$1" in
    -n|--name)
      project_id="$(get_project_id "$2")"
      cluster_id="$(get_cluster_id "$project_id" "$3")"
      shift 3
      ;;
    *)
      project_id="$1"
      cluster_id="$2"
      shift 2
      ;;
  esac

  key_id="$1"
  if [[ -z "$key_id" ]]
  then
    echo "Missing key ID" >&2
    return 2
  fi

  delete_request \
    "v2/projects/${project_id}/clusters/${cluster_id}/sshkeys/${key_id}"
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
    if get_clusters "$project_id" | \
      jq -er --arg cluster "$cluster_name" \
        '.[] | select(.name == $cluster).id' >/dev/null 2>&1
    then
      <<<"$data_proj" jq -er --arg project_id "$project_id" \
        '.[] | select(.id == $project_id)'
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

get_cluster_machinedeployments() {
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

# Shorthands

token() {
  echo "$KKP_API_TOKEN"
}

projects() {
  local data
  data="$(get_projects)"

  if [[ "$KKP_OUTPUT" == "json" ]]
  then
    jq . <<< "$data"
  else
    local jq_fmt='.[] | .id + "\t" + .name + "\t"'
    {
      if [[ -z "$NO_HEADER" ]]
      then
        echo -e "ID\tPROJECT"
      fi

      jq -er "$jq_fmt" <<< "$data" | sort --key 2
    } | column --table --separator $'\t'
  fi
}

# shellcheck disable=2120
clusters() {
  local project_name="${1:-$KKP_PROJECT}"
  # shellcheck disable=2016
  local jq_fmt='.[] |
    .id + "\t" + .name + "\t" + $proj + "\t" + .spec.version + "\t" +
    (.spec.cniPlugin.type // "??") + " (" + (.spec.cniPlugin.version // "") + ")"'

  local proj
  local -a projects
  mapfile -t projects < <(get_projects | jq -er '.[].name')

  if [[ "$KKP_OUTPUT" == "json" ]]
  then
    local proj
    for proj in "${projects[@]}"
    do
      (
        get_clusters -n "$proj" | \
          jq -er --arg proj "$proj"
      )&
    done
    wait
  else
    {
      if [[ -z "$NO_HEADER" ]]
      then
        echo -e "ID\tNAME\tPROJECT\tK8S\tCNI"
      fi

      if [[ -n "$project_name" ]]
      then
        get_clusters -n "$project_name" | \
          jq -er --arg proj "$project_name" "$jq_fmt"
      else
        for proj in "${projects[@]}"
        do
          (
            get_clusters -n "$proj" | \
              jq -er --arg proj "$proj" "$jq_fmt"
          )&
        done | sort -k 2
        wait
      fi
    } | column --table --separator $'\t'
  fi
}

machinedeployments() {
  local project_name="${1:-$KKP_PROJECT}"
  local cluster_name="${2:-$KKP_CLUSTER}"

  if [[ -z "$project_name" ]] && [[ -z "$cluster_name" ]]
  then
    echo_error "Missing project name and/or cluster name"
    return 2
  fi

  local res project_id cluster_id
  res="$(guess_cluster_project_ids $project_name $cluster_name)"
  project_id=${res// *}
  cluster_id=${res//* }

  local data
  data="$(get_machinedeployments "$project_id" "$cluster_id")"

  if [[ "$KKP_OUTPUT" == "json" ]]
  then
    jq . <<< "$data"
  else
    {
      if [[ -z "$NO_HEADER" ]]
      then
        echo -e "ID\tNAME\tVERSION\tFLAVOR\tDISK\tREPLICAS"
      fi

      local jq_fmt='.[] |
        "\(.id)\t\(.name)\t" +
        "\(.spec.template.versions.kubelet)\t" +
        "\(.spec.template.cloud.openstack.flavor)\t" +
        "\(.spec.template.cloud.openstack.diskSize // "N/A")\t" +
        "\(.status.readyReplicas)/\(.status.readyReplicas)"'

      jq -er --arg proj "$project_id" --arg cluster "$cluster_id" \
        "$jq_fmt" <<< "$data"
    } | column --table --separator $'\t'
  fi
}

ssh_keys() {
  local project_name="${1:-$KKP_PROJECT}"
  local cluster_name="${2:-$KKP_CLUSTER}"

  if [[ -z "$project_name" ]]
  then
    echo_error "Missing project name (and/or cluster name)"
    return 2
  fi

  local res project_id cluster_id
  res="$(guess_cluster_project_ids $project_name $cluster_name)"
  project_id=${res// *}
  cluster_id=${res//* }

  local data
  if [[ -n "$cluster_id" ]]
  then
    data="$(get_cluster_ssh_keys "$project_id" "$cluster_id")"
  else
    data="$(get_ssh_keys "$project_id")"
  fi

  if [[ "$KKP_OUTPUT" == "json" ]]
  then
    jq . <<< "$data"
  else
    {
      if [[ -z "$NO_HEADER" ]]
      then
        echo -e "ID\tNAME\tPUBLIC KEY"
      fi

      local jq_fmt='.[] |
        "\(.id)\t\(.name)\t" +
        "\(.spec.publicKey)"'

      jq -er --arg proj "$project_id" --arg cluster "$cluster_id" \
        "$jq_fmt" <<< "$data"
    } | column --table --separator $'\t'
  fi
}

kubeconfig_smart_edit() {
  local prefix="$1"
  local suffix="$2"
  local cluster_id="$3"
  local cluster_name="$4"

  sed "s/${cluster_id}/${prefix}${cluster_name}/g" | \
  sed -r "s/(name|user|current-context): default/\1: ${prefix}${cluster_name}-${cluster_id}${suffix}/g"
}

kubeconfig() {
  local cluster_name="${KKP_CLUSTER:-${1}}"
  local prefix="${KKP_KUBECONFIG_PREFIX:-}"
  local suffix="${KKP_KUBECONFIG_SUFFIX:-}"

  local project_id
  project_id=$(get_cluster_project_id "$cluster_name")

  local cluster_id
  cluster_id="$(get_cluster_id "$project_id" "$cluster_name")"

  get_kubeconfig "$project_id" "$cluster_id" | \
    kubeconfig_smart_edit "$prefix" "$suffix" \
      "$cluster_id" "$cluster_name"
}

enable_ingress_hostname() {
  local cluster_name="$1"
  local project_id cluster_id

  project_id=$(get_cluster_project "$cluster_name" | jq -er '.id')
  cluster_id=$(get_cluster_id "$project_id" "$cluster_name")

  if [[ -z "$project_id" ]]
  then
    echo_error "Failed to determine project ID"
    return 1
  fi

  if [[ -z "$cluster_id" ]]
  then
    echo_error "Failed to determine cluster ID"
    return 1
  fi

  local endpoint="v2/projects/${project_id}/clusters/${cluster_id}"
  local data
  data="$(RAW=1 get_request "$endpoint")"

  local patched_data
  patched_data="$(jq -er \
    '.spec.cloud.openstack.enableIngressHostname = true' <<< "$data")"

  # FIXME There's always a diff here. GKS always returns the original data for
  # some reason, even after patching
  if diff <(jq -S . <<< "$data") <(jq -S . <<< "$patched_data") >/dev/null
  then
    echo_info "enableIngressHostname is already set. There's nothing to do."
    return
  fi

  patch_request "$endpoint" -d "$patched_data"
}

all_kubeconfigs() {
  local output_dir="${KKP_KUBECONFIG_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/kube/kkp}"
  local prefix="${KKP_KUBECONFIG_PREFIX:-kkp-}"
  local suffix="${KKP_KUBECONFIG_SUFFIX:-}"
  local cluster_id project_id
  local cluster_name
  local output_file

  rm -rf "$output_dir"
  mkdir -p "$output_dir"

  echo_info "kubeconfigs will be stored in \"${output_dir}/\" [\$KKP_KUBECONFIG_DIR]"
  mkdir -p "$output_dir"

  for project_id in $(get_projects | jq -er '.[].id')
  do
    (
      for cluster_id in $(get_clusters "$project_id" | jq -er '.[].id')
      do
        (
          cluster_name="$(get_cluster_name "$project_id" "$cluster_id")"
          output_file="${output_dir}/${cluster_name}-${cluster_id}.yaml"
          if get_kubeconfig "$project_id" "$cluster_id" | \
            kubeconfig_smart_edit "$prefix" "$suffix" \
              "$cluster_id" "$cluster_name" > \
              "${output_file}"
          then
            echo_info "Wrote ${output_file}"
          fi
        )&
      done
      wait
    )&
  done

  wait
}

# kubectl command via KKP
kubectl() {
  local cluster_name="${KKP_CLUSTER}"
  local kubeconfig_data
  kubeconfig_data="$(kubeconfig "$cluster_name")"

  KUBECONFIG='' command kubectl --kubeconfig <(echo "$kubeconfig_data") "$@"
}

trap_handler() {
  if [[ -n "$KKP_API_TOKEN" ]] && [[ -z "$NO_LOGOUT" ]]
  then
    logout
  fi

  echo_debug "Clearing KKP_CACHE_DIR"
  rm -rf "$KKP_CACHE_DIR"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  set -o pipefail

  if [[ "$#" -eq 0 ]]
  then
    usage >&2
    exit 2
  fi

  NEW_ARGS=()
  while [[ $# -gt 0 ]]
  do
    case "$1" in
      help|h|-h|--help|-\?)
        usage
        exit 0
        ;;
      --debug|-D)
        DEBUG=1
        shift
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
      --project|-P)
        KKP_PROJECT="$2"
        shift 2
        ;;
      --cluster|-c)
        KKP_CLUSTER="$2"
        shift 2
        ;;
      --json|-j)
        KKP_OUTPUT=json
        shift
        ;;
      --keep|--stay-alive|--no-logout|-L)
        NO_LOGOUT=1
        shift
        ;;
      *)
        NEW_ARGS+=("$1")
        shift
        ;;
    esac
  done

  set -- "${NEW_ARGS[@]}"
  echo_debug "New args: ${NEW_ARGS[*]}"

  # Default values
  KKP_API_HOST=${KKP_API_HOST:-gks.gec.io}

  KKP_CACHE_DIR="$(mktemp -d)"
  export KKP_CACHE_DIR
  trap 'trap_handler' EXIT INT

  if [[ -n "$KKP_API_TOKEN" ]]
  then
    # Verify API token if provided
    if ! whoami &>/dev/null
    then
      echo_error "Invalid token provided."
      exit 1
    fi
  else
    # Log in if no API token provided
    if [[ -z "$KKP_USERNAME" ]] || [[ -z "$KKP_PASSWORD" ]]
    then
      echo_error "Missing username or password."
      exit 2
    fi
    if ! KKP_API_TOKEN="$(oidc_login "$KKP_USERNAME" "$KKP_PASSWORD")"
    then
      echo_error "Login failed! Host: $KKP_API_HOST Username: $KKP_USERNAME" >&2
      exit 1
    fi
  fi

  ACTION="$1"
  shift

  if [[ -z "$ACTION" ]]
  then
    echo_error "Missing action! (see ARGS)"
    usage >&2
    exit 2
  fi

  case "$ACTION" in
    token|tk|login|oidc)
      # Skip token invalidation when token is explictly requested
      ACTION=token
      NO_LOGOUT=1
      ;;
    clusters|cl)
      ACTION=clusters
      ;;
    project|pro*|pr)
      ACTION=projects
      ;;
    machined*|md*)
      ACTION=machinedeployments
      ;;
    ssh-keys|ss*)
      ACTION=ssh_keys
      ;;
    add-ssh-key|ssh-key-add)
      ACTION=add_ssh_key
      ;;
    delete-ssh-key|del-ssh-key)
      ACTION=delete_ssh_key
      ;;
    restart|roll)
      ACTION=machinedeployment_restart
      ;;
    kubeconfig|kconfig)
      ACTION=kubeconfig
      ;;
    kubectl|kexec|ke)
      ACTION=kubectl
      ;;
    enable-ingress-hostname)
      ACTION=enable_ingress_hostname
      ;;
    *)
      AVAILABLE_ACTIONS="$(list_available_cli_functions)"
      if ! grep -q "^${ACTION}\$" <<< "${AVAILABLE_ACTIONS}"
      then
        # Allow get-clusters instead of get_clusters (notice the '_' vs '-')
        if grep -q "^${ACTION//-/_}\$" <<< "${AVAILABLE_ACTIONS}"
        then
          ACTION="${ACTION//-/_}"
        else
          ERROR="Unknown action: \"$ACTION\"."
          if CLOSEST_ACTION="$(grep -m 1 "${ACTION:0:3}" <<< "${AVAILABLE_ACTIONS}")"
          then
            ERROR="${ERROR} Did you mean \"$CLOSEST_ACTION\"?"
          fi
          echo_error "$ERROR"

          usage >&2
          exit 2
        fi
      fi
      ;;
  esac

  # Call command
  "$ACTION" "$@"
fi
