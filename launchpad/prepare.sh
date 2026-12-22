#!/usr/bin/env bash
# Launchpad: prepare a customer for launchpad's first run (docs/launchpad-setup.md). Synced from Fortytwo: do not
# edit in a customer repo.
#
# Run it from the root of the customer's platform repo, signed in with:
#   az: a Global Administrator, who may create the top management group, and is Owner of the three platform
#       subscriptions (or has elevated access);
#   gh: an admin of the repo.
#
# It asks for the customer's values, makes what launchpad needs before it can run, and writes config/customer.yaml.
# Launchpad's first run imports what it makes here (launchpad/imports.tf). What exists already is kept, so it is safe
# to run again. --dry-run shows what it would do and changes nothing.
#
# Needs az, gh, git and openssl. Nothing else.

set -euo pipefail

GRAPH_APP=00000003-0000-0000-c000-000000000000
ROLE_OWNER=8e3af657-a8ff-443c-a75c-2fe8c4bcb635
ROLE_READER=acdd72a7-3385-48ef-bd42-f606fba81ae7
ROLE_BLOB_CONTRIBUTOR=ba92f5b4-2d11-453d-a403-e96b0029c9fe
ROLE_BLOB_READER=2a2b9908-6ea1-4ae2-8e65-a410df84e7d1
GUID='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
PLACEHOLDER='^0{8}-0{4}-0{4}-0{4}-0{8}'

DRY_RUN=false

usage() {
  sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
  echo
  echo "Usage: launchpad/prepare.sh [--dry-run]"
}

for arg in "$@"; do
  case $arg in
    --dry-run) DRY_RUN=true ;;
    -h | --help) usage; exit 0 ;;
    *) echo "Unknown argument: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

# --- Output and prompts -------------------------------------------------------------------------------------------

bold=$(tput bold 2>/dev/null || true)
plain=$(tput sgr0 2>/dev/null || true)

step() { printf '\n%s== %s%s\n' "$bold" "$*" "$plain"; }
ok() { printf '   ok    %s\n' "$*"; }
note() { printf '   %s\n' "$*"; }
die() { printf '\n%sStopped:%s %s\n' "$bold" "$plain" "$*" >&2; exit 1; }

# A framed block of instructions. Lines: "# heading", "key|value" (two columns), "" (a blank line), or plain text
# (indent it with spaces for a list).
panel() {
  local title=$1 line
  shift
  printf '\n   %s┌─ %s%s\n   │\n' "$bold" "$title" "$plain"
  for line in "$@"; do
    case $line in
      "") printf '   │\n' ;;
      "# "*) printf '   │  %s%s%s\n' "$bold" "${line#\# }" "$plain" ;;
      *"|"*) printf '   │    %-18s %s\n' "${line%%|*}" "${line#*|}" ;;
      *) printf '   │  %s\n' "$line" ;;
    esac
  done
  printf '   └─\n\n'
}

# Runs a command that changes something; in a dry run, only says what it would run. $1 is what it does, in words.
change() {
  local what=$1
  shift
  if $DRY_RUN; then
    printf '   would %s\n' "$what"
  else
    printf '   make  %s\n' "$what"
    "$@" >/dev/null
  fi
}

# Retries a change while Entra ID catches up with a new identity (PrincipalNotFound and the like). $1 is what it does.
change_retry() {
  local what=$1 try
  shift
  if $DRY_RUN; then
    printf '   would %s\n' "$what"
    return
  fi
  printf '   make  %s\n' "$what"
  for try in 1 2 3 4 5 6 7 8 9 10; do
    if "$@" >/dev/null 2>"$tmp/err"; then return; fi
    if grep -qiE 'PrincipalNotFound|does not exist in the directory|Request_ResourceNotFound|ResourceNotFound' "$tmp/err"; then
      sleep 15
    else
      cat "$tmp/err" >&2
      return 1
    fi
  done
  cat "$tmp/err" >&2
  return 1
}

# ask VAR "question" "default" "regex" ["hint when the answer doesn't match"]
ask() {
  local var=$1 question=$2 default=$3 pattern=$4 hint=${5:-} answer
  while true; do
    if [[ -n $default ]]; then
      read -r -p "   $question [$default]: " answer
      answer=${answer:-$default}
    else
      read -r -p "   $question: " answer
    fi
    [[ $answer == - ]] && answer=""   # "-": none, or clear the default
    if [[ $answer =~ $pattern ]]; then
      printf -v "$var" '%s' "$answer"
      return
    fi
    echo "   ${hint:-Not valid: $answer}"
  done
}

confirm() {
  local answer
  read -r -p "   $1 [y/N]: " answer
  [[ $answer =~ ^[Yy] ]]
}

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# An IPv4 range of /8 to /21 with its host bits clear, such as 10.42.0.0/16: room for a hub's /22 and landing zones.
is_address_space() {
  local octet='(0|[1-9][0-9]{0,2})'
  [[ $1 =~ ^$octet\.$octet\.$octet\.$octet/([1-9][0-9]?)$ ]] || return 1
  local a=${BASH_REMATCH[1]} b=${BASH_REMATCH[2]} c=${BASH_REMATCH[3]} d=${BASH_REMATCH[4]} bits=${BASH_REMATCH[5]}
  ((a <= 255 && b <= 255 && c <= 255 && d <= 255 && bits >= 8 && bits <= 21)) || return 1
  (((((a << 24) | (b << 16) | (c << 8) | d) & ((1 << (32 - bits)) - 1)) == 0))
}


# A range from /8 to /32 with its host bits clear, as numbers: its first address, its size and its prefix length.
range_numbers() {
  local octet='(0|[1-9][0-9]{0,2})'
  [[ $1 =~ ^$octet\.$octet\.$octet\.$octet/([1-9][0-9]?)$ ]] || return 1
  local a=${BASH_REMATCH[1]} b=${BASH_REMATCH[2]} c=${BASH_REMATCH[3]} d=${BASH_REMATCH[4]} bits=${BASH_REMATCH[5]}
  ((a <= 255 && b <= 255 && c <= 255 && d <= 255 && bits >= 8 && bits <= 32)) || return 1
  local first=$(((a << 24) | (b << 16) | (c << 8) | d)) size=$((1 << (32 - bits)))
  (((first & (size - 1)) == 0)) || return 1
  echo "$first $size $bits"
}

# The first /22 of a range, such as 10.42.0.0/22 of 10.42.0.0/16: the hub's range by default.
first_22() { printf '%s/22' "${1%/*}"; }

