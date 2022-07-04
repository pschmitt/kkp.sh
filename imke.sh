#!/usr/bin/env bash

translate_vars() {
  local alt var vname
  local -a altnames=(IMKE GKS)
  local -a vars=(TOKEN USERNAME PASSWORD PROJECT CLUSTER)

  for alt in "${altnames[@]}"
  do
    for var in "${vars[@]}"
    do
      vname="${alt}_${var}"
      if [[ -n "${!vname}" ]]
      then
        export KKP_${var}="${!vname}"
      fi
    done
  done
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  export KKP_API_HOST=gks.gec.io
  translate_vars

  cd "$(cd "$(dirname "$0")" >/dev/null 2>&1; pwd -P)" || exit 9
  ./kkp.sh "$@"
fi
