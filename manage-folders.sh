#!/bin/bash

# =========================
# Configuration Defaults
# =========================

BASE_DIR="/opt/"
GROUP="dockeradmins"
FALLBACK_GROUP="root"

SUBDIRS_ADD_GROUP=("docker" "docker/environment" "docker/stacks" "docker/stacksdata")
SUBDIRS_REMOVE_GROUP=()

USERS_ADD=("dockeruser")
USERS_REMOVE=()

# Central authorization variable for chmod and ACL
GROUP_PERMS="rwX"  # r=read, w=write, X=executable for directories

DEFAULT_DIR_PERMS="755"

USE_ACL=true
DRY_RUN=false  # Default: no preview

# =========================
# Colors
# =========================
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

# =========================
# Help funktion
# =========================
usage() {
  echo -e "${YELLOW}Usage: $0 [OPTIONS]${NC}"
  echo
  echo "Optionen (overwrite Script-Defaults):"
  echo "  --group GROUPNAME          Group for the directories"
  echo "  --base-dir DIRECTORY       Base directory for subdirectories"
  echo "  --add-user USERNAME        Add user to group"
  echo "  --remove-user USERNAME     Remove user from group"
  echo "  --add-dir DIR              Create subdirectory + set group"
  echo "  --remove-dir DIR           Remove subdirectory group"
  echo "  --dry-run                  Only shows what would happen without making any changes"
  echo "  --help                     Shows this help"
  exit 0
}

# =========================
# Process parameters
# =========================
while [[ $# -gt 0 ]]; do
  case $1 in
    --add-user)
      shift
      USERS_ADD=("${USERS_ADD[@]}" "$1")
      ;;
    --remove-user)
      shift
      USERS_REMOVE=("${USERS_REMOVE[@]}" "$1")
      ;;
    --add-dir)
      shift
      SUBDIRS_ADD_GROUP=("${SUBDIRS_ADD_GROUP[@]}" "$1")
      ;;
    --remove-dir)
      shift
      SUBDIRS_REMOVE_GROUP=("${SUBDIRS_REMOVE_GROUP[@]}" "$1")
      ;;
    --group)
      shift
      GROUP="$1"
      ;;
    --base-dir)
      shift
      BASE_DIR="$1"
      ;;
    --dry-run)
      DRY_RUN=true
      ;;
    --help)
      usage
      ;;
    *)
      echo -e "${RED}Unknown option: $1${NC}"
      usage
      ;;
  esac
  shift
done

# =========================
# Root check
# =========================
if [[ $EUID -ne 0 && "$DRY_RUN" == false ]]; then
  echo -e "${RED}This script must be run as root.${NC}"
  exit 1
fi

# =========================
# ACL Check
# =========================
if $USE_ACL && ! command -v setfacl >/dev/null; then
  echo -e "${RED}The application 'setfacl' is not available. Please install the 'acl' package.${NC}"
  exit 1
fi

# =========================
# Helper function
# =========================
run() {
  if $DRY_RUN; then
    echo -e "${YELLOW}Preview: $*${NC}"
  else
    eval "$@"
  fi
}

msg_ok() { echo -e "${GREEN}$*${NC}"; }
msg_info() { echo -e "${YELLOW}$*${NC}"; }
msg_warn() { echo -e "${RED}$*${NC}"; }
msg_error() { echo -e "${RED}$*${NC}"; }

# =========================
# Create Directories
# =========================
run "mkdir -p '$BASE_DIR'"
for sub in "${SUBDIRS_ADD_GROUP[@]}" "${SUBDIRS_REMOVE_GROUP[@]}"; do
  FULL_PATH="$BASE_DIR/$sub"
  if [[ ! -d "$FULL_PATH" ]]; then
    run "mkdir -p '$FULL_PATH'"
    msg_ok "Directory planned: $FULL_PATH"
  else
    msg_info "Already exists: $FULL_PATH"
  fi
done

# =========================
# Create Group
# =========================
if ! getent group "$GROUP" > /dev/null; then
  run "groupadd '$GROUP'"
  msg_ok "Group planned: $GROUP"
fi

# =========================
# Add User
# =========================
for user in "${USERS_ADD[@]}"; do
  if id "$user" &>/dev/null; then
    run "usermod -aG '$GROUP' '$user'"
    msg_ok "User planned: $user → $GROUP"
  else
    msg_warn "User does not exist: $user – skipped"
  fi
done

# =========================
# Remove user
# =========================
for user in "${USERS_REMOVE[@]}"; do
  if id "$user" &>/dev/null && id -nG "$user" | grep -qw "$GROUP"; then
    run "gpasswd -d '$user' '$GROUP'"
    msg_ok "User removed as planned: $user from $GROUP"
  fi
done

# =========================
# Add Group + Rights
# =========================
for sub in "${SUBDIRS_ADD_GROUP[@]}"; do
  DIR="$BASE_DIR/$sub"

  # chmod: X  Directories or executable files
  CHMOD_PERMS=""
  [[ $GROUP_PERMS == *r* ]] && CHMOD_PERMS+="r"
  [[ $GROUP_PERMS == *w* ]] && CHMOD_PERMS+="w"
  [[ $GROUP_PERMS == *X* ]] && CHMOD_PERMS+="X"

  run "chgrp -R '$GROUP' '$DIR'"
  run "chmod -R g+$CHMOD_PERMS '$DIR'"
  run "find '$DIR' -type d -exec chmod g+s {} \;"

  if $USE_ACL; then
    run "setfacl -R -m g:$GROUP:$GROUP_PERMS '$DIR'"
    run "setfacl -d -m g:$GROUP:$GROUP_PERMS '$DIR'"
    run "setfacl -R -m m:$GROUP_PERMS '$DIR'"
    run "setfacl -d -m m:$GROUP_PERMS '$DIR'"
  fi

  msg_ok "Rechte geplant für $DIR"
done

# =========================
# Remove Group + Rights
# =========================
for sub in "${SUBDIRS_REMOVE_GROUP[@]}"; do
  DIR="$BASE_DIR/$sub"
  if [[ -d "$DIR" ]]; then
    CURRENT_GROUP=$(stat -c "%G" "$DIR")
    if [[ "$CURRENT_GROUP" == "$GROUP" ]]; then
      run "chgrp -R '$FALLBACK_GROUP' '$DIR'"
      run "find '$DIR' -type d -exec chmod g-s {} \;"
      run "chmod -R '$DEFAULT_DIR_PERMS' '$DIR'"
      if $USE_ACL; then
        run "setfacl -R -x g:$GROUP '$DIR'"
        run "setfacl -d -x g:$GROUP '$DIR'"
      fi
      msg_ok "Group removal planned for $DIR"
    else
      msg_info "$DIR has group '$CURRENT_GROUP' – no change"
    fi
  fi
done

# =========================
# Review
# =========================
echo
echo -e "${YELLOW}========================="
echo -e "Review"
echo -e "=========================${NC}"
echo -e "base directory: $BASE_DIR"
echo -e "Grooup: $GROUP"
echo
echo -e "Directories:"
for sub in "${SUBDIRS_ADD_GROUP[@]}" "${SUBDIRS_REMOVE_GROUP[@]}"; do
  DIR="$BASE_DIR/$sub"
  if [[ -d "$DIR" ]]; then
    stat -c "  %n → Group: %G | Rights: %A" "$DIR"
  fi
done
echo
if $DRY_RUN; then
  echo -e "${YELLOW}Dry-Run completed. No changes were made.${NC}"
else
  echo -e "${GREEN}Script successfully completed.${NC}"
fi