# Asks for one of the platform's network ranges, or none: inside the address space, at most max_bits long, and
# overlapping none of the ranges in taken (space-separated). Sets the variable named var.
ask_network_range() {
  local var=$1 question=$2 default=$3 max_bits=$4 taken=$5 given numbers first size bits other ofirst osize
  local space=($(range_numbers "$address_space"))
  while true; do
    ask given "$question" "$default" '^$|^[0-9./]+$' "An IPv4 range, such as 10.42.4.0/24, or - for none."
    [[ -z $given ]] && { printf -v "$var" '%s' ""; return; }
    if ! numbers=$(range_numbers "$given"); then
      echo "   $given is not a range with its host bits clear, such as 10.42.4.0/24."
      continue
    fi
    read -r first size bits <<<"$numbers"
    if ((bits > max_bits)); then
      echo "   $given is smaller than a /$max_bits."
      continue
    fi
    if ((first < space[0] || first + size > space[0] + space[1])); then
      echo "   $given is outside the address space, $address_space."
      continue
    fi
    for other in $taken; do
      read -r ofirst osize _ <<<"$(range_numbers "$other")"
      if ((first < ofirst + osize && ofirst < first + size)); then
        echo "   $given overlaps $other."
        continue 2
      fi
    done
    printf -v "$var" '%s' "$given"
    return
  done
}

