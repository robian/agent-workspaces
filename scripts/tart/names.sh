# Shared by the Mac-side Tart commands. Keep patterns compatible with Bash 3.2.
builder_prefix=AGENT-WORKSPACES-BUILD-
template_prefix=AGENT-WORKSPACES-TEMPLATE-nixos-arm64-
debian_template_prefix=AGENT-WORKSPACES-TEMPLATE-debian-arm64-
project_prefix=agent-workspaces-
template_pattern="^${template_prefix}[a-zA-Z0-9][a-zA-Z0-9._-]*$"
workspace_template_pattern="^(${template_prefix}|${debian_template_prefix})[a-zA-Z0-9][a-zA-Z0-9._-]*$"
project_pattern="^${project_prefix}[a-z0-9][a-z0-9_-]*$"
