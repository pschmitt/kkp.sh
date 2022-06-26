#!/usr/bin/env bash

translate_vars() {
  local var vname
  local -a vars=(TOKEN USERNAME PASSWORD PROJECT CLUSTER)

  for var in "${vars[@]}"
  do
    vname="IMKE_${var}"
    if [[ -n "${!vname}" ]]
    then
      export KKP_${var}="${!vname}"
    fi
  done
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  export KKP_API_HOST=imke.cloud
  translate_vars

  cd "$(cd "$(dirname "$0")" >/dev/null 2>&1; pwd -P)" || exit 9
  ./kkp.sh "$@"
fi