# Inside 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16 (RFC 1918).
is_private_range() {
  local a=${1%%.*} rest=${1#*.} bits=${1#*/}
  local b=${rest%%.*}
  [[ $a == 10 ]] || [[ $a == 172 && $b -ge 16 && $b -le 31 && $bits -ge 12 ]] || [[ $a == 192 && $b == 168 && $bits -ge 16 ]]
}

# A value from config/customer.yaml by its path, such as github.reviewers.teams. For prompt defaults only: it reads
# the plain layout this script writes. Placeholder IDs count as unset.
yaml_value() {
  local value
  [[ -f $config ]] || return 0
  value=$(awk -v target="$1" '
    {
      line = $0
      sub(/[ \t]+#.*/, "", line)
      if (line ~ /^[ \t]*(#|$)/ || line !~ /:/) next
      match(line, /^ */); level = RLENGTH / 2
      key = substr(line, RLENGTH + 1); sub(/:.*/, "", key)
      val = line; sub(/^[^:]*:[ \t]*/, "", val)
      keys[level] = key
      path = keys[0]; for (i = 1; i <= level; i++) path = path "." keys[i]
      if (path == target) { print val; exit }
    }' "$config" | tr -d "\"'")
  [[ $value =~ $PLACEHOLDER ]] && value=""
  printf '%s' "$value"
}

# The lines below a key in config/customer.yaml, as they are, such as each region under network.regions, or a list's
# items. Lines that are only a comment are left out.
yaml_children() {
  [[ -f $config ]] || return 0
  awk -v target="$1" '
    {
      line = $0
      if (line ~ /^[ \t]*(#|$)/) next
      match(line, /^ */); level = RLENGTH / 2
      if (found) { if (level < depth || (level == depth && line !~ /^ *- /)) exit; print; next }
      sub(/[ \t]+#.*/, "", line)
      if (line !~ /:/) next
      key = substr(line, RLENGTH + 1); sub(/:.*/, "", key)
      keys[level] = key
      path = keys[0]; for (i = 1; i <= level; i++) path = path "." keys[i]
      if (path == target) { found = 1; depth = level }
    }' "$config"
}

# --- Before anything else -----------------------------------------------------------------------------------------

step "Checking the tools and sign-ins"

for tool in az gh git openssl; do
  command -v "$tool" >/dev/null || die "$tool is not installed."
done
ok "az, gh, git and openssl are installed"

root=$(git rev-parse --show-toplevel 2>/dev/null) || die "Run this from the customer's platform repo (a git checkout)."
[[ -d $root/config ]] || die "$root has no config/ folder: run this from the root of the customer's platform repo."
config=$root/config/customer.yaml

az account show --only-show-errors >/dev/null 2>&1 || die "Not signed in to Azure: run az login --tenant <tenant-id>."
signed_in_tenant=$(az account show --query tenantId -o tsv)
signed_in_user=$(az account show --query user.name -o tsv)
ok "Azure: $signed_in_user, tenant $signed_in_tenant"

gh auth status >/dev/null 2>&1 || die "Not signed in to GitHub: run gh auth login."
gh_user=$(gh api user --jq .login)
gh_user_id=$(gh api user --jq .id)
ok "GitHub: $gh_user"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if $DRY_RUN; then note "Dry run: nothing is changed."; fi

# --- The customer's values ----------------------------------------------------------------------------------------

step "The customer"
echo "   Defaults come from config/customer.yaml, where it has them. Press Enter to keep a default."

default_repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || true)
default_org=$(yaml_value github.organization); default_org=${default_org:-${default_repo%%/*}}
default_name=$(yaml_value github.repository); default_name=${default_name:-${default_repo#*/}}

ask name "Customer name" "$(yaml_value name)" '^[^"]+$' "A name, without double quotes."
ask prefix "Prefix: 2 to 8 lower-case letters and digits, in every name" "$(yaml_value prefix)" \
  '^[a-z0-9]{2,8}$' "2 to 8 lower-case letters and digits."
ask tenant_id "Tenant ID" "$(yaml_value tenant_id)" "$GUID" "A tenant ID is a GUID."
[[ $(lower "$tenant_id") == $(lower "$signed_in_tenant") ]] ||
  die "Signed in to tenant $signed_in_tenant, not $tenant_id: run az login --tenant $tenant_id."
default_region=$(yaml_value primary_region)
ask region "Primary region" "${default_region:-norwayeast}" '^[a-z0-9]+$'
[[ -n $(az account list-locations --query "[?name=='$region'].name" -o tsv) ]] || die "$region is not an Azure region."
# The address space: one range for every network in Azure. By default each region's hub takes the first /22 of its
# part (all of it, until network.regions splits it); every landing zone's address space must be inside it.
default_space=$(yaml_value network.address_space)
echo "   The address space: one range for every network in Azure, in every region: the hubs and all landing zones."
echo "   It must not overlap on-premises, or any other network it will be connected to. For example 10.42.0.0/16."
while true; do
  ask address_space "Address space (a /21 or larger)" "$default_space" '^[0-9]{1,3}([.][0-9]{1,3}){3}/[0-9]{1,2}$' \
    "An IPv4 range, such as 10.42.0.0/16."
  is_address_space "$address_space" && break
  echo "   $address_space is not a range from /8 to /21 with its host bits clear, such as 10.42.0.0/16."
  default_space=""
done
is_private_range "$address_space" ||
  note "$address_space is not a private range (10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16): make sure it is yours to use."
# The top management group, by its ID: everything is built below it. Its display name plays no part. A customer.yaml
# from before top_management_group_id gave the display name, with the ID the same but - for spaces.
default_top=$(yaml_value top_management_group_id)
if [[ -z $default_top ]]; then
  default_top=$(yaml_value top_management_group)
  default_top=${default_top// /-}
fi
echo "   The top management group is asked for by its ID (Azure portal: Management groups, the ID column), not its"
echo "   display name. A new one is made with the ID you give."
while true; do
  ask top "Top management group ID (not the display name)" "${default_top:-${name// /-}}" \
    '^[A-Za-z0-9._()-]{1,90}$' "An ID holds only letters, digits and - _ . ( ), at most 90: no spaces. Give the ID, not the display name."
  [[ $top == *. ]] && { echo "   An ID can't end in a period."; continue; }
  top_display=$(az account management-group show --name "$top" --query displayName -o tsv --only-show-errors 2>/dev/null || true)
  if [[ -n $top_display ]]; then
    ok "management group ID $top exists (display name: $top_display)"
    break
  fi
  # No group has that ID. If one has it as its display name, the display name was given instead of the ID.
  by_display=$(az account management-group list --query "[?displayName=='$top'].name" -o tsv --only-show-errors 2>/dev/null || true)
  if [[ -n $by_display ]]; then
    echo "   No management group has the ID $top, but this one has it as its display name: $by_display. Give its ID."
    default_top=${by_display%%$'\n'*}
    continue
  fi
  note "No management group has the ID $top: step 1 makes it."
  break
done
parent=""
if [[ -z $top_display ]]; then
  ask parent "Its parent: an existing management group ID (not the display name), or Enter for the tenant root" "" \
    '^[A-Za-z0-9._()-]{0,90}$' "An ID holds only letters, digits and - _ . ( ): no spaces. Give the ID, not the display name."
fi

# identity is optional: - (or Enter, with no default) while identity isn't deployed.
platform_roles="management connectivity"
for role in management connectivity identity; do
  if [[ $role == identity ]]; then
    ask sub_identity "Subscription ID: identity, or - while identity isn't deployed" "$(yaml_value subscriptions.identity)" \
      "^\$|$GUID" "A subscription ID is a GUID, or - for none."
    [[ -n $sub_identity ]] || continue
    platform_roles+=" identity"
  else
    ask "sub_$role" "Subscription ID: $role" "$(yaml_value "subscriptions.$role")" "$GUID" "A subscription ID is a GUID."
  fi
  id_var="sub_$role"
  az account show --subscription "${!id_var}" --only-show-errors >/dev/null 2>&1 ||
    die "You can't see subscription ${!id_var} ($role): you need Owner on it."
done
[[ $(lower "$sub_management") != $(lower "$sub_connectivity") ]] &&
  [[ -z $sub_identity || ($(lower "$sub_identity") != $(lower "$sub_management") && $(lower "$sub_identity") != $(lower "$sub_connectivity")) ]] ||
  die "Management, connectivity and identity must be different subscriptions."

# The hub's, management's and identity's ranges in primary_region (network.regions, the long form). Asked only while
# customer.yaml has no network.regions: once it has, it is kept as it is, and they are set there.
hub_range="" management_range="" identity_range=""
if [[ -z $(yaml_value network.regions) && -z $(yaml_children network.regions) ]]; then
  echo "   The platform's networks in $region, each inside $address_space. Enter keeps the default; - for none."
  ask_network_range hub_range "Hub (connectivity) range, a /24 or larger" "$(first_22 "$address_space")" 24 ""
  [[ $hub_range == "$(first_22 "$address_space")" ]] && hub_range=""   # the default: not written
  [[ -n $hub_range ]] || note "the hub takes $(first_22 "$address_space"), the first /22 of the address space"
  ask_network_range management_range "Management network range (- for none)" "" 29 "${hub_range:-$(first_22 "$address_space")}"
  if [[ -n $sub_identity ]]; then
    ask_network_range identity_range "Identity network range (- for none)" "" 29 \
      "${hub_range:-$(first_22 "$address_space")} $management_range"
  fi
else
  note "network.regions in customer.yaml is kept as it is: the hub, management and identity ranges are set there"
fi

step "GitHub"
ask gh_org "Organization" "$default_org" '^[A-Za-z0-9-]+$'
ask gh_repo "This repo's name" "$default_name" '^[A-Za-z0-9._-]+$'
repo=$gh_org/$gh_repo
gh api "repos/$repo" --jq .permissions.admin 2>/dev/null | grep -q true || die "$gh_user is not an admin of $repo."
# GitHub's spelling: GitHub ignores case in names, but its OIDC subjects keep it, and Entra ID matches them exactly.
canonical=$(gh api "repos/$repo" --jq '.owner.login + "/" + .name')
if [[ $canonical != "$repo" ]]; then
  note "GitHub spells it $canonical: using that."
  repo=$canonical
  gh_org=${repo%%/*}
  gh_repo=${repo#*/}
fi
default_plan=$(yaml_value github.plan)
ask gh_plan "GitHub plan: enterprise or team" "${default_plan:-enterprise}" '^(enterprise|team)$'
reviewer_teams=""
reviewer_users=""
if [[ $gh_plan == enterprise ]]; then
  echo "   Who approves each apply: teams (slugs) and users (logins), comma-separated, - for none. At least one."
  echo "   A team is named by its slug, which has no spaces: lowercase, with a hyphen for each space in the team's"
  echo "   name (\"Platform Team\" is platform-team). Separate them with a comma only: team-a,team-b."
  default_users=$(yaml_value github.reviewers.users | tr -d '[] ')
  ask reviewer_teams "Reviewer teams" "$(yaml_value github.reviewers.teams | tr -d '[] ')" '^[A-Za-z0-9_,.-]*$' \
    'Not valid: a team slug has no spaces. Write "Platform Team" as platform-team, and separate teams with a comma only.'
  ask reviewer_users "Reviewer users" "${default_users:-$gh_user}" '^[A-Za-z0-9_,-]*$' \
    'Not valid: logins have no spaces. Separate them with a comma only, such as alice,bob.'
  [[ -n $reviewer_teams || -n $reviewer_users ]] || die "On GitHub Enterprise every apply needs a reviewer."
fi
# The default: customer.yaml's github.require_approval, or its older number, github.required_approvals (0 is false).
default_review=$(yaml_value github.require_approval)
if [[ -z $default_review ]]; then
  default_review=true
  [[ $(yaml_value github.required_approvals) == 0 ]] && default_review=false
fi
ask require_approval "Must someone other than its author approve a pull request to main? true or false" \
  "$default_review" '^(true|false)$'
default_bypass=$(yaml_value github.admins_bypass)
ask admins_bypass "May repository admins merge without that approval? true or false" "${default_bypass:-false}" '^(true|false)$'
# github.apply_on_push: one value for launchpad, platform and vending, or one each. One each is kept as it is.
apply_on_push=$(yaml_value github.apply_on_push)
apply_on_push_roots=""
if [[ $apply_on_push == "{"* ]]; then
  apply_on_push_roots=" $apply_on_push"
else
  for root_name in launchpad platform vending; do
    value=$(yaml_value "github.apply_on_push.$root_name")
    [[ -n $value ]] && apply_on_push_roots="$apply_on_push_roots
    $root_name: $value"
  done
fi
if [[ -n $apply_on_push_roots ]]; then
  note "github.apply_on_push is set for each root in config/customer.yaml: kept as it is"
else
  ask apply_on_push "Does a push to main apply, and not only plan? true or false (false: a person runs each apply)" \
    "${apply_on_push:-true}" '^(true|false)$'
fi

echo "   The GitHub Apps (docs/launchpad-setup.md, step 2). Enter skips a key that is set already."
panel "The deploy App: launchpad and vending deploy with it" \
  "Create it at  https://github.com/organizations/$gh_org/settings/apps/new" \
  "" \
  "Name|for example $prefix-alz-deploy" \
  "Homepage URL|https://github.com/$repo" \
  "Webhook|off: untick Active" \
  "Installable|Only on this account" \
  "" \
  "# Repository permissions" \
  "Actions|Read and write" \
  "Administration|Read and write" \
  "Contents|Read and write" \
  "Environments|Read and write" \
  "Metadata|Read-only" \
  "Secrets|Read and write" \
  "Variables|Read and write" \
  "Workflows|Read and write" \
  "" \
  "# Organization permissions" \
  "Members|Read-only" \
  "" \
  "# Then" \
  "  1. Install App: Only select repositories, $gh_repo." \
  "     Vending's landing zone repos join the selection as it makes them." \
  "  2. Generate a private key: a .pem file is downloaded." \
  "  3. Copy the Client ID from the App's General page."
ask deploy_app_id "Deploy App: client ID" "$(gh variable get GH_APP_CLIENT_ID -R "$repo" 2>/dev/null || true)" '^Iv[0-9A-Za-z.]+$' \
  "A GitHub App client ID starts with Iv."
ask deploy_app_key "Deploy App: private key file (.pem)" "" '.*'
panel "The sync App: reads Fortytwo's public releases and opens a pull request with each" \
  "Create it at  https://github.com/organizations/$gh_org/settings/apps/new" \
  "" \
  "Name|for example $prefix-alz-sync" \
  "Homepage URL|https://github.com/$repo" \
  "Webhook|off: untick Active" \
  "Installable|Only on this account" \
  "" \
  "# Repository permissions" \
  "Contents|Read and write" \
  "Metadata|Read-only" \
  "Pull requests|Read and write" \
  "Workflows|Read and write" \
  "" \
  "# Then" \
  "  1. Install App: Only select repositories, $gh_repo." \
  "  2. Generate a private key: a .pem file is downloaded." \
  "  3. Copy the Client ID from the App's General page."
ask sync_app_id "Sync App: client ID" "$(gh variable get FORTYTWO_SYNC_APP_CLIENT_ID -R "$repo" 2>/dev/null || true)" '^Iv[0-9A-Za-z.]+$' \
  "A GitHub App client ID starts with Iv."
ask sync_app_key "Sync App: private key file (.pem)" "" '.*'
for key in "$deploy_app_key" "$sync_app_key"; do
  [[ -z $key || -f ${key/#\~/$HOME} ]] || die "No file $key."
done
deploy_app_key=${deploy_app_key/#\~/$HOME}
sync_app_key=${sync_app_key/#\~/$HOME}
gh secret list -R "$repo" --json name --jq '.[].name' >"$tmp/secrets"
[[ -n $deploy_app_key ]] || grep -qx GH_APP_PRIVATE_KEY "$tmp/secrets" || die "The deploy App's private key is not set yet: give its file."
[[ -n $sync_app_key ]] || grep -qx FORTYTWO_SYNC_APP_PRIVATE_KEY "$tmp/secrets" || die "The sync App's private key is not set yet: give its file."

# Launchpad's names (launchpad/locals.tf). The state account's name must be free in all of Azure.
rg=rg-$prefix-launchpad

# Whether $st is free in all of Azure. Asked in management: not in the Azure CLI's default subscription, which may be
# another one. Says why when it isn't; stops on an error, which never means "taken".
st_name_free() {
  local result available message
  result=$(az storage account check-name -n "$st" --subscription "$sub_management" \
    --query "[nameAvailable, message]" -o tsv --only-show-errors 2>"$tmp/check-name") ||
    die "Could not check whether the name $st is free: $(cat "$tmp/check-name")"
  { read -r available; read -r message; } <<<"$result"
  [[ $available == true ]] && return
  note "$st can't be used: $message"
  return 1
}

# The name check is Microsoft.Storage's, which answers only in a subscription registered with it. Step 2 registers it in
# management: until it is, the name is checked there.
storage_state=$(az provider show -n Microsoft.Storage --subscription "$sub_management" --query registrationState \
  -o tsv --only-show-errors 2>/dev/null || true)
step "Launchpad's state account"
st_checked=false
while true; do
  default_st=$(yaml_value launchpad.storage_account)
  ask st "State account name: 3 to 24 lower-case letters and digits" "${default_st:-st${prefix}launchpadprod}" '^[a-z0-9]{3,24}$'
  if [[ $storage_state != Registered ]]; then
    note "Microsoft.Storage isn't registered in management yet: step 2 registers it, and checks the name then."
    break
  fi
  if az storage account show -n "$st" -g "$rg" --subscription "$sub_management" --only-show-errors >/dev/null 2>&1; then
    ok "$st exists in $rg"
    st_checked=true
    break
  fi
  if st_name_free; then
    st_checked=true
    break
  fi
  note "Choose another."
done

mg_id=/providers/Microsoft.Management/managementGroups/$top
rg_id=/subscriptions/$(lower "$sub_management")/resourceGroups/$rg
st_id=$rg_id/providers/Microsoft.Storage/storageAccounts/$st
container_id=$st_id/blobServices/default/containers/launchpad
identities="launchpad-plan launchpad-apply vending-plan vending-apply"

if [[ -n $top_display ]]; then
  top_where="ID $top (exists, display name: $top_display)"
else
  top_where="ID $top (new), under ${parent:-the tenant root}"
fi

step "Ready"
cat <<EOF
   Customer          $name ($prefix), tenant $tenant_id, $region
   Address space     $address_space
   Management group  $top_where, holding the platform subscriptions ($platform_roles)
   Launchpad         $rg and $st in management ($sub_management)
   Identities        id-$prefix-launchpad-plan, -launchpad-apply, -vending-plan, -vending-apply
   GitHub            $repo: environments launchpad-plan and launchpad-apply, the Apps' variables and secrets
EOF
$DRY_RUN || confirm "Go ahead?" || die "Nothing was changed."

# --- 1. The top management group ----------------------------------------------------------------------------------

step "1. The top management group"

# By its ID only. An existing group keeps its display name; a new one gets its ID as display name, which can be
# changed in the portal at any time.
if az account management-group show --name "$top" --only-show-errors >/dev/null 2>&1; then
  ok "$top exists"
else
  args=(--name "$top")
  [[ -n $parent ]] && args+=(--parent "$parent")
  change "management group $top" az account management-group create "${args[@]}" --only-show-errors ||
    die "Could not create $top. Creating a management group may need rights at the tenant root: as a Global Administrator, turn on access management for Azure resources (Entra ID, Properties), sign in again, and run this again."
fi

# Subscriptions anywhere below the top group are in place: platform moves them on into its own groups.
az rest --method get --only-show-errors \
  --url "https://management.azure.com$mg_id/descendants?api-version=2023-04-01" \
  --query "value[?type=='Microsoft.Management/managementGroups/subscriptions'].name" -o tsv 2>/dev/null |
  tr '[:upper:]' '[:lower:]' >"$tmp/below" || true
for role in $platform_roles; do
  id_var="sub_$role"
  sub=$(lower "${!id_var}")
  if grep -qx "$sub" "$tmp/below"; then
    ok "$role subscription is below $top"
  else
    change "move the $role subscription into $top" \
      az account management-group subscription add --name "$top" --subscription "$sub" --only-show-errors
  fi
done

# --- 2. Launchpad's resource group and state account --------------------------------------------------------------

step "2. Launchpad's resource group and state account"

for provider in Microsoft.ManagedIdentity Microsoft.Storage; do
  state=$(az provider show -n "$provider" --subscription "$sub_management" --query registrationState -o tsv 2>/dev/null || true)
  if [[ $state == Registered ]]; then
    ok "$provider is registered"
  else
    change "register $provider in management" az provider register -n "$provider" --subscription "$sub_management" --wait
  fi
done

tags=(ManagedBy=fortytwo-alz Component=launchpad)

if az group show -n "$rg" --subscription "$sub_management" --only-show-errors >/dev/null 2>&1; then
  ok "$rg exists"
else
  change "resource group $rg" az group create -n "$rg" -l "$region" --subscription "$sub_management" --tags "${tags[@]}"
fi

# Entra ID only: no account keys, no public blobs. The same settings as launchpad/state.tf.
if az storage account show -n "$st" -g "$rg" --subscription "$sub_management" --only-show-errors >/dev/null 2>&1; then
  ok "$st exists"
else
  if ! $st_checked; then # Microsoft.Storage wasn't registered when the name was asked
    if $DRY_RUN; then
      note "would check that the name $st is free, once Microsoft.Storage is registered"
    else
      st_name_free || die "Run this again and choose another name for the state account."
    fi
  fi
  change "state account $st" az storage account create -n "$st" -g "$rg" -l "$region" --subscription "$sub_management" \
    --kind StorageV2 --sku Standard_ZRS --https-only true --min-tls-version TLS1_2 \
    --allow-shared-key-access false --allow-blob-public-access false --allow-cross-tenant-replication false \
    --tags "${tags[@]}" --only-show-errors
fi
change "versions and 30 days of soft delete on $st" az storage account blob-service-properties update \
  --account-name "$st" -g "$rg" --subscription "$sub_management" \
  --enable-versioning true --enable-delete-retention true --delete-retention-days 30 \
  --enable-container-delete-retention true --container-delete-retention-days 30 --only-show-errors

# Through Azure Resource Manager, so this needs no blob data rights.
if az storage container-rm show --storage-account "$st" -g "$rg" --subscription "$sub_management" -n launchpad --only-show-errors >/dev/null 2>&1; then
  ok "container launchpad exists"
else
  change "container launchpad" az storage container-rm create --storage-account "$st" -g "$rg" \
    --subscription "$sub_management" -n launchpad --public-access off --only-show-errors
fi

# Launchpad's state, empty. Its plan runs as launchpad-plan, which may only read, and Terraform's backend writes an
# empty state the first time it meets a key, so it is written here: as you, with a data role on the container that is
# removed again afterwards. Launchpad writes platform's and vending's the same way (_tf-apply.yml, seed_states).
public_access=$(az storage account show -n "$st" -g "$rg" --subscription "$sub_management" --query publicNetworkAccess \
  -o tsv --only-show-errors 2>/dev/null || true)
if [[ $public_access == Disabled ]]; then
  # Private (customer.yaml private_networking.public_network_access false): only the runners reach it.
  note "$st takes only its private endpoint: launchpad.tfstate isn't checked from here"
elif $DRY_RUN; then
  note "would write an empty launchpad.tfstate in the container, if there is none (with a data role for a few minutes)"
else
  blob=(--auth-mode login --account-name "$st" --container-name launchpad --name launchpad.tfstate --only-show-errors)
  me=$(az ad signed-in-user show --query id -o tsv)
  temporary_role=false
  if [[ -z $(az role assignment list --assignee "$me" --role "$ROLE_BLOB_CONTRIBUTOR" --scope "$container_id" --query "[].id" -o tsv 2>/dev/null) ]]; then
    change "you: Storage Blob Data Contributor on the launchpad container, for now" az role assignment create \
      --assignee-object-id "$me" --assignee-principal-type User --role "$ROLE_BLOB_CONTRIBUTOR" --scope "$container_id" \
      --only-show-errors
    temporary_role=true
  fi
  exists=""
  for try in $(seq 1 40); do # a new role takes a few minutes to reach the storage account
    exists=$(az storage blob exists "${blob[@]}" --query exists -o tsv 2>/dev/null) && break
    [[ $try == 1 ]] && note "waiting for the role to take effect (up to 10 minutes)"
    sleep 15
  done
  [[ -n $exists ]] || die "Could not read the launchpad container as you after 10 minutes. Run this again."
  if [[ $exists == true ]]; then
    ok "launchpad.tfstate exists"
  else
    tf_version=$(cat .terraform-version 2>/dev/null || true)
    hex=$(openssl rand -hex 16)
    lineage=${hex:0:8}-${hex:8:4}-${hex:12:4}-${hex:16:4}-${hex:20:12}
    printf '{"version":4,"terraform_version":"%s","serial":0,"lineage":"%s","outputs":{},"resources":[],"check_results":null}\n' \
      "${tf_version:-1.0.0}" "$lineage" >"$tmp/empty.tfstate"
    change "an empty launchpad.tfstate" az storage blob upload "${blob[@]}" --file "$tmp/empty.tfstate" --overwrite false
  fi
  if $temporary_role; then
    change "remove your data role on the launchpad container" az role assignment delete --assignee "$me" \
      --role "$ROLE_BLOB_CONTRIBUTOR" --scope "$container_id" --only-show-errors
  fi
fi

# --- 3. The identities --------------------------------------------------------------------------------------------

step "3. The identities"

for key in $identities; do
  if az identity show -n "id-$prefix-$key" -g "$rg" --subscription "$sub_management" --only-show-errors >/dev/null 2>&1; then
    ok "id-$prefix-$key exists"
  else
    change "identity id-$prefix-$key" az identity create -n "id-$prefix-$key" -g "$rg" -l "$region" \
      --subscription "$sub_management" --tags "${tags[@]}" --only-show-errors
  fi
done

principal() { az identity show -n "id-$prefix-$1" -g "$rg" --subscription "$sub_management" --query "$2" -o tsv 2>/dev/null || true; }

# GitHub's immutable subject for this repo. launchpad/locals.tf builds the same.
subject_prefix=$(gh api "repos/$repo/actions/oidc/customization/sub" --jq .sub_claim_prefix)
[[ $subject_prefix == *@* ]] ||
  die "$repo issues subjects as $subject_prefix: turn on immutable subjects for the repo or organization, and run this again."
for key in launchpad-plan launchpad-apply; do
  subject=$subject_prefix:environment:$key
  current=$(az identity federated-credential show -n "github-$key" --identity-name "id-$prefix-$key" -g "$rg" \
    --subscription "$sub_management" --query subject -o tsv 2>/dev/null || true)
  if [[ $current == "$subject" ]]; then
    ok "id-$prefix-$key trusts $key"
  else
    verb=create
    [[ -n $current ]] && verb=update
    change "credential github-$key: $subject" az identity federated-credential "$verb" -n "github-$key" \
      --identity-name "id-$prefix-$key" -g "$rg" --subscription "$sub_management" \
      --issuer https://token.actions.githubusercontent.com --audiences api://AzureADTokenExchange --subject "$subject"
  fi
done
note "The vending identities get their credentials from launchpad."

# --- 4. Launchpad's roles -----------------------------------------------------------------------------------------

step "4. Launchpad's roles"

# assign <identity> <role ID> <scope> <description>
assign() {
  local pid
  pid=$(principal "$1" principalId)
  if [[ -z $pid ]]; then
    printf '   would give id-%s %s\n' "$1" "$4"
    return
  fi
  if az rest --method get --only-show-errors \
    --url "https://management.azure.com$3/providers/Microsoft.Authorization/roleAssignments?api-version=2022-04-01&\$filter=principalId%20eq%20'$pid'" \
    --query "value[].[properties.scope, properties.roleDefinitionId]" -o tsv 2>/dev/null |
    tr '[:upper:]' '[:lower:]' | awk -v s="$(lower "$3")" -v r="$2" '$1 == s && index($2, r) { found = 1 } END { exit !found }'; then
    ok "id-$1 has $4"
  else
    change_retry "id-$1: $4" az role assignment create --assignee-object-id "$pid" \
      --assignee-principal-type ServicePrincipal --role "$2" --scope "$3" --only-show-errors
  fi
}

assign launchpad-apply "$ROLE_OWNER" "$mg_id" "Owner on $top"
# On the account: its own state, and the empty states it writes for platform and vending (_tf-apply.yml, seed_states).
assign launchpad-apply "$ROLE_BLOB_CONTRIBUTOR" "$st_id" "Storage Blob Data Contributor on the state account"
assign launchpad-plan "$ROLE_READER" "$mg_id" "Reader on $top"
assign launchpad-plan "$ROLE_BLOB_READER" "$container_id" "Storage Blob Data Reader on its state container"

# --- 5. Vending's Graph permissions -------------------------------------------------------------------------------

step "5. Vending's Graph permissions"

graph_sp=$(az ad sp show --id "$GRAPH_APP" --query id -o tsv)

# grant <identity> <Graph permission>
grant() {
  local pid role_id
  pid=$(principal "$1" principalId)
  role_id=$(az ad sp show --id "$GRAPH_APP" --query "appRoles[?value=='$2'].id | [0]" -o tsv)
  if [[ -z $pid ]]; then
    printf '   would give id-%s %s\n' "$1" "$2"
    return
  fi
  if [[ $(az rest --method get --only-show-errors \
    --url "https://graph.microsoft.com/v1.0/servicePrincipals/$pid/appRoleAssignments" \
    --query "length(value[?appRoleId=='$role_id'])" -o tsv 2>/dev/null || echo 0) != 0 ]]; then
    ok "id-$1 has $2"
  else
    change_retry "id-$1: $2" az rest --method post --only-show-errors \
      --url "https://graph.microsoft.com/v1.0/servicePrincipals/$pid/appRoleAssignments" \
      --headers Content-Type=application/json \
      --body "{\"principalId\":\"$pid\",\"resourceId\":\"$graph_sp\",\"appRoleId\":\"$role_id\"}" ||
      die "Could not grant $2: this needs a Privileged Role Administrator or Global Administrator."
  fi
}

# The azuread provider makes a group with Group.Create and User.Read.All (users as owners or members), and reads its
# owners and members back, which takes GroupMember.Read.All. All of it read-only but Group.Create, which changes only
# the groups vending-apply made and owns.
grant vending-apply Group.Create
grant vending-apply User.Read.All
grant vending-apply GroupMember.Read.All
grant vending-plan Group.Read.All
grant vending-plan User.ReadBasic.All

# --- 6. GitHub ----------------------------------------------------------------------------------------------------

step "6. GitHub: $repo"

change "variable GH_APP_CLIENT_ID" gh variable set GH_APP_CLIENT_ID -R "$repo" -b "$deploy_app_id"
change "variable FORTYTWO_SYNC_APP_CLIENT_ID" gh variable set FORTYTWO_SYNC_APP_CLIENT_ID -R "$repo" -b "$sync_app_id"
if [[ -n $deploy_app_key ]]; then
  change "secret GH_APP_PRIVATE_KEY" gh secret set GH_APP_PRIVATE_KEY -R "$repo" <"$deploy_app_key"
fi
if [[ -n $sync_app_key ]]; then
  change "secret FORTYTWO_SYNC_APP_PRIVATE_KEY" gh secret set FORTYTWO_SYNC_APP_PRIVATE_KEY -R "$repo" <"$sync_app_key"
fi

# A merged pull request's branch is deleted. The sync makes its branch again on each run.
if [[ $(gh api "repos/$repo" --jq .delete_branch_on_merge 2>/dev/null) == true ]]; then
  ok "merged branches are deleted"
else
  change "delete merged branches" gh api -X PATCH "repos/$repo" -F delete_branch_on_merge=true
fi

# Made once. Launchpad takes them over and sets their reviewers from customer.yaml, so an existing one is left alone.
if gh api "repos/$repo/environments/launchpad-plan" >/dev/null 2>&1; then
  ok "environment launchpad-plan exists"
else
  change "environment launchpad-plan (any branch)" gh api -X PUT "repos/$repo/environments/launchpad-plan"
fi
if gh api "repos/$repo/environments/launchpad-apply" >/dev/null 2>&1; then
  ok "environment launchpad-apply exists"
else
  reviewers=""
  [[ $gh_plan == enterprise ]] && reviewers=",\"reviewers\":[{\"type\":\"User\",\"id\":$gh_user_id}]"
  printf '{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}%s}' "$reviewers" >"$tmp/env.json"
  change "environment launchpad-apply (main only, $gh_user approves until launchpad sets the reviewers)" \
    gh api -X PUT "repos/$repo/environments/launchpad-apply" --input "$tmp/env.json"
fi
if [[ $(gh api "repos/$repo/environments/launchpad-apply/deployment-branch-policies" \
  --jq '[.branch_policies[] | select(.name == "main")] | length' 2>/dev/null || echo 0) != 0 ]]; then
  ok "launchpad-apply accepts main only"
else
  change "launchpad-apply: main only" gh api -X POST "repos/$repo/environments/launchpad-apply/deployment-branch-policies" \
    -f name=main -f type=branch
fi

# The variables the workflows read (docs/workflows.md). Launchpad imports and keeps them.
for kind in plan apply; do
  env=launchpad-$kind
  client_id=$(principal "launchpad-$kind" clientId)
  for pair in \
    "AZURE_TENANT_ID=$tenant_id" \
    "AZURE_SUBSCRIPTION_ID=$sub_management" \
    "AZURE_CLIENT_ID=${client_id:-<id-$prefix-launchpad-$kind>}" \
    "TFSTATE_RESOURCE_GROUP=$rg" \
    "TFSTATE_STORAGE_ACCOUNT=$st" \
    "TFSTATE_CONTAINER=launchpad" \
    "TFSTATE_KEY=launchpad.tfstate"; do
    change "$env: ${pair%%=*}" gh variable set "${pair%%=*}" -R "$repo" -e "$env" -b "${pair#*=}"
  done
done

# The key that encrypts the plan handed to the apply: the same on both environments.
have=0
for env in launchpad-plan launchpad-apply; do
  gh secret list -R "$repo" -e "$env" --json name --jq '.[].name' 2>/dev/null | grep -qx TFPLAN_PASSPHRASE && have=$((have + 1))
done
if [[ $have == 2 ]]; then
  ok "TFPLAN_PASSPHRASE is set on both"
else
  passphrase=$(openssl rand -base64 32)
  for env in launchpad-plan launchpad-apply; do
    change "$env: secret TFPLAN_PASSPHRASE" gh secret set TFPLAN_PASSPHRASE -R "$repo" -e "$env" -b "$passphrase"
  done
fi

# --- 7. config/customer.yaml --------------------------------------------------------------------------------------

step "7. config/customer.yaml"

list() { # "a,b" -> [a, b]
  local items
  items=$(printf '%s' "$1" | sed 's/,/, /g')
  printf '[%s]' "$items"
}

reviewers_yaml=""
if [[ $gh_plan == enterprise ]]; then
  reviewers_yaml="  reviewers:                      # who approves each apply: teams (slugs) and users (logins)
    teams: $(printf '%-22s ' "$(list "$reviewer_teams")")# slugs, not names: lowercase, a hyphen for each space (\"Platform Team\" is platform-team)
    users: $(list "$reviewer_users")
"
fi
# Optional settings already in the file, kept as they are.
runner_labels=$(yaml_value github.runner_labels)
runner_yaml=""
if [[ -n $runner_labels ]]; then
  runner_yaml="
  runner_labels: $runner_labels"
elif [[ -n $(yaml_children github.runner_labels) ]]; then
  runner_yaml="
  runner_labels:
$(yaml_children github.runner_labels)"
fi
for key in landingzone_repository_prefix landingzone_repository_suffix; do
  value=$(yaml_value "github.$key")
  [[ -n $value ]] && runner_yaml="$runner_yaml
  $key: $value"
done
region_in_names=$(yaml_value naming.region_in_names)
naming_yaml=""
[[ -n $region_in_names ]] && naming_yaml="
naming:
  region_in_names: $region_in_names          # true for a customer in more than one region
"
sync_templates=$(yaml_value fortytwo.sync_templates)
fortytwo_yaml=""
[[ -n $sync_templates ]] && fortytwo_yaml="

fortytwo:
  sync_templates: $sync_templates          # false: templates/ is ours, and the Fortytwo sync leaves it alone"
# private_networking: private endpoints and public access (docs/configuration.md), kept as it is.
private_yaml=""
private_value=$(yaml_value private_networking)
if [[ $private_value == "{"* ]]; then
  private_yaml="

private_networking: $private_value"
elif [[ -n $(yaml_children private_networking) ]]; then
  private_yaml="

private_networking:
$(yaml_children private_networking)"
fi
launchpad_yaml=""
if [[ $st != "st${prefix}launchpadprod" ]]; then
  launchpad_yaml="
# What launchpad/prepare.sh made, where its name differs from rg-<prefix>-launchpad and st<prefix>launchpadprod.
launchpad:
  storage_account: $st"
fi

if [[ -n $apply_on_push_roots ]]; then
  comment="# for each root: false, a push to main only plans, and a person runs the apply"
  if [[ $apply_on_push_roots == " {"* ]]; then
    apply_on_push_yaml="  apply_on_push:${apply_on_push_roots}   $comment"
  else
    apply_on_push_yaml="  apply_on_push:                  $comment${apply_on_push_roots}"
  fi
else
  apply_on_push_yaml="  apply_on_push: $(printf '%-17s' "$apply_on_push")# a push to main plans and applies; false: it only plans, and a person runs the apply"
fi

# network.regions, each region's part of the address space, is kept as it is. Until there is one: the ranges just
# given, in primary_region's long form, or an example.
regions=$(yaml_value network.regions)
regions_comment="# each region's part: a range, or range, connectivity, management and identity (docs/configuration.md)"
if [[ $regions == "{"* ]]; then
  regions_yaml="  regions: $regions   $regions_comment"
elif [[ -n $(yaml_children network.regions) ]]; then
  regions_yaml="  regions:                        $regions_comment
$(yaml_children network.regions)"
elif [[ -n $hub_range$management_range$identity_range ]]; then
  regions_yaml="  regions:                        $regions_comment
    $region:   # range: all of address_space, as the only region"
  [[ -n $hub_range ]] && regions_yaml+="
      connectivity: $(printf '%-18s' "$hub_range")# the hub"
  [[ -n $management_range ]] && regions_yaml+="
      management: $(printf '%-20s' "$management_range")# the management network"
  [[ -n $identity_range ]] && regions_yaml+="
      identity: $(printf '%-22s' "$identity_range")# the identity network"
else
  regions_yaml="  # regions:                      # each region's part, with hubs in more than one. Without it, $region has it all
  #   $region: <part of address_space>   # its hub takes the first /22, its landing zones the rest
  #   or, to set the hub's, management's and identity's ranges:
  #   $region: { range: <part of address_space>, connectivity: <hub>, management: <range>, identity: <range> }"
fi

cat >"$tmp/customer.yaml" <<EOF
# The customer: read by launchpad, platform and vending (docs/configuration.md). Written by launchpad/prepare.sh;
# yours to change from here on.

name: "$name"
prefix: $(printf '%-26s' "\"$prefix\"")# the customer's code in every name (quoted: 42 is a number to YAML)
tenant_id: $tenant_id
primary_region: $region
top_management_group_id: "$top"   # the top management group's ID, not its display name
${naming_yaml}
subscriptions:
  management: $(lower "$sub_management")
  connectivity: $(lower "$sub_connectivity")
  identity: $(if [[ -n $sub_identity ]]; then lower "$sub_identity"; else printf '%s' '00000000-0000-0000-0000-000000000000   # none yet: identity is not deployed'; fi)

network:
  address_space: $(printf '%-17s' "$address_space")# every network in Azure, in every region: must not overlap on-premises
$regions_yaml

github:
  organization: $gh_org
  repository: $gh_repo
  plan: $gh_plan                # enterprise, or team (no reviewers on environments in private repos)
${reviewers_yaml}  require_approval: $(printf '%-14s' "$require_approval")# someone other than its author approves a pull request to main
  admins_bypass: $(printf '%-17s' "$admins_bypass")# repository admins may merge without that approval
${apply_on_push_yaml}${runner_yaml}${fortytwo_yaml}${private_yaml}${launchpad_yaml}
EOF

if $DRY_RUN; then
  note "would write $config:"
  sed 's/^/     /' "$tmp/customer.yaml"
elif [[ -f $config ]] && cmp -s "$tmp/customer.yaml" "$config"; then
  ok "$config is up to date"
else
  if [[ -f $config ]]; then
    diff -u "$config" "$tmp/customer.yaml" | sed 's/^/     /' || true
    confirm "Write these changes to config/customer.yaml?" || die "config/customer.yaml was not changed. Everything else is done."
  fi
  cp "$tmp/customer.yaml" "$config"
  ok "wrote $config"
fi

# Platform's management groups, by ID: the top group, and below it <top>-platform, <top>-landing-zones and so on.
# Fortytwo's copy names an example top group. Written once, when the project starts: renaming the groups later means
# moving everything in them.
architecture=$root/platform/lib/architecture_definitions/fortytwo.alz_architecture_definition.json
if [[ ! -f $architecture ]]; then
  note "no ${architecture#"$root"/}: platform's management group IDs are not set here"
else
  # The top group is the one without a parent.
  old_top=$(awk -F'"' '/"id":/ {id = $4} /"parent_id": *null/ {print id; exit}' "$architecture")
  if [[ $old_top == "$top" ]]; then
    ok "platform's management groups are below $top"
  elif [[ -z $old_top ]]; then
    die "${architecture#"$root"/} has no top group (one with parent_id null)."
  else
    old_re=$(printf '%s' "$old_top" | sed 's/[.()]/\\&/g')
    sed -E "s/(\"(id|parent_id|display_name)\": *\")$old_re(\"|-)/\1$top\3/" "$architecture" >"$tmp/architecture.json"
    if $DRY_RUN; then
      note "would rename platform's management groups from $old_top to $top in ${architecture#"$root"/}"
    else
      diff -u "$architecture" "$tmp/architecture.json" | sed 's/^/     /' || true
      confirm "Write these management group IDs to ${architecture#"$root"/}?" ||
        die "${architecture#"$root"/} was not changed: platform's plan stops until its IDs start with $top."
      cp "$tmp/architecture.json" "$architecture"
      ok "wrote ${architecture#"$root"/}"
    fi
  fi
fi

step "Done"
cat <<EOF
   Next:
   1. Check that the deploy App and the sync App are installed on $repo. Then delete the .pem files, or keep them
      in a password manager: GitHub has its own copy now.
   2. Commit config/customer.yaml and platform/lib/architecture_definitions/, and push them to main. That starts
      launchpad's first run: its plan imports what this script made, and then it applies (docs/workflows.md,
      "Applying").
EOF
