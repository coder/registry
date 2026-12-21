terraform {
  required_version = ">= 1.0"
}

locals {
  library_files = sort(fileset(path.module, "scripts/*.sh"))
}

output "library" {
  description = "POSIX sh source defining every lib-shell-utils function. Load it in a script with eval, e.g. eval \"$(echo -n '<base64encode(library)>' | base64 -d)\"."
  value       = join("\n", [for f in local.library_files : file("${path.module}/${f}")])
}
