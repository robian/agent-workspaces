# Shared by the Mac-side Tart commands. Keep patterns compatible with Bash 3.2.
template_prefix=agent-base-
project_prefix=agent-project-
template_pattern="^${template_prefix}[a-zA-Z0-9][a-zA-Z0-9._-]*$"
project_pattern="^${project_prefix}[a-z0-9][a-z0-9_-]*$"
