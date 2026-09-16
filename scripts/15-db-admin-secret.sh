#!/bin/sh
set -eu

source_file=/run/secrets/db_admin_htpasswd_source
target_file=/run/secrets/db_admin_htpasswd

# Docker Compose implements file-backed secrets as bind mounts, so the
# source keeps its host ownership and mode. Copy it while the entrypoint is
# still root, then expose only the copy to the nginx worker group.
if [ -f "$source_file" ]; then
  cp "$source_file" "$target_file"
  chown root:nginx "$target_file"
  chmod 0440 "$target_file"
fi
